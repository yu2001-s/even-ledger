import SwiftUI

/// The people in a group: add placeholders, rename, remove, invite someone to
/// claim their placeholder, or leave.
struct MembersView: View {
    var groupId: String

    @Environment(LedgerStore.self) private var ledger
    @Environment(\.dismiss) private var dismiss
    @State private var newName = ""
    @State private var addingMember = false
    @State private var renaming: Member?
    @State private var renameText = ""
    @State private var inviteFor: Member?
    @State private var confirmLeave = false
    @State private var error: String?

    private var group: LedgerGroup? { ledger.details[groupId] }

    var body: some View {
        NavigationStack {
            List {
                if let group {
                    Section {
                        ForEach(group.activeMembers) { member in
                            row(member, group: group)
                                .themedRow()
                        }
                        Button("Add someone", systemImage: "person.badge.plus") {
                            newName = ""
                            addingMember = true
                        }
                        .foregroundStyle(Theme.accent)
                        .themedRow()
                    } footer: {
                        Text("Add people who don't use Even by name. Later, send them an invite link so they can claim their spot and history.")
                    }

                    let former = group.members.filter { !$0.active }
                    if !former.isEmpty {
                        Section("Former members") {
                            ForEach(former) { member in
                                HStack(spacing: 12) {
                                    MemberAvatar(name: member.name, size: 32, dimmed: true)
                                    Text(member.name).foregroundStyle(Theme.secondaryText)
                                }
                                .themedRow()
                            }
                        }
                    }

                    Section {
                        Button("Leave group", systemImage: "rectangle.portrait.and.arrow.right", role: .destructive) {
                            confirmLeave = true
                        }
                        .foregroundStyle(Theme.negative)
                        .themedRow()
                    } footer: {
                        Text("You can leave once your balance in this group is zero.")
                    }
                }
            }
            .themedList()
            .navigationTitle("Members")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", systemImage: "xmark", role: .close) { dismiss() }
                }
            }
            .alert("Add someone", isPresented: $addingMember) {
                TextField("Name", text: $newName)
                Button("Add") { run { try await ledger.addMember(groupId: groupId, name: newName) } }
                    .disabled(newName.trimmingCharacters(in: .whitespaces).isEmpty)
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("They can join later from an invite link.")
            }
            .alert("Rename", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
                TextField("Name", text: $renameText)
                Button("Save") {
                    if let member = renaming {
                        run { try await ledger.renameMember(groupId: groupId, memberId: member.id, name: renameText) }
                    }
                }
                Button("Cancel", role: .cancel) {}
            }
            .confirmationDialog("Leave this group?", isPresented: $confirmLeave, titleVisibility: .visible) {
                Button("Leave", role: .destructive) {
                    run {
                        try await ledger.leaveGroup(groupId)
                        dismiss()
                    }
                }
            } message: {
                Text("Your past expenses stay in the group under your name.")
            }
            .sheet(item: $inviteFor) { member in
                if let group { InviteSheet(group: group, memberId: member.id) }
            }
            .errorAlert($error)
        }
        .themedSheet()
    }

    private func row(_ member: Member, group: LedgerGroup) -> some View {
        HStack(spacing: 12) {
            MemberAvatar(name: member.name, size: 36, dimmed: member.isPlaceholder)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(member.name)
                    if member.isMe {
                        Text("You")
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 6).padding(.vertical, 1)
                            .background(Theme.fill, in: .capsule)
                    }
                }
                if member.isPlaceholder {
                    Text("Hasn't joined yet").font(.caption).foregroundStyle(Theme.secondaryText)
                }
            }
            Spacer()
            if member.isPlaceholder {
                Button("Invite") { inviteFor = member }
                    .buttonStyle(.glass)
                    .controlSize(.small)
            }
        }
        .swipeActions(edge: .trailing) {
            if !member.isMe {
                Button("Remove", systemImage: "trash", role: .destructive) {
                    run { try await ledger.removeMember(groupId: groupId, memberId: member.id) }
                }
            }
            Button("Rename", systemImage: "pencil") {
                renameText = member.name
                renaming = member
            }
            .tint(Theme.accent)
        }
        .contextMenu {
            Button("Rename", systemImage: "pencil") {
                renameText = member.name
                renaming = member
            }
            if member.isPlaceholder {
                Button("Invite to claim", systemImage: "link") { inviteFor = member }
            }
        }
    }

    private func run(_ action: @escaping @MainActor () async throws -> Void) {
        Task {
            do { try await action() } catch let failure as APIError {
                error = switch failure.code {
                case "member_in_use": String(localized: "This person is part of expenses, so they can't be removed. Their balance must stay visible.")
                case "unsettled": String(localized: "Settle up first: your balance in this group isn't zero.")
                default: failure.message
                }
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}
