import SwiftUI

enum OverviewSheet: String, Identifiable {
    case members, settleUp, invite

    var id: String { rawValue }
}

/// The current group at a glance: who's in it, what it spent, who owes whom,
/// and what changed lately (agents included).
struct OverviewView: View {
    @Environment(AppModel.self) private var model
    @Environment(LedgerStore.self) private var ledger
    @State private var sheet: OverviewSheet?
    @State private var error: String?

    private var groupId: String? { model.groupId(in: ledger) }
    private var group: LedgerGroup? { groupId.flatMap { ledger.details[$0] } }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    if let group {
                        if !group.isPersonal {
                            MembersCard(group: group) { sheet = .members }
                        }
                        SpendingCard(group: group)
                        if !group.isPersonal {
                            BalancesCard(group: group)
                            if !group.settlements.isEmpty {
                                DebtsCard(group: group) { sheet = .settleUp }
                            }
                            ActivityCard(groupId: group.id)
                        } else {
                            RecentRecordsCard(group: group)
                        }
                    } else {
                        ProgressView()
                            .frame(maxWidth: .infinity, minHeight: 300)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
            }
            .background(Theme.background)
            .navigationTitle("Overview")
            .groupContext()
            .refreshable { await reload() }
            .task(id: groupId) { await reload() }
            .sheet(item: $sheet) { sheet in
                if let group {
                    switch sheet {
                    case .members: MembersView(groupId: group.id)
                    case .settleUp: SettleUpSheet(group: group)
                    case .invite: InviteSheet(group: group, memberId: nil)
                    }
                }
            }
            .errorAlert($error)
        }
    }

    private func reload() async {
        guard let groupId else { return }
        do {
            try await ledger.refreshGroup(groupId)
            if ledger.details[groupId]?.isPersonal == true {
                try await ledger.loadExpenses(groupId: groupId, reset: true)
            }
        } catch {
            if !Task.isCancelled, group == nil { self.error = error.localizedDescription }
        }
    }
}

// MARK: Members

/// You on the left, everyone else as a row of faces on the right.
private struct MembersCard: View {
    var group: LedgerGroup
    var onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 12) {
                MemberAvatar(name: group.me?.name ?? "?", size: 40)
                Text(group.me?.name ?? "")
                    .font(.headline)
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
                Spacer()
                HStack(spacing: -10) {
                    ForEach(group.activeMembers.filter { !$0.isMe }.prefix(5)) { member in
                        MemberAvatar(name: member.name, size: 34, dimmed: member.isPlaceholder)
                            .overlay(Circle().stroke(Theme.surface, lineWidth: 2))
                    }
                }
            }
            .card(padding: 16)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("Members"))
    }
}

// MARK: Spending

/// This month's spending with the last seven days as bars; the group's total or just your share.
private struct SpendingCard: View {
    var group: LedgerGroup

    @Environment(AppModel.self) private var model
    @Environment(LedgerStore.self) private var ledger
    @AppStorage("overviewShowsMine") private var showsMine = false

    private var wholeGroup: Bool { !group.isPersonal && !showsMine }
    private var recentKey: String { "\(group.id)-\(wholeGroup)" }
    private var recent: LedgerStore.RecentSpending? { ledger.recentSpending[recentKey] }

    private var days: [Date] {
        let today = Calendar.current.startOfDay(for: .now)
        return (0..<7).reversed().compactMap { Calendar.current.date(byAdding: .day, value: -$0, to: today) }
    }

