import SwiftUI

/// Creates a shared group on one screen: emoji, name, and the people in it
/// typed as chips. Create lands in the new group, where Invite is one tap.
struct NewGroupSheet: View {
    var onCreate: (LedgerGroup) -> Void

    @Environment(LedgerStore.self) private var ledger
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var emoji = "🏠"
    @State private var currency = ""
    @State private var people: [String] = []
    @State private var nextName = ""
    @State private var saving = false
    @State private var error: String?
    @FocusState private var focus: Field?

    enum Field { case name, person }

    private var canCreate: Bool { !name.trimmingCharacters(in: .whitespaces).isEmpty && !saving }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 22) {
                    GroupBadge(emoji: emoji, size: 76)
                        .padding(.top, 8)
                    EmojiStrip(selection: $emoji)
                    TextField("Group name", text: $name)
                        .font(.title2.weight(.semibold))
                        .multilineTextAlignment(.center)
                        .focused($focus, equals: .name)
                        .submitLabel(.next)
                        .onSubmit { focus = .person }
                        .padding(.vertical, 12)
                        .background(Theme.fill, in: .rect(cornerRadius: 14, style: .continuous))

                    VStack(alignment: .leading, spacing: 10) {
                        Text("People")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Theme.secondaryText)
                        FlowLayout(spacing: 8, alignment: .leading) {
                            PersonChip(name: String(localized: "You"), removable: false) {}
                            ForEach(Array(people.enumerated()), id: \.offset) { index, person in
                                PersonChip(name: person, removable: true) { people.remove(at: index) }
                            }
                        }
                        HStack {
                            TextField("Type a name and press Return", text: $nextName)
                                .focused($focus, equals: .person)
                                .submitLabel(.return)
                                .onSubmit {
                                    addPerson()
                                    focus = .person
                                }
                            if !nextName.trimmingCharacters(in: .whitespaces).isEmpty {
                                Button("Add", action: addPerson)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(Theme.accent)
                            }
                        }
                        .padding(.vertical, 10)
                        .padding(.horizontal, 14)
                        .background(Theme.fill, in: .rect(cornerRadius: 12, style: .continuous))
                        Text("They don't need the app yet. Invite them from the group later and they claim their name.")
                            .font(.footnote)
                            .foregroundStyle(Theme.secondaryText)
                    }

                    Menu {
                        Picker("Currency", selection: $currency) {
                            ForEach(Currency.common, id: \.self) { code in
                                Text(verbatim: "\(code) · \(Currency.name(code))").tag(code)
                            }
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Text("Primary currency")
                                .foregroundStyle(Theme.secondaryText)
                            Text(verbatim: currency)
                                .fontWeight(.semibold)
                            Image(systemName: "chevron.up.chevron.down")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(Theme.secondaryText)
                        }
                        .font(.subheadline)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(Theme.fill, in: .capsule)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 24)
                .padding(.bottom, 24)
            }
            .foregroundStyle(Theme.text)
            .background(Theme.background)
            .safeAreaInset(edge: .bottom) {
                Button {
                    Task { await create() }
                } label: {
                    Group {
                        if saving { ProgressView().tint(Theme.onAccent) } else { ProminentLabel(title: "Create group") }
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.glassProminent)
                .tint(Theme.accent)
                .controlSize(.large)
                .disabled(!canCreate)
                .padding(.horizontal, 20)
                .padding(.bottom, 8)
            }
            .navigationTitle("New group")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark", role: .cancel) { dismiss() }
                }
            }
            .onAppear {
                if currency.isEmpty { currency = ledger.defaultCurrency }
                focus = .name
            }
            .errorAlert($error)
        }
        .themedSheet()
    }

    private func addPerson() {
        let trimmed = nextName.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return }
        people.append(trimmed)
        nextName = ""
    }

    private func create() async {
        addPerson()
        guard canCreate else { return }
        saving = true
        defer { saving = false }
        do {
            let group = try await ledger.createGroup(CreateGroupBody(
                name: name.trimmingCharacters(in: .whitespaces), emoji: emoji,
                defaultCurrency: currency, members: people))
            dismiss()
            onCreate(group)
        } catch {
            self.error = error.localizedDescription
        }
    }
}

private struct PersonChip: View {
    var name: String
    var removable: Bool
    var onRemove: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            MemberAvatar(name: name, size: 22)
            Text(name)
                .font(.subheadline)
            if removable {
                Button(action: onRemove) {
                    Image(systemName: "xmark")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(Theme.secondaryText)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("Remove \(name)"))
            }
        }
        .padding(.leading, 4)
        .padding(.trailing, removable ? 10 : 12)
        .padding(.vertical, 4)
        .background(Theme.fill, in: .capsule)
    }
}

