import SwiftUI

enum SettingsSheet: String, Identifiable {
    case members, invite, group

    var id: String { rawValue }
}

/// The current group's settings as tiles, then you: profile, currency,
/// agents, about and account.
struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(LedgerStore.self) private var ledger
    @State private var name = ""
    @State private var currency = ""
    @State private var sheet: SettingsSheet?
    @State private var confirmSignOut = false
    @State private var confirmDelete = false
    @State private var deleting = false
    @State private var error: String?

    private var groupId: String? { model.groupId(in: ledger) }
    private var group: LedgerGroup? { groupId.flatMap { ledger.details[$0] } }

    private let columns = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if let group {
                        GroupCard(group: group) { sheet = .group }
                        if !group.isPersonal {
                            LazyVGrid(columns: columns, spacing: 12) {
                                SettingsTile(title: "Members", symbol: "person.2.fill") {
                                    sheet = .members
                                } value: {
                                    HStack(spacing: -8) {
                                        ForEach(group.activeMembers.prefix(4)) { member in
                                            MemberAvatar(name: member.name, size: 26, dimmed: member.isPlaceholder)
                                                .overlay(Circle().stroke(Theme.surface, lineWidth: 2))
                                        }
                                    }
                                }
                                SettingsTile(title: "Invite", symbol: "person.badge.plus") {
                                    sheet = .invite
                                } value: {
                                    Text("Share link")
                                }
                                SettingsTile(title: "Primary currency", symbol: "dollarsign.circle.fill") {
                                    sheet = .group
                                } value: {
                                    Text(verbatim: group.defaultCurrency)
                                }
                                SimplifyTile(group: group)
                            }
                        }
                    }

                    SectionChip("You")
                        .padding(.top, 10)
                    profileCard
                    LazyVGrid(columns: columns, spacing: 12) {
                        NavigationLink {
                            CurrencyList(selection: $currency)
                        } label: {
                            SettingsTileLabel(title: "Default currency", symbol: "banknote.fill") {
                                Text(verbatim: currency)
                            }
                        }
                        .buttonStyle(.plain)
                        NavigationLink {
                            AgentsView()
                        } label: {
                            SettingsTileLabel(title: "Agents", symbol: "sparkles", tint: Theme.agent) {
                                Text("Connect")
                            }
                        }
                        .buttonStyle(.plain)
                    }

                    SectionChip("About")
                        .padding(.top, 10)
                    VStack(spacing: 0) {
                        row { LabeledContent("Version", value: AppConfig.appVersion) }
                        Divider().overlay(Theme.separator)
                        row { LabeledContent("Server", value: AppConfig.apiBase.host() ?? AppConfig.publicHost) }
                        Divider().overlay(Theme.separator)
                        Link(destination: AppConfig.publicURL.appending(path: "privacy")) {
                            row { Label("Privacy", systemImage: "hand.raised") }
                        }
                    }
                    .background(Theme.surface, in: .rect(cornerRadius: 20, style: .continuous))

                    VStack(spacing: 0) {
                        Button {
                            confirmSignOut = true
                        } label: {
                            row { Label("Sign out", systemImage: "rectangle.portrait.and.arrow.right") }
                        }
                        Divider().overlay(Theme.separator)
                        Button {
                            confirmDelete = true
                        } label: {
                            row {
                                if deleting {
                                    ProgressView()
                                } else {
                                    Label("Delete account", systemImage: "person.crop.circle.badge.xmark")
                                        .foregroundStyle(Theme.negative)
                                }
                            }
                        }
                        .disabled(deleting)
                    }
                    .buttonStyle(.plain)
                    .background(Theme.surface, in: .rect(cornerRadius: 20, style: .continuous))
                    .padding(.top, 10)
                    Text("Deleting your account removes your ledger and disconnects your agents. In shared groups your past expenses stay under your name so balances still add up.")
                        .font(.footnote)
                        .foregroundStyle(Theme.secondaryText)
                        .padding(.horizontal, 4)
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
            }
            .background(Theme.background)
            .navigationTitle("Settings")
            .groupContext()
            .onAppear(perform: sync)
            .onDisappear(perform: saveName)
            .onChange(of: ledger.me) { sync() }
            .onChange(of: currency) { old, new in
                guard !old.isEmpty, new != ledger.me?.defaultCurrency else { return }
                Task {
                    do { try await ledger.updateMe(defaultCurrency: new) } catch {
                        self.error = error.localizedDescription
                    }
                }
            }
            .task(id: groupId) {
                if let groupId { _ = try? await ledger.refreshGroup(groupId) }
            }
            .sheet(item: $sheet) { sheet in
                if let group {
                    switch sheet {
                    case .members: MembersView(groupId: group.id)
                    case .invite: InviteSheet(group: group, memberId: nil)
                    case .group:
                        GroupSettingsView(group: group) {
                            model.currentGroupId = nil
                        }
                    }
                }
            }
            .confirmationDialog("Sign out of Even?", isPresented: $confirmSignOut, titleVisibility: .visible) {
                Button("Sign out", role: .destructive) {
                    Task { await model.signOut() }
                }
            }
            .confirmationDialog("Delete your account?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Delete account", role: .destructive) {
                    deleting = true
                    Task {
                        defer { deleting = false }
                        do { try await model.deleteAccount() } catch {
                            self.error = error.localizedDescription
                        }
                    }
                }
            } message: {
                Text("This can't be undone.")
            }
            .errorAlert($error)
        }
    }

    private var profileCard: some View {
        HStack(spacing: 14) {
            MemberAvatar(name: ledger.me?.name ?? "?", size: 50)
            VStack(alignment: .leading, spacing: 3) {
                TextField("Your name", text: $name)
                    .font(.title3.weight(.semibold))
                    .submitLabel(.done)
                    .onSubmit(saveName)
                Text("This is the name people see in your groups.")
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
            }
        }
        .card(padding: 16)
    }

    private func row<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        content()
            .foregroundStyle(Theme.text)
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(.rect)
    }

    private func sync() {
        guard let me = ledger.me else { return }
        name = me.name
        currency = me.defaultCurrency
    }

    private func saveName() {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, trimmed != ledger.me?.name else { return }
        Task {
            do { try await ledger.updateMe(name: trimmed) } catch {
                self.error = error.localizedDescription
            }
        }
    }
}

