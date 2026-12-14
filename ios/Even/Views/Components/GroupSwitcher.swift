import SwiftUI

extension AppModel {
    /// The group the tabs show: the chosen one while it still exists, else the personal ledger.
    func groupId(in ledger: LedgerStore) -> String? {
        if let id = currentGroupId, ledger.groups.contains(where: { $0.id == id }) { return id }
        return ledger.personalGroup?.id ?? ledger.sharedGroups.first?.id
    }
}

extension LedgerStore {
    /// "🗾 Japan trip", or "My ledger" for the personal ledger.
    func title(ofGroup id: String?) -> String {
        guard let id, let group = groups.first(where: { $0.id == id }) else { return "" }
        if group.isPersonal { return String(localized: "My ledger") }
        return group.emoji.map { "\($0) \(group.name)" } ?? group.name
    }
}

/// The current group's name under the title and a ☰ button that switches groups.
private struct GroupContext: ViewModifier {
    @Environment(AppModel.self) private var model
    @Environment(LedgerStore.self) private var ledger
    @State private var switching = false

    func body(content: Content) -> some View {
        content
            .navigationSubtitle(ledger.title(ofGroup: model.groupId(in: ledger)))
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        switching = true
                    } label: {
                        Image(systemName: "line.3.horizontal")
                    }
                    .accessibilityLabel("Switch group")
                }
            }
            .sheet(isPresented: $switching) {
                GroupSwitcherSheet()
            }
    }
}

extension View {
    func groupContext() -> some View {
        modifier(GroupContext())
    }
}

/// Every group with your balance in it; picking one makes it the current group.
struct GroupSwitcherSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(LedgerStore.self) private var ledger
    @Environment(\.dismiss) private var dismiss
    @State private var creating = false
    @State private var joining = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if let personal = ledger.personalGroup {
                        row(personal) {
                            GroupBadge(emoji: nil, size: 42, personal: true)
                            Text("My ledger")
                                .font(.body.weight(.medium))
                            Spacer()
                        }
                    }
                    ForEach(ledger.sharedGroups) { group in
                        row(group) {
                            GroupBadge(emoji: group.emoji, size: 42)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(group.name)
                                    .font(.body.weight(.medium))
                                    .lineLimit(1)
                                Text("\(group.memberCount) people")
                                    .font(.subheadline)
                                    .foregroundStyle(Theme.secondaryText)
                            }
                            Spacer(minLength: 8)
                            MyBalanceLabel(balance: group.myBalance)
                        }
                    }
                }
                Section {
                    Button {
                        creating = true
                    } label: {
                        Label("New group", systemImage: "plus")
                    }
                    .themedRow()
                    Button {
                        joining = true
                    } label: {
                        Label("Join with a link", systemImage: "link")
                    }
                    .themedRow()
                }
            }
            .themedList()
            .navigationTitle("Groups")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", systemImage: "xmark", role: .close) { dismiss() }
                }
            }
            .sheet(isPresented: $creating) {
                NewGroupSheet { group in
                    model.show(groupId: group.id)
                    dismiss()
                }
            }
            .sheet(isPresented: $joining) {
                JoinGroupSheet(code: nil)
            }
        }
        .presentationDetents([.medium, .large])
        .themedSheet()
    }

    private func row<Content: View>(_ group: GroupSummary, @ViewBuilder content: () -> Content) -> some View {
        let selected = model.groupId(in: ledger) == group.id
        return Button {
            model.currentGroupId = group.id
            dismiss()
        } label: {
            HStack(spacing: 14) {
                content()
                if selected {
                    Image(systemName: "checkmark")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(Theme.accent)
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .themedRow()
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
