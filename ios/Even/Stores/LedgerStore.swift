import Foundation
import Observation

/// One group's loaded expenses and where the next page starts.
struct ExpenseList: Sendable {
    var items: [Expense] = []
    var next: String?
    var query = ""
    var loaded = false
}

/// Everything the signed-in person can see, kept in memory, mirrored to disk,
/// and refreshed from the API. Views read it directly; every change goes
/// through the API first and then refreshes the affected pieces.
@MainActor
@Observable
final class LedgerStore {
    private(set) var me: User?
    private(set) var groups: [GroupSummary] = []
    private(set) var details: [String: LedgerGroup] = [:]
    private(set) var expenses: [String: ExpenseList] = [:]
    private(set) var activity: [Activity] = []
    private(set) var activityNext: String?
    private(set) var isRefreshing = false
    /// Bumped after any change, so screens that load their own data (Stats) reload.
    private(set) var revision = 0
    /// Overview's last spending numbers per group and scope, so a card that
    /// appears again shows them at once instead of a dash.
    var recentSpending: [String: RecentSpending] = [:]

    @ObservationIgnored private let api: APIClient

    init(api: APIClient) {
        self.api = api
    }

    struct RecentSpending {
        var month: Spending
        var week: [Date: Decimal]
    }

    // MARK: Derived

    var personalGroup: GroupSummary? {
        if let id = me?.personalGroupId, let group = groups.first(where: { $0.id == id }) { return group }
        return groups.first(where: \.isPersonal)
    }

    var sharedGroups: [GroupSummary] {
        groups.filter { !$0.isPersonal }.sorted { $0.updatedAt > $1.updatedAt }
    }

    var defaultCurrency: String { me?.defaultCurrency ?? "TWD" }

    /// What the person is owed (positive) or owes (negative) across shared
    /// groups, per currency, the default currency first.
    var overallBalance: [Money] {
        var totals: [String: Decimal] = [:]
        for group in sharedGroups {
            for money in group.myBalance { totals[money.currency, default: 0] += money.amount }
        }
        let preferred = defaultCurrency
        return totals
            .filter { $0.value != 0 }
            .map { Money(currency: $0.key, amount: $0.value) }
            .sorted {
                if $0.currency == preferred { return true }
                if $1.currency == preferred { return false }
                return $0.currency < $1.currency
            }
    }

    // MARK: Cache

    func loadCache() {
        guard let snapshot = DiskCache.load() else { return }
        me = snapshot.me
        groups = snapshot.groups
        details = snapshot.details
        activity = snapshot.activity
        for (id, items) in snapshot.expenses {
            expenses[id] = ExpenseList(items: items, next: nil, query: "", loaded: false)
        }
    }

    private func saveCache() {
        let unfiltered = expenses.filter { $0.value.query.isEmpty }
        DiskCache.save(LedgerSnapshot(
            me: me, groups: groups, details: details,
            expenses: unfiltered.mapValues { Array($0.items.prefix(100)) },
            activity: Array(activity.prefix(100))))
    }

    func reset() {
        me = nil
        groups = []
        details = [:]
        expenses = [:]
        activity = []
        activityNext = nil
        recentSpending = [:]
        DiskCache.clear()
    }

    // MARK: Loading

    /// Profile, groups and the first page of activity.
    func refreshAll() async throws {
        isRefreshing = true
        defer { isRefreshing = false }
        async let meRequest: User = api.get("v1/me")
        async let groupsRequest: GroupList = api.get("v1/groups")
        async let activityRequest: ActivityPage = api.get("v1/activity", query: ["limit": "50"])
        let (user, list, page) = try await (meRequest, groupsRequest, activityRequest)
        me = user
        groups = list.groups
        activity = page.activity
        activityNext = page.next
        revision += 1
        saveCache()
    }

    func refreshGroups() async throws {
        let list: GroupList = try await api.get("v1/groups")
        groups = list.groups
        saveCache()
    }

