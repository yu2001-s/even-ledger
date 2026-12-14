import Charts
import SwiftUI

/// The person's own spending (their share of group expenses plus their
/// ledger), by category and by month.
struct StatsView: View {
    enum Period: String, CaseIterable, Identifiable {
        case month, year
        var id: Self { self }
    }

    /// group: the current group's spending (all of it in a shared group, yours
    /// in the personal ledger). mine: your share of the current shared group.
    /// everything: your share across every group and the ledger.
    enum Scope: String, CaseIterable, Identifiable {
        case group, mine, everything
        var id: Self { self }
    }

    @Environment(AppModel.self) private var model
    @Environment(LedgerStore.self) private var ledger
    @State private var period: Period = .month
    @State private var scope: Scope = .group
    @State private var anchor = Date()
    @State private var currency = ""
    @State private var spending: Spending?
    @State private var trend: [MonthAmount] = []
    @State private var loading = true
    @State private var error: String?
    @State private var selectedAngle: Double?

    private var calendar: Calendar { .current }

    private var interval: DateInterval {
        calendar.dateInterval(of: period == .month ? .month : .year, for: anchor)
            ?? DateInterval(start: anchor, duration: 1)
    }

    private var periodTitle: String {
        period == .month
            ? anchor.formatted(.dateTime.year().month(.wide))
            : anchor.formatted(.dateTime.year())
    }

    private var isCurrentPeriod: Bool { interval.contains(.now) }