    var body: some View {
        let currency = group.defaultCurrency
        VStack(alignment: .leading, spacing: 14) {
            if group.isPersonal {
                CardHeader("Spent this month")
            } else {
                Menu {
                    Picker("Spending", selection: $showsMine) {
                        Text("Group spending").tag(false)
                        Text("My spending").tag(true)
                    }
                } label: {
                    HStack(spacing: 5) {
                        Text(showsMine ? "My spending" : "Group spending")
                        Image(systemName: "chevron.down").font(.caption.weight(.bold))
                    }
                    .font(.headline.weight(.medium))
                    .foregroundStyle(Theme.secondaryText)
                }
            }
            Button {
                model.selectedTab = .stats
            } label: {
                HStack(alignment: .bottom, spacing: 16) {
                    VStack(alignment: .leading, spacing: 6) {
                        // A dash until the numbers arrive, rather than a misleading zero.
                        Text(verbatim: recent.map { Currency.format($0.month.total, currency) } ?? "—")
                            .moneyFont(size: 32)
                            .foregroundStyle(Theme.text)
                            .lineLimit(1)
                            .minimumScaleFactor(0.5)
                            .contentTransition(.numericText())
                        Text(Date.now.formatted(.dateTime.month(.wide)))
                            .font(.subheadline)
                            .foregroundStyle(Theme.secondaryText)
                    }
                    .layoutPriority(1)
                    Spacer(minLength: 0)
                    WeekBars(days: days, amounts: recent?.week ?? [:])
                }
            }
            .buttonStyle(.plain)
        }
        .card()
        .task(id: "\(ledger.revision)-\(group.id)-\(wholeGroup)") {
            let calendar = Calendar.current
            let monthStart = calendar.dateInterval(of: .month, for: .now)?.start ?? .now
            async let monthly = try? ledger.spending(
                from: monthStart, to: .now, currency: currency, groupId: group.id, wholeGroup: wholeGroup)
            async let weekly = try? ledger.spending(
                from: days.first ?? .now, to: .now, currency: currency, groupId: group.id, wholeGroup: wholeGroup)
            let key = recentKey
            guard let month = await monthly else { return }
            var byDay: [Date: Decimal] = [:]
            for item in await weekly?.byDay ?? [] {
                byDay[calendar.startOfDay(for: item.day), default: 0] += item.amount
            }
            ledger.recentSpending[key] = .init(month: month, week: byDay)
        }
    }
}

struct WeekBars: View {
    var days: [Date]
    var amounts: [Date: Decimal]

    var body: some View {
        let peak = max(amounts.values.max() ?? 0, 1)
        HStack(alignment: .bottom, spacing: 4) {
            ForEach(days, id: \.self) { day in
                let amount = amounts[day] ?? 0
                let isToday = Calendar.current.isDateInToday(day)
                VStack(spacing: 6) {
                    Capsule()
                        .fill(amount > 0 ? Theme.accent : Theme.fill)
                        .frame(width: 7, height: amount > 0 ? max(10, 60 * CGFloat((amount / peak).doubleValue)) : 7)
                    Text(verbatim: "\(Calendar.current.component(.day, from: day))")
                        .font(.caption2.weight(isToday ? .semibold : .regular))
                        .foregroundStyle(isToday ? Theme.text : Theme.secondaryText)
                        .monospacedDigit()
                        .fixedSize()
                    Capsule()
                        .fill(isToday ? Theme.accent : .clear)
                        .frame(width: 14, height: 3)
                }
                .frame(width: 22, height: 94, alignment: .bottom)
            }
        }
        .accessibilityHidden(true)
    }
}

// MARK: Balances

/// Each person's net balance in the group.
private struct BalancesCard: View {
    var group: LedgerGroup

    var body: some View {
        let rows = group.balances.compactMap { balance -> (Member, Money)? in
            guard let member = group.member(balance.memberId),
                  let money = balance.balance.first(where: { $0.amount != 0 }) else { return nil }
            return (member, money)
        }
        VStack(alignment: .leading, spacing: 12) {
            CardHeader("Net balances")
            if rows.isEmpty {
                HStack(spacing: 10) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(Theme.positive)
                    Text("All settled up")
                        .font(.headline)
                        .foregroundStyle(Theme.text)
                }
            } else {
                ForEach(rows, id: \.0.id) { member, money in
                    HStack(spacing: 12) {
                        MemberAvatar(name: member.name, size: 36, dimmed: member.isPlaceholder)
                        Text(member.isMe ? String(localized: "You") : member.name)
                            .font(.body.weight(.medium))
                            .foregroundStyle(Theme.text)
                            .lineLimit(1)
                        Spacer()
                        Text(Currency.format(money.amount, money.currency, signed: true))
                            .moneyFont(.body)
                            .foregroundStyle(Theme.amountColor(money.amount))
                    }
                }
            }
        }
        .card()
    }
}