// MARK: Pieces

/// The current group: its badge, name and size, with its settings behind the ••• button.
private struct GroupCard: View {
    var group: LedgerGroup
    var onSettings: () -> Void

    var body: some View {
        HStack(spacing: 14) {
            Text(group.isPersonal ? "📒" : group.emoji?.isEmpty == false ? group.emoji! : "👥")
                .font(.system(size: 24))
                .frame(width: 46, height: 46)
                .background(Theme.accent, in: .rect(cornerRadius: 13, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                Text(group.isPersonal ? String(localized: "My ledger") : group.name)
                    .font(.headline)
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
                Text(group.isPersonal ? String(localized: "Only you can see it") : String(localized: "\(group.memberCount) people"))
                    .font(.subheadline)
                    .foregroundStyle(Theme.secondaryText)
            }
            Spacer()
            if !group.isPersonal {
                Button(action: onSettings) {
                    Image(systemName: "ellipsis")
                        .font(.headline)
                        .foregroundStyle(Theme.secondaryText)
                        .frame(width: 36, height: 36)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Group settings")
            }
        }
        .card(padding: 16)
    }
}

/// A small gray capsule that heads a section: "You", "About".
private struct SectionChip: View {
    var title: LocalizedStringKey

    init(_ title: LocalizedStringKey) { self.title = title }

    var body: some View {
        Text(title)
            .font(.caption.weight(.semibold))
            .foregroundStyle(Theme.secondaryText)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(Theme.fill, in: .capsule)
    }
}

/// A grid tile: title and amber symbol on top, the value below.
struct SettingsTileLabel<Value: View>: View {
    var title: LocalizedStringKey
    var symbol: String
    var tint: Color = Theme.accent
    @ViewBuilder var value: Value

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                Text(title)
                    .font(.subheadline)
                    .foregroundStyle(Theme.secondaryText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Spacer(minLength: 4)
                Image(systemName: symbol)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(tint)
            }
            value
                .font(.headline)
                .foregroundStyle(Theme.text)
                .lineLimit(1)
                .frame(height: 26, alignment: .leading)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.surface, in: .rect(cornerRadius: 20, style: .continuous))
        .contentShape(.rect)
    }
}

private struct SettingsTile<Value: View>: View {
    var title: LocalizedStringKey
    var symbol: String
    var action: () -> Void
    @ViewBuilder var value: Value

    var body: some View {
        Button(action: action) {
            SettingsTileLabel(title: title, symbol: symbol) { value }
        }
        .buttonStyle(.plain)
    }
}

/// Simplify debts on or off for the current group, saved as soon as it changes.
private struct SimplifyTile: View {
    var group: LedgerGroup

    @Environment(LedgerStore.self) private var ledger
    @State private var error: String?

    var body: some View {
        SettingsTileLabel(title: "Simplify debts", symbol: "arrow.triangle.merge") {
            Toggle("Simplify debts", isOn: Binding(
                get: { group.simplifyDebts },
                set: { on in
                    Task {
                        do { try await ledger.updateGroup(group.id, UpdateGroupBody(simplifyDebts: on)) } catch {
                            self.error = error.localizedDescription
                        }
                    }
                }))
            .labelsHidden()
            .tint(Theme.accent)
        }
        .errorAlert($error)
    }
}