    private var groupId: String? { model.groupId(in: ledger) }
    private var isPersonal: Bool { ledger.groups.first { $0.id == groupId }?.isPersonal ?? true }
    private var groupCurrency: String { ledger.groups.first { $0.id == groupId }?.defaultCurrency ?? ledger.defaultCurrency }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    controls
                    tiles
                    categoryCard
                    trendCard
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
            }
            .foregroundStyle(Theme.text)
            .background(Theme.background)
            .navigationTitle("Stats")
            .groupContext()
            .onChange(of: groupId) {
                scope = .group
                currency = groupCurrency
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Picker("Currency", selection: $currency) {
                            ForEach(currencies, id: \.self) { code in
                                Text(verbatim: "\(code) · \(Currency.name(code))").tag(code)
                            }
                        }
                    } label: {
                        Text(verbatim: currency)
                            .font(.subheadline.weight(.semibold))
                    }
                    .accessibilityLabel("Currency")
                }
            }
            .refreshable { await load() }
            .task(id: "\(period)-\(scope)-\(groupId ?? "")-\(anchor.timeIntervalSince1970)-\(currency)-\(ledger.revision)") {
                if currency.isEmpty { currency = groupCurrency }
                await load()
            }
            .errorAlert($error)
        }
    }

    private var currencies: [String] {
        var codes = Currency.common
        if !currency.isEmpty, !codes.contains(currency) { codes.insert(currency, at: 0) }
        return codes
    }

    // MARK: Controls

    private var controls: some View {
        VStack(spacing: 12) {
            Picker("Scope", selection: $scope) {
                if isPersonal {
                    Text("My ledger").tag(Scope.group)
                    Text("All my spending").tag(Scope.everything)
                } else {
                    Text("Group").tag(Scope.group)
                    Text("Myself").tag(Scope.mine)
                }
            }
            .pickerStyle(.segmented)

            HStack(spacing: 10) {
                Menu {
                    Picker("Period", selection: $period) {
                        Text("Monthly").tag(Period.month)
                        Text("Yearly").tag(Period.year)
                    }
                } label: {
                    HStack(spacing: 5) {
                        Text(period == .month ? "Monthly" : "Yearly")
                        Image(systemName: "chevron.down").font(.caption2.weight(.bold))
                    }
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Theme.text)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .background(Theme.fill, in: .capsule)
                }
                .onChange(of: period) { anchor = .now }
                Spacer()
                Button {
                    shift(-1)
                } label: {
                    Image(systemName: "chevron.left").frame(width: 30, height: 30)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Previous")
                Text(periodTitle)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.text)
                    .contentTransition(.numericText())
                    .fixedSize()
                Button {
                    shift(1)
                } label: {
                    Image(systemName: "chevron.right").frame(width: 30, height: 30)
                }
                .buttonStyle(.plain)
                .disabled(isCurrentPeriod)
                .opacity(isCurrentPeriod ? 0.3 : 1)
                .accessibilityLabel("Next")
            }
            .foregroundStyle(Theme.secondaryText)
        }
    }

    private func shift(_ step: Int) {
        withAnimation(.snappy) {
            anchor = calendar.date(byAdding: period == .month ? .month : .year, value: step, to: anchor) ?? anchor
        }
    }

    // MARK: Cards

    /// Days so far in the period, for the daily average.
    private var elapsedDays: Int {
        let end = min(interval.end, calendar.startOfDay(for: .now).addingTimeInterval(86_400))
        return max(1, calendar.dateComponents([.day], from: interval.start, to: end).day ?? 1)
    }

    private var tiles: some View {
        let top = categories.first
        // Until the first load finishes, tiles show a dash rather than a misleading zero.
        let format: (Decimal) -> String = { spending == nil ? "—" : Currency.format($0, currency) }
        let total = spending?.total ?? 0
        return Grid(horizontalSpacing: 12, verticalSpacing: 12) {
            GridRow {
                StatTile(title: "Spent", symbol: "arrow.up.right") {
                    Text(verbatim: format(total))
                }
                StatTile(title: "Daily average", symbol: "calendar") {
                    Text(verbatim: format(total / Decimal(elapsedDays)))
                }
            }
            GridRow {
                StatTile(title: "Expenses", symbol: "number") {
                    if let count = spending?.count {
                        Text(count, format: .number)
                    } else {
                        Text(verbatim: "—")
                    }
                }
                StatTile(title: "Top category", symbol: "crown") {
                    if let top {
                        HStack(spacing: 6) {
                            Text(top.value.emoji)
                            Text(top.value.title).lineLimit(1).minimumScaleFactor(0.6)
                        }
                    } else {
                        Text(verbatim: "—")
                    }
                }
            }
        }
    }

    private var categories: [CategoryAmount] {
        (spending?.byCategory ?? []).filter { $0.amount > 0 }.sorted { $0.amount > $1.amount }
    }

    private var selectedCategory: CategoryAmount? {
        guard let selectedAngle else { return nil }
        var running = 0.0
        for item in categories {
            running += item.amount.doubleValue
            if selectedAngle <= running { return item }
        }
        return nil
    }

    private var categoryCard: some View {
        VStack(alignment: .leading, spacing: 16) {
            CardHeader("By category")
            if spending == nil {
                ProgressView()
                    .frame(maxWidth: .infinity, minHeight: 230)
            } else if categories.isEmpty {
                ContentUnavailableView {
                    Label("No spending", systemImage: "chart.pie")
                } description: {
                    Text("Nothing in \(currency) for this period.")
                }
                .frame(maxWidth: .infinity)
            } else {
                Chart(categories) { item in
                    SectorMark(
                        angle: .value("Amount", item.amount.doubleValue),
                        innerRadius: .ratio(0.64),
                        angularInset: 1.5)
                        .cornerRadius(5)
                        .foregroundStyle(item.value.color)
                        .opacity(selectedCategory == nil || selectedCategory?.id == item.id ? 1 : 0.35)
                }
                .chartAngleSelection(value: $selectedAngle)
                .frame(height: 230)
                .chartBackground { proxy in
                    GeometryReader { geometry in
                        if let frame = proxy.plotFrame {
                            let rect = geometry[frame]
                            VStack(spacing: 2) {
                                if let selected = selectedCategory {
                                    Text(selected.value.emoji)
                                    Text(selected.value.title)
                                        .font(.caption)
                                        .foregroundStyle(Theme.secondaryText)
                                    Text(Currency.format(selected.amount, currency))
                                        .font(.title3.weight(.bold))
                                        .monospacedDigit()
                                } else {
                                    Text("Total")
                                        .font(.caption)
                                        .foregroundStyle(Theme.secondaryText)
                                    Text(Currency.format(spending?.total ?? 0, currency))
                                        .font(.title3.weight(.bold))
                                        .monospacedDigit()
                                }
                            }
                            .position(x: rect.midX, y: rect.midY)
                        }
                    }
                }

                let total = categories.reduce(Decimal(0)) { $0 + $1.amount }
                VStack(spacing: 14) {
                    ForEach(categories) { item in
                        let share = total > 0 ? (item.amount / total).doubleValue : 0
                        HStack(spacing: 12) {
                            CategoryIcon(category: item.value, size: 34)
                            Text(item.value.title)
                                .font(.body.weight(.medium))
                            Spacer()
                            Text(Currency.format(item.amount, currency))
                                .moneyFont(.body)
                            Text(share, format: .percent.precision(.fractionLength(0)))
                                .font(.subheadline)
                                .monospacedDigit()
                                .foregroundStyle(Theme.secondaryText)
                                .frame(width: 44, alignment: .trailing)
                        }
                    }
                }
            }
        }
        .card()
    }

    private var trendCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            CardHeader(period == .month ? "Last 12 months" : "This year")
            Chart(trend) { month in
                BarMark(
                    x: .value("Month", month.start, unit: .month),
                    y: .value("Amount", month.amount.doubleValue))
                    .cornerRadius(5)
                    .foregroundStyle(Theme.accent.opacity(isCurrent(month) ? 1 : 0.4))
            }
            .chartXAxis {
                AxisMarks(values: .stride(by: .month)) { value in
                    AxisValueLabel(format: .dateTime.month(.narrow), centered: true)
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading) { value in
                    AxisGridLine().foregroundStyle(Theme.separator)
                    AxisValueLabel {
                        if let amount = value.as(Double.self) {
                            Text(amount, format: .number.notation(.compactName))
                        }
                    }
                }
            }
            .frame(height: 200)
        }
        .card()
    }

    /// The month being looked at, or this month in the year view.
    private func isCurrent(_ month: MonthAmount) -> Bool {
        calendar.isDate(month.start, equalTo: period == .month ? anchor : .now, toGranularity: .month)
    }

    // MARK: Loading

    private func load() async {
        guard !currency.isEmpty else { return }
        loading = true
        defer { loading = false }
        let groupId = scope == .everything ? nil : self.groupId
        let wholeGroup = scope == .group && !isPersonal
        let periodEnd = calendar.date(byAdding: .day, value: -1, to: interval.end) ?? interval.end
        let trendStart: Date
        let trendEnd: Date
        if period == .month {
            trendEnd = periodEnd
            let monthStart = interval.start
            trendStart = calendar.date(byAdding: .month, value: -11, to: monthStart) ?? monthStart
        } else {
            trendStart = interval.start
            trendEnd = periodEnd
        }
        do {
            async let current = ledger.spending(
                from: interval.start, to: periodEnd, currency: currency, groupId: groupId, wholeGroup: wholeGroup)
            async let history = ledger.spending(
                from: trendStart, to: trendEnd, currency: currency, groupId: groupId, wholeGroup: wholeGroup)
            let (now, past) = try await (current, history)
            withAnimation(.smooth) {
                spending = now
                trend = fillMonths(past.byMonth, from: trendStart, to: trendEnd)
            }
        } catch {
            if !Task.isCancelled { self.error = error.localizedDescription }
        }
    }

    /// Every month in range, zero where there was no spending, so bars line up.
    private func fillMonths(_ months: [MonthAmount], from start: Date, to end: Date) -> [MonthAmount] {
        let known = Dictionary(months.map { ($0.month, $0.amount) }, uniquingKeysWith: +)
        var result: [MonthAmount] = []
        var cursor = calendar.dateInterval(of: .month, for: start)?.start ?? start
        while cursor <= end {
            let key = String(APIDate.string(from: cursor).prefix(7))
            result.append(MonthAmount(month: key, amount: known[key] ?? 0))
            guard let next = calendar.date(byAdding: .month, value: 1, to: cursor) else { break }
            cursor = next
        }
        return result
    }
}

/// One number in the stats grid: "Daily average  NT$460".
private struct StatTile<Value: View>: View {
    var title: LocalizedStringKey
    var symbol: String
    @ViewBuilder var value: Value

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(title)
                    .font(.subheadline)
                    .foregroundStyle(Theme.secondaryText)
                Spacer()
                Image(systemName: symbol)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(Theme.secondaryText)
                    .frame(width: 26, height: 26)
                    .background(Theme.fill, in: .circle)
            }
            value
                .font(.system(size: 24, weight: .bold))
                .monospacedDigit()
                .foregroundStyle(Theme.text)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.surface, in: .rect(cornerRadius: 22, style: .continuous))
    }
}