/// Who should pay whom to settle the group, with the way to do it.
private struct DebtsCard: View {
    var group: LedgerGroup
    var onSettle: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            CardHeader("Who pays whom") {
                Button("Settle up", action: onSettle)
                    .buttonStyle(.plain)
                    .foregroundStyle(Theme.accent)
            }
            ForEach(group.settlements) { settlement in
                DebtRow(
                    from: group.memberName(settlement.fromMemberId),
                    to: group.memberName(settlement.toMemberId),
                    fromIsMe: group.member(settlement.fromMemberId)?.isMe == true,
                    toIsMe: group.member(settlement.toMemberId)?.isMe == true,
                    money: Money(currency: settlement.currency, amount: settlement.amount))
            }
        }
        .card()
    }
}

/// Bob ──── needs to pay NT$1,200 ───▶ Alice
struct DebtRow: View {
    var from: String
    var to: String
    var fromIsMe: Bool
    var toIsMe: Bool
    var money: Money

    var body: some View {
        HStack(spacing: 10) {
            person(from, isMe: fromIsMe)
            VStack(spacing: 4) {
                Text("needs to pay")
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
                HStack(spacing: 0) {
                    Rectangle().fill(Theme.secondaryText.opacity(0.5)).frame(height: 1.5)
                    Image(systemName: "arrowtriangle.right.fill")
                        .font(.system(size: 8))
                        .foregroundStyle(Theme.secondaryText.opacity(0.8))
                }
                Text(Currency.format(money.amount, money.currency))
                    .moneyFont(.headline)
                    .foregroundStyle(fromIsMe ? Theme.negative : toIsMe ? Theme.positive : Theme.text)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .frame(maxWidth: .infinity)
            person(to, isMe: toIsMe)
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("\(fromIsMe ? String(localized: "You") : from) pays \(toIsMe ? String(localized: "you") : to) \(Currency.format(money.amount, money.currency))"))
    }

    private func person(_ name: String, isMe: Bool) -> some View {
        VStack(spacing: 5) {
            MemberAvatar(name: name, size: 46)
            Text(isMe ? String(localized: "You") : name)
                .font(.caption.weight(.medium))
                .foregroundStyle(Theme.text)
                .lineLimit(1)
        }
        .frame(width: 72)
    }
}

// MARK: Recent

/// The latest changes in this group, agents' included.
private struct ActivityCard: View {
    var groupId: String

    @Environment(LedgerStore.self) private var ledger

    var body: some View {
        let items = ledger.activity.filter { $0.groupId == groupId }.prefix(4)
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                CardHeader("Recent activity") {
                    NavigationLink {
                        ActivityList(groupId: groupId)
                    } label: {
                        HStack(spacing: 3) {
                            Text("See all")
                            Image(systemName: "chevron.right").font(.caption.weight(.semibold))
                        }
                    }
                    .buttonStyle(.plain)
                }
                ForEach(Array(items)) { item in
                    ActivityRow(item: item, showsGroup: false)
                }
            }
            .card()
        }
    }
}

/// The personal ledger's latest entries.
private struct RecentRecordsCard: View {
    var group: LedgerGroup

    @Environment(AppModel.self) private var model
    @Environment(LedgerStore.self) private var ledger

    var body: some View {
        let items = (ledger.expenses[group.id]?.items ?? []).prefix(5)
        VStack(alignment: .leading, spacing: 6) {
            CardHeader("Recent") {
                Button {
                    model.selectedTab = .records
                } label: {
                    HStack(spacing: 3) {
                        Text("See all")
                        Image(systemName: "chevron.right").font(.caption.weight(.semibold))
                    }
                }
                .buttonStyle(.plain)
            }
            .padding(.bottom, 6)
            if items.isEmpty {
                Text("Tap + to log what you spend.")
                    .font(.subheadline)
                    .foregroundStyle(Theme.secondaryText)
            }
            ForEach(Array(items)) { expense in
                RecordRow(expense: expense, group: group)
            }
        }
        .card()
    }
}