    @discardableResult
    func refreshGroup(_ id: String) async throws -> LedgerGroup {
        let group: LedgerGroup = try await api.get("v1/groups/\(id)")
        store(group)
        return group
    }

    private func store(_ group: LedgerGroup) {
        details[group.id] = group
        if let index = groups.firstIndex(where: { $0.id == group.id }) {
            groups[index] = group.summary
        } else {
            groups.append(group.summary)
        }
        saveCache()
    }

    func loadExpenses(groupId: String, query: String = "", reset: Bool) async throws {
        var list = expenses[groupId] ?? ExpenseList()
        if reset || list.query != query {
            list.next = nil
        } else if list.loaded && list.next == nil {
            return
        }
        let page: ExpensePage = try await api.get(
            "v1/groups/\(groupId)/expenses",
            query: ["limit": "50", "before": reset || list.query != query ? nil : list.next,
                    "q": query.isEmpty ? nil : query])
        if reset || list.query != query {
            list.items = page.expenses
        } else {
            let known = Set(list.items.map(\.id))
            list.items += page.expenses.filter { !known.contains($0.id) }
        }
        list.next = page.next
        list.query = query
        list.loaded = true
        expenses[groupId] = list
        if query.isEmpty { saveCache() }
    }

    func loadMoreActivity() async throws {
        guard let next = activityNext else { return }
        let page: ActivityPage = try await api.get("v1/activity", query: ["limit": "50", "before": next])
        let known = Set(activity.map(\.id))
        activity += page.activity.filter { !known.contains($0.id) }
        activityNext = page.next
    }

    func refreshActivity() async throws {
        let page: ActivityPage = try await api.get("v1/activity", query: ["limit": "50"])
        activity = page.activity
        activityNext = page.next
        saveCache()
    }

    func expense(_ id: String) async throws -> Expense {
        try await api.get("v1/expenses/\(id)")
    }

    /// My share of spending (scope nil), or with `wholeGroup` everything spent in `groupId`.
    func spending(from: Date, to: Date, currency: String, groupId: String?, wholeGroup: Bool = false) async throws -> Spending {
        try await api.get("v1/stats/spending", query: [
            "from": APIDate.string(from: from),
            "to": APIDate.string(from: to),
            "currency": currency,
            "group_id": groupId,
            "scope": wholeGroup ? "group" : nil,
        ])
    }

    /// The market rate an expense in `from` on `date` would get in a group using `to`.
    func marketRate(from: String, to: String, on date: Date) async throws -> Decimal {
        let quote: RateQuote = try await api.get("v1/rates", query: [
            "from": from, "to": to, "date": APIDate.string(from: date),
        ])
        return quote.rate
    }

    /// Refreshes what a change in `groupId` touches; failures are ignored
    /// because the change itself already succeeded.
    private func didChange(groupId: String) async {
        revision += 1
        async let group = try? refreshGroup(groupId)
        async let list: Void? = try? loadExpenses(groupId: groupId, reset: true)
        async let feed: Void? = try? refreshActivity()
        _ = await (group, list, feed)
    }

    // MARK: Profile

    func updateMe(name: String? = nil, defaultCurrency: String? = nil) async throws {
        me = try await api.send("PATCH", "v1/me", body: UpdateMeBody(name: name, defaultCurrency: defaultCurrency))
        revision += 1
        saveCache()
    }

    // MARK: Groups

    func createGroup(_ body: CreateGroupBody) async throws -> LedgerGroup {
        let group: LedgerGroup = try await api.send("POST", "v1/groups", body: body)
        store(group)
        expenses[group.id] = ExpenseList(loaded: true)
        try? await refreshActivity()
        return group
    }

    func updateGroup(_ id: String, _ body: UpdateGroupBody) async throws {
        let group: LedgerGroup = try await api.send("PATCH", "v1/groups/\(id)", body: body)
        store(group)
        revision += 1
    }

    func archiveGroup(_ id: String) async throws {
        try await api.send("DELETE", "v1/groups/\(id)")
        forget(groupId: id)
    }

