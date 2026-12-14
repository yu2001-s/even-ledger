import SwiftUI

/// Every expense and payment in the current group, newest first, grouped by month.
struct RecordsView: View {
    @Environment(AppModel.self) private var model
    @Environment(LedgerStore.self) private var ledger
    @State private var query = ""
    @State private var editing: Expense?
    @State private var error: String?
    @State private var loadingMore = false

    private var groupId: String? { model.groupId(in: ledger) }
    private var group: LedgerGroup? { groupId.flatMap { ledger.details[$0] } }
    private var list: ExpenseList { groupId.flatMap { ledger.expenses[$0] } ?? ExpenseList() }

    var body: some View {
        NavigationStack {
            content
                .navigationTitle("Records")
                .groupContext()
                .searchable(text: $query, prompt: Text("Search records"))
                .refreshable { await reload() }
                .task(id: groupId) { await reload() }
                .task(id: "\(groupId ?? "")-\(query)") {
                    guard let groupId, group != nil else { return }
                    try? await Task.sleep(for: .milliseconds(300))
                    guard !Task.isCancelled else { return }
                    do { try await ledger.loadExpenses(groupId: groupId, query: query, reset: true) } catch {
                        if !Task.isCancelled { self.error = error.localizedDescription }
                    }
                }
                .sheet(item: $editing) { expense in
                    ExpenseSheet(expense: expense)
                }
                .errorAlert($error)
        }
    }

    @ViewBuilder
    private var content: some View {
        if let group {
            List {
                if list.items.isEmpty, list.loaded {
                    Group {
                        if query.isEmpty {
                            ContentUnavailableView {
                                Label(group.isPersonal ? "Nothing logged yet" : "No expenses yet",
                                      systemImage: group.isPersonal ? "book.closed" : "receipt")
                            } description: {
                                Text(group.isPersonal
                                     ? "Log what you spend to see where your money goes."
                                     : "Add the first expense and Even keeps track of who owes whom.")
                            }
                        } else {
                            ContentUnavailableView.search(text: query)
                        }
                    }
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                }

                ForEach(monthSections, id: \.month) { section in
                    Section {
                        ForEach(section.items) { expense in
                            Button {
                                editing = expense
                            } label: {
                                RecordRow(expense: expense, group: group)
                                    .contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                            .listRowBackground(Theme.background)
                            .listRowSeparatorTint(Theme.separator)
                            .alignmentGuide(.listRowSeparatorLeading) { _ in 56 }
                            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                Button("Delete", systemImage: "trash", role: .destructive) {
                                    Task {
                                        do { try await ledger.deleteExpense(expense) } catch {
                                            self.error = error.localizedDescription
                                        }
                                    }
                                }
                                .tint(Theme.negative)
                            }
                        }
                    } header: {
                        Text(section.title)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(Theme.text)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(Theme.fill, in: .capsule)
                            .textCase(nil)
                    }
                }

                if list.next != nil {
                    HStack {
                        Spacer()
                        ProgressView()
                        Spacer()
                    }
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .task {
                        guard let groupId, !loadingMore else { return }
                        loadingMore = true
                        defer { loadingMore = false }
                        try? await ledger.loadExpenses(groupId: groupId, query: query, reset: false)
                    }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(Theme.background)
        } else {
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Theme.background)
        }
    }

    private struct MonthSection {
        var month: String
        var title: String
        var items: [Expense]
    }

    private var monthSections: [MonthSection] {
        var sections: [MonthSection] = []
        for expense in list.items {
            let month = String(expense.date.prefix(7))
            if let last = sections.indices.last, sections[last].month == month {
                sections[last].items.append(expense)
            } else {
                let title = expense.day.formatted(.dateTime.year().month(.abbreviated))
                sections.append(MonthSection(month: month, title: title, items: [expense]))
            }
        }
        return sections
    }

    private func reload() async {
        guard let groupId else { return }
        do {
            async let detail = ledger.refreshGroup(groupId)
            async let expenses: Void = ledger.loadExpenses(groupId: groupId, query: query, reset: true)
            _ = try await (detail, expenses)
        } catch {
            if !Task.isCancelled, group == nil || (error as? APIError)?.code != "network" {
                self.error = error.localizedDescription
            }
        }
    }
}

// MARK: Rows

/// Icon, name and category on the left; date and amount on the right.
struct RecordRow: View {
    var expense: Expense
    var group: LedgerGroup

    var body: some View {
        HStack(spacing: 12) {
            CategoryIcon(category: expense.categoryValue, size: 42)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    Text(title)
                        .font(.body.weight(.semibold))
                        .foregroundStyle(Theme.text)
                        .lineLimit(1)
                    if expense.createdBy.isAgent {
                        Image(systemName: "sparkles")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Theme.agent)
                            .accessibilityLabel(Text("Added by \(expense.createdBy.agentName ?? String(localized: "Agent"))"))
                    }
                }
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 3) {
                Text(dateLine)
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
                    .lineLimit(1)
                Text(Currency.format(expense.amount, expense.currency))
                    .moneyFont(.body)
                    .foregroundStyle(Theme.text)
            }
        }
        .padding(.vertical, 4)
    }

    /// The date, plus what a foreign-currency expense counts as: "Oct 20 · ≈ NT$866".
    private var dateLine: String {
        let day = expense.day.formatted(.dateTime.month(.abbreviated).day())
        guard let converted = expense.converted else { return day }
        return "\(day) · ≈ \(converted.formatted)"
    }

    private var title: String {
        if expense.isPayment, let from = expense.paidBy.first?.memberId, let to = expense.split.lines.first?.memberId {
            return PaymentTitle.string(from: from, to: to, in: group)
        }
        return expense.description
    }

    /// The category, and in a shared group who paid: "Groceries · Bob paid".
    private var subtitle: String {
        let category = String(localized: expense.categoryValue.title)
        if group.isPersonal || expense.isPayment { return category }
        if expense.paidBy.count == 1, let payer = expense.paidBy.first {
            let who = group.member(payer.memberId)?.isMe == true
                ? String(localized: "You paid")
                : String(localized: "\(group.memberName(payer.memberId)) paid")
            return "\(category) · \(who)"
        }
        return "\(category) · \(String(localized: "\(expense.paidBy.count) people paid"))"
    }
}

/// "You paid Mom back", "Dad paid you back", "Dad paid Mom back".
enum PaymentTitle {
    static func string(from: String, to: String, in group: LedgerGroup) -> String {
        if group.member(from)?.isMe == true {
            return String(localized: "You paid \(group.memberName(to)) back")
        }
        if group.member(to)?.isMe == true {
            return String(localized: "\(group.memberName(from)) paid you back")
        }
        return String(localized: "\(group.memberName(from)) paid \(group.memberName(to)) back")
    }
}
