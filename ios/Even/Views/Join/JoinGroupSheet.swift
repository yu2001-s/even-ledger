import SwiftUI

/// Joins a group from an invite link (`/join/<code>`), or from a pasted link
/// or code when opened from Home.
struct JoinGroupSheet: View {
    @State var code: String?

    @Environment(AppModel.self) private var model
    @Environment(LedgerStore.self) private var ledger
    @Environment(\.dismiss) private var dismiss
    @State private var entered = ""
    @State private var preview: InvitePreview?
    @State private var claim: String?
    @State private var loading = false
    @State private var joining = false
    @State private var error: String?
    @State private var loadError: String?

    var body: some View {
        NavigationStack {
            Group {
                if let preview {
                    previewView(preview)
                } else if code != nil, loadError == nil {
                    ProgressView()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    entryView
                }
            }
            .foregroundStyle(Theme.text)
            .background(Theme.background)
            .navigationTitle("Join a group")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", systemImage: "xmark", role: .close) { dismiss() }
                }
            }
            .task(id: code) { await load() }
            .errorAlert($error)
        }
        .themedSheet()
    }

    private var entryView: some View {
        Form {
            Section {
                TextField("Invite link or code", text: $entered)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .onSubmit(lookUp)
                    .themedRow()
                Button("Continue", action: lookUp)
                    .foregroundStyle(Theme.accent)
                    .disabled(DeepLink.joinCode(from: entered) == nil)
                    .themedRow()
            } footer: {
                if let loadError {
                    Text(loadError).foregroundStyle(Theme.negative)
                } else {
                    Text("Paste the link someone shared with you.")
                }
            }
        }
        .themedList()
        .onAppear {
            if entered.isEmpty, let pasted = UIPasteboard.general.string,
               pasted.contains("/join/"), DeepLink.joinCode(from: pasted) != nil {
                entered = pasted
            }
        }
    }

    private func lookUp() {
        guard let parsed = DeepLink.joinCode(from: entered) else { return }
        loadError = nil
        code = parsed
    }

    @ViewBuilder
    private func previewView(_ preview: InvitePreview) -> some View {
        let claimable = preview.claimable.filter(\.active)
        List {
            Section {
                VStack(spacing: 10) {
                    GroupBadge(emoji: preview.group.emoji, size: 72)
                    Text(preview.group.name)
                        .font(.title.weight(.bold))
                        .multilineTextAlignment(.center)
                    Text("\(preview.group.memberCount) people")
                        .foregroundStyle(Theme.secondaryText)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
            }
            .listRowBackground(Color.clear)

            if preview.alreadyMember {
                Section {
                    Label("You're already in this group.", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(Theme.accent)
                        .themedRow()
                }
            } else if !claimable.isEmpty {
                Section {
                    ForEach(claimable) { member in
                        Button {
                            claim = member.id
                        } label: {
                            HStack(spacing: 12) {
                                MemberAvatar(name: member.name, size: 32)
                                Text(member.name)
                                Spacer()
                                if claim == member.id {
                                    Image(systemName: "checkmark").foregroundStyle(Theme.accent)
                                }
                            }
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .themedRow()
                    }
                    Button {
                        claim = nil
                    } label: {
                        HStack {
                            Text("I'm not on this list")
                            Spacer()
                            if claim == nil {
                                Image(systemName: "checkmark").foregroundStyle(Theme.accent)
                            }
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .themedRow()
                } header: {
                    Text("Are you one of these people?")
                } footer: {
                    Text("Pick your name to take over the expenses already recorded for you.")
                }
            }
        }
        .themedList()
        .safeAreaInset(edge: .bottom) {
            Button {
                Task { await join(preview) }
            } label: {
                Group {
                    if joining {
                        ProgressView().tint(Theme.onAccent)
                    } else {
                        ProminentLabel(title: preview.alreadyMember ? "Open group" : "Join group")
                    }
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.glassProminent)
            .tint(Theme.accent)
            .controlSize(.large)
            .disabled(joining)
            .padding(.horizontal, 20)
            .padding(.bottom, 8)
        }
    }

    private func load() async {
        guard let code, preview == nil else { return }
        loading = true
        defer { loading = false }
        do {
            let loaded = try await ledger.invitePreview(code: code)
            preview = loaded
        } catch {
            loadError = (error as? APIError)?.status == 404
                ? String(localized: "This invite link isn't valid anymore. Ask for a new one.")
                : error.localizedDescription
            self.code = nil
        }
    }

    private func join(_ preview: InvitePreview) async {
        guard let code else { return }
        joining = true
        defer { joining = false }
        do {
            if !preview.alreadyMember {
                _ = try await ledger.acceptInvite(code: code, memberId: claim)
            }
            model.show(groupId: preview.group.id)
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}