    func leaveGroup(_ id: String) async throws {
        try await api.send("POST", "v1/groups/\(id)/leave")
        forget(groupId: id)
    }

    private func forget(groupId: String) {
        groups.removeAll { $0.id == groupId }
        details[groupId] = nil
        expenses[groupId] = nil
        revision += 1
        saveCache()
        Task { try? await refreshActivity() }
    }

    func addMember(groupId: String, name: String) async throws {
        let _: Member = try await api.send("POST", "v1/groups/\(groupId)/members", body: NameBody(name: name))
        await didChange(groupId: groupId)
    }

    func renameMember(groupId: String, memberId: String, name: String) async throws {
        let _: Member = try await api.send(
            "PATCH", "v1/groups/\(groupId)/members/\(memberId)", body: NameBody(name: name))
        await didChange(groupId: groupId)
    }

    func removeMember(groupId: String, memberId: String) async throws {
        try await api.send("DELETE", "v1/groups/\(groupId)/members/\(memberId)")
        await didChange(groupId: groupId)
    }

    func createInvite(groupId: String, memberId: String? = nil) async throws -> Invite {
        try await api.send("POST", "v1/groups/\(groupId)/invites", body: MemberRefBody(memberId: memberId))
    }

    func invitePreview(code: String) async throws -> InvitePreview {
        try await api.get("v1/invites/\(code)")
    }

    func acceptInvite(code: String, memberId: String?) async throws -> LedgerGroup {
        let group: LedgerGroup = try await api.send(
            "POST", "v1/invites/\(code)/accept", body: MemberRefBody(memberId: memberId))
        store(group)
        await didChange(groupId: group.id)
        return group
    }

    // MARK: Expenses

    @discardableResult
    func saveExpense(groupId: String, editing id: String?, body: ExpenseBody) async throws -> Expense {
        let expense: Expense = if let id {
            try await api.send("PATCH", "v1/expenses/\(id)", body: body)
        } else {
            try await api.send("POST", "v1/groups/\(groupId)/expenses", body: body)
        }
        upsert(expense)
        await didChange(groupId: expense.groupId)
        if let id, expense.groupId != groupId {
            expenses[groupId]?.items.removeAll { $0.id == id }
            await didChange(groupId: groupId)
        }
        return expense
    }

    func deleteExpense(_ expense: Expense) async throws {
        try await api.send("DELETE", "v1/expenses/\(expense.id)")
        expenses[expense.groupId]?.items.removeAll { $0.id == expense.id }
        await didChange(groupId: expense.groupId)
    }

    @discardableResult
    func recordPayment(groupId: String, body: PaymentBody) async throws -> Expense {
        let payment: Expense = try await api.send("POST", "v1/groups/\(groupId)/payments", body: body)
        upsert(payment)
        await didChange(groupId: groupId)
        return payment
    }

    private func upsert(_ expense: Expense) {
        var list = expenses[expense.groupId] ?? ExpenseList()
        if let index = list.items.firstIndex(where: { $0.id == expense.id }) {
            list.items[index] = expense
        } else {
            list.items.insert(expense, at: 0)
        }
        expenses[expense.groupId] = list
    }

    // MARK: Agents

    func agents() async throws -> AgentsInfo {
        try await api.get("v1/agents")
    }

    func createToken(label: String) async throws -> CreatedToken {
        try await api.send("POST", "v1/agents/tokens", body: TokenBody(label: label))
    }

    func revokeToken(_ id: String) async throws {
        try await api.send("DELETE", "v1/agents/tokens/\(id)")
    }

    func revokeGrant(_ id: String) async throws {
        try await api.send("DELETE", "v1/agents/grants/\(id)")
    }

    func connectRequest(_ ref: String) async throws -> AgentConnectRequest {
        try await api.get("v1/agent-connect/\(ref)")
    }

    func approveConnect(_ id: String) async throws {
        try await api.send("POST", "v1/agent-connect/\(id)/approve")
    }

    func denyConnect(_ id: String) async throws {
        try await api.send("POST", "v1/agent-connect/\(id)/deny")
    }
}
