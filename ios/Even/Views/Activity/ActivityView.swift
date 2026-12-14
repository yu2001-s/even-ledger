import SwiftUI

/// What happened in a group (or all of the person's groups), with agent actions marked.
struct ActivityList: View {
    var groupId: String?

    @Environment(LedgerStore.self) private var ledger
    @State private var error: String?
    @State private var loadingMore = false
    @State private var opened: OpenedExpense?

    struct OpenedExpense: Identifiable {
        var id: String
    }

    private var items: [Activity] {
        ledger.activity.filter { groupId == nil || $0.groupId == groupId }
    }

    var body: some View {
        List {
            ForEach(items) { item in
                Group {
                    if let expenseId = item.expenseId, !item.action.hasSuffix(".deleted") {
                        Button {
                            opened = OpenedExpense(id: expenseId)
                        } label: {
                            ActivityRow(item: item, showsGroup: groupId == nil)
                                .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                    } else {
                        ActivityRow(item: item, showsGroup: groupId == nil)
                    }
                }
                .themedRow()
            }
            if ledger.activityNext != nil {
                HStack {
                    Spacer()
                    ProgressView()
                    Spacer()
                }
                .listRowBackground(Color.clear)
                .task {
                    guard !loadingMore else { return }
                    loadingMore = true
                    defer { loadingMore = false }
                    try? await ledger.loadMoreActivity()
                }
            }
        }
        .themedList()
        .overlay {
            if items.isEmpty {
                ContentUnavailableView {
                    Label("No activity yet", systemImage: "clock")
                } description: {
                    Text("Expenses, payments and changes in your groups show up here — including what your agents do for you.")
                }
            }
        }
        .navigationTitle("Activity")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable {
            do { try await ledger.refreshActivity() } catch { self.error = error.localizedDescription }
        }
        .sheet(item: $opened) { opened in
            ExpenseLoaderSheet(expenseId: opened.id)
        }
        .errorAlert($error)
    }
}

struct ActivityRow: View {
    var item: Activity
    /// Whether to name the group; off inside one group's own feed.
    var showsGroup = true

    @Environment(LedgerStore.self) private var ledger

    private var groupName: String {
        item.groupId == ledger.me?.personalGroupId ? String(localized: "My ledger") : item.groupName
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            // Who did it, with what they did as a small badge; agents get a sparkle.
            MemberAvatar(name: item.actor.userName, size: 38)
                .overlay(alignment: .bottomTrailing) {
                    Image(systemName: item.actor.isAgent ? "sparkles" : icon.symbol)
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(item.actor.isAgent ? Theme.onAccent : icon.color)
                        .frame(width: 19, height: 19)
                        .background(item.actor.isAgent ? Theme.agent : Theme.fill, in: .circle)
                        .overlay(Circle().stroke(Theme.surface, lineWidth: 2))
                        .offset(x: 4, y: 4)
                }
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 4) {
                Text(item.summary)
                    .font(.subheadline)
                    .foregroundStyle(Theme.text)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 6) {
                    if showsGroup {
                        Text(groupName)
                            .lineLimit(1)
                        Text(verbatim: "·")
                    }
                    Text(item.createdAt, format: .relative(presentation: .named))
                        .lineLimit(1)
                }
                .font(.caption)
                .foregroundStyle(Theme.secondaryText)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 4)
    }

    private var icon: (symbol: String, color: Color) {
        switch item.action {
        case "expense.created": ("plus", Theme.accent)
        case "expense.updated": ("pencil", Theme.text)
        case "expense.deleted": ("trash", Theme.negative)
        case "payment.created": ("arrow.left.arrow.right", Theme.positive)
        case "group.created", "group.updated": ("person.3.fill", Theme.text)
        case "member.added", "member.joined": ("person.badge.plus", Theme.text)
        case "member.removed": ("person.badge.minus", Theme.secondaryText)
        default:
            if item.action.hasPrefix("payment.") { ("arrow.left.arrow.right", Theme.positive) }
            else if item.action.hasPrefix("member.") { ("person.fill", Theme.text) }
            else { ("circle.fill", Theme.secondaryText) }
        }
    }
}