/// Name, emoji, currency and debt simplification; archiving.
struct GroupSettingsView: View {
    var group: LedgerGroup
    var onArchived: () -> Void

    @Environment(LedgerStore.self) private var ledger
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var emoji = ""
    @State private var currency = ""
    @State private var simplify = true
    @State private var saving = false
    @State private var confirmArchive = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    VStack(spacing: 14) {
                        GroupBadge(emoji: emoji, size: 64)
                        TextField("Group name", text: $name)
                            .font(.title3.weight(.semibold))
                            .multilineTextAlignment(.center)
                        EmojiStrip(selection: $emoji)
                    }
                    .frame(maxWidth: .infinity)
                }
                .listRowBackground(Color.clear)

                Section {
                    CurrencyPicker(title: "Primary currency", selection: $currency)
                        .themedRow()
                } footer: {
                    Text("Balances and settling up are in this currency. Expenses in other currencies count at the market rate on their date, or at the rate you enter.")
                }

                Section {
                    Toggle("Simplify debts", isOn: $simplify)
                        .tint(Theme.accent)
                        .themedRow()
                } footer: {
                    Text("With simplified debts, Even suggests the fewest payments that settle everyone, even between people who never shared an expense.")
                }

                Section {
                    Button("Delete group", systemImage: "archivebox", role: .destructive) {
                        confirmArchive = true
                    }
                    .foregroundStyle(Theme.negative)
                    .themedRow()
                } footer: {
                    Text("Deleting archives the group for everyone in it.")
                }
            }
            .themedList()
            .navigationTitle("Group settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark", role: .cancel) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", systemImage: "checkmark", role: .confirm) {
                        Task { await save() }
                    }
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || saving)
                }
            }
            .confirmationDialog("Delete \(group.name)?", isPresented: $confirmArchive, titleVisibility: .visible) {
                Button("Delete for everyone", role: .destructive) {
                    Task {
                        do {
                            try await ledger.archiveGroup(group.id)
                            dismiss()
                            onArchived()
                        } catch {
                            self.error = error.localizedDescription
                        }
                    }
                }
            } message: {
                Text("Everyone loses access to its expenses and balances.")
            }
            .onAppear {
                name = group.name
                emoji = group.emoji ?? "👥"
                currency = group.defaultCurrency
                simplify = group.simplifyDebts
            }
            .errorAlert($error)
        }
        .themedSheet()
    }

    private func save() async {
        saving = true
        defer { saving = false }
        do {
            try await ledger.updateGroup(group.id, UpdateGroupBody(
                name: name.trimmingCharacters(in: .whitespaces), emoji: emoji,
                defaultCurrency: currency, simplifyDebts: simplify))
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

struct EmojiStrip: View {
    @Binding var selection: String

    static let choices = ["🏠", "✈️", "🍜", "🍻", "🏖️", "🎉", "🚗", "🏕️", "🎁", "💼", "👨‍👩‍👧", "❤️", "⛷️", "🗾", "🛒", "⚽️"]

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(Self.choices, id: \.self) { emoji in
                    Button {
                        selection = emoji
                    } label: {
                        Text(emoji)
                            .font(.title2)
                            .frame(width: 44, height: 44)
                            .background(selection == emoji ? Theme.highlight.opacity(0.35) : Theme.fill, in: .circle)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 4)
        }
        .sensoryFeedback(.selection, trigger: selection)
    }
}

/// A row showing the currency code that opens a list of codes with their names.
struct CurrencyPicker: View {
    var title: LocalizedStringKey
    @Binding var selection: String

    var body: some View {
        NavigationLink {
            CurrencyList(selection: $selection)
        } label: {
            LabeledContent(title) {
                Text(verbatim: selection)
                    .foregroundStyle(Theme.secondaryText)
            }
        }
    }
}

struct CurrencyList: View {
    @Binding var selection: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        List(choices, id: \.self) { code in
            Button {
                selection = code
                dismiss()
            } label: {
                HStack(spacing: 12) {
                    Text(verbatim: code)
                        .font(.body.monospaced().weight(.semibold))
                        .frame(width: 48, alignment: .leading)
                    Text(Currency.name(code))
                        .foregroundStyle(Theme.secondaryText)
                    Spacer()
                    if code == selection {
                        Image(systemName: "checkmark")
                            .foregroundStyle(Theme.accent)
                    }
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .themedRow()
        }
        .themedList()
        .navigationTitle("Currency")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var choices: [String] {
        var codes = Currency.common
        if !selection.isEmpty, !codes.contains(selection) { codes.insert(selection, at: 0) }
        return codes
    }
}
