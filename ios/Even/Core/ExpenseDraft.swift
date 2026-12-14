import Foundation

/// What the Quick Add sheet holds while someone types. Amounts stay text
/// until saving so partial input ("12.") never fights the keyboard.
struct ExpenseDraft: Equatable {
    var amountText = ""
    private(set) var currency = "TWD"
    /// The group's currency, which balances count in.
    var groupCurrency = "TWD"
    /// A typed exchange rate (a card's, say); nil uses the market rate.
    var rateText: String?
    /// The market rate for the currency and date, once fetched.
    var marketRate: Decimal?
    var description = ""
    var category: ExpenseCategory = .general
    /// Set once the person picks a category, so typing stops re-suggesting.
    var categoryChosen = false
    var date = Date()
    var note = ""
    var payerId: String?
    var multiplePayers = false
    var payerAmounts: [String: String] = [:]
    var method: SplitMethod = .equal
    var included: Set<String> = []
    var values: [String: String] = [:]

    var total: Decimal? { Currency.parseInput(amountText) }

    /// A new currency drops a typed rate, which was for the old one.
    mutating func setCurrency(_ code: String) {
        guard code != currency else { return }
        currency = code
        rateText = nil
        marketRate = nil
    }

    /// The description, or the category's name when none was typed.
    var effectiveDescription: String {
        let trimmed = description.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? String(localized: category.title) : trimmed
    }

    mutating func describe(_ text: String) {
        description = text
        if !categoryChosen { category = ExpenseCategory.suggest(for: text) ?? .general }
    }

    // MARK: Amount

    var amountProblem: String? {
        guard !amountText.isEmpty else { return nil }
        guard let total else { return String(localized: "That doesn't look like an amount.") }
        if !Currency.fitsMinorUnit(total, currency) {
            return Currency.exponent(currency) == 0
                ? String(localized: "\(currency) amounts have no decimals.")
                : String(localized: "Use at most two decimals.")
        }
        return nil
    }

    var hasValidAmount: Bool {
        guard let total, total > 0 else { return false }
        return amountProblem == nil
    }

    // MARK: Exchange rate

    /// Whether the expense is in another currency than its group's.
    var needsRate: Bool { currency != groupCurrency }

    var customRate: Decimal? {
        guard let rateText, let value = Currency.parseInput(rateText), value > 0 else { return nil }
        return value
    }

    /// The rate the expense will be saved with, when known.
    var rate: Decimal? { needsRate ? customRate ?? (rateText == nil ? marketRate : nil) : nil }

    var rateProblem: String? {
        guard needsRate, let rateText, customRate == nil, !rateText.isEmpty else { return nil }
        return String(localized: "Enter a rate above zero.")
    }

    /// The total in the group's currency, as the server will round it.
    var convertedTotal: Decimal? {
        guard let total, let rate else { return nil }
        return Currency.rounded(total * rate, groupCurrency)
    }

    // MARK: Payers

    func payerProblem(members: [Member]) -> String? {
        guard multiplePayers else { return payerId == nil ? String(localized: "Choose who paid.") : nil }
        let amounts = members.compactMap { Currency.parseInput(payerAmounts[$0.id] ?? "") }
        guard amounts.contains(where: { $0 > 0 }) else { return String(localized: "Enter how much each person paid.") }
        if amounts.contains(where: { $0 < 0 || !Currency.fitsMinorUnit($0, currency) }) {
            return String(localized: "Check the amounts.")
        }
        guard let total else { return nil }
        let difference = total - amounts.reduce(0, +)
        if difference == 0 { return nil }
        let formatted = Currency.format(abs(difference), currency)
        return difference > 0
            ? String(localized: "\(formatted) not yet paid by anyone")
            : String(localized: "\(formatted) more than the total")
    }

    // MARK: Split

    /// The members on split lines, in member order.
    func splitMembers(_ members: [Member]) -> [Member] {
        switch method {
        case .equal:
            members.filter { included.contains($0.id) }
        case .exact, .percent, .shares:
            members.filter { (Currency.parseInput(values[$0.id] ?? "") ?? 0) > 0 }
        }
    }

    func splitPreview(_ members: [Member]) -> SplitPreview {
        let lines = splitMembers(members)
        let lineValues: [Decimal?] = lines.map {
            method == .equal ? nil : Currency.parseInput(values[$0.id] ?? "")
        }
        return SplitMath.preview(total: total, currency: currency, method: method, values: lineValues)
    }

    func previewAmount(_ memberId: String, members: [Member]) -> Decimal? {
        let lines = splitMembers(members)
        let preview = splitPreview(members)
        guard let index = lines.firstIndex(where: { $0.id == memberId }), index < preview.amounts.count
        else { return nil }
        return preview.amounts[index]
    }

    func splitStatus(_ members: [Member]) -> String {
        let preview = splitPreview(members)
        switch preview.problem {
        case .invalidTotal?:
            return String(localized: "Enter the total first.")
        case .noMembers?:
            return String(localized: "Choose who shares this expense.")
        case .invalidValue?:
            return String(localized: "Check the amounts: no negatives, and no more decimals than the currency allows.")
        case .remaining(let remaining)?:
            let formatted = Currency.format(abs(remaining), currency)
            return remaining > 0
                ? String(localized: "\(formatted) left to assign")
                : String(localized: "\(formatted) more than the total")
        case .percentTotal(let sum)?:
            let formatted = sum.formatted(.number.precision(.fractionLength(0...2)))
            return String(localized: "Adds up to \(formatted)%, not 100%")
        case .zeroShares?:
            return String(localized: "Give at least one person a share.")
        case nil:
            let count = splitMembers(members).count
            if method == .equal, let first = preview.amounts.first {
                let each = Currency.format(first, currency)
                return preview.amounts.allSatisfy({ $0 == first })
                    ? String(localized: "\(each) each, split between \(count) people")
                    : String(localized: "About \(each) each, split between \(count) people")
            }
            return String(localized: "Split between \(count) people")
        }
    }

    /// Starting values when switching split method.
    mutating func prepareValues(for method: SplitMethod, members: [Member]) {
        let people = included.isEmpty ? Set(members.filter(\.active).map(\.id)) : included
        let ordered = members.filter { people.contains($0.id) }
        switch method {
        case .equal:
            if included.isEmpty { included = people }
        case .shares:
            values = Dictionary(uniqueKeysWithValues: ordered.map { ($0.id, "1") })
        case .percent:
            values = [:]
            guard !ordered.isEmpty else { return }
            // Whole percentages; the first people get the leftover points.
            let base = 100 / ordered.count
            let leftover = 100 - base * ordered.count
            for (index, member) in ordered.enumerated() {
                values[member.id] = String(base + (index < leftover ? 1 : 0))
            }
        case .exact:
            values = [:]
            let preview = SplitMath.preview(
                total: total, currency: currency, method: .equal, values: ordered.map { _ in nil })
            guard preview.isValid else { return }
            for (member, amount) in zip(ordered, preview.amounts) {
                values[member.id] = Currency.inputString(amount, currency)
            }
        }
    }

    // MARK: Validity and the request

    func canSave(personal: Bool, members: [Member]) -> Bool {
        guard hasValidAmount, rateProblem == nil else { return false }
        if personal { return true }
        return payerProblem(members: members) == nil && splitPreview(members).isValid
    }

    func body(personal: Bool, members: [Member]) -> ExpenseBody {
        let total = total ?? 0
        var body = ExpenseBody(
            description: effectiveDescription,
            amount: Currency.apiString(total, currency),
            currency: currency,
            category: category.rawValue,
            date: APIDate.string(from: date),
            note: note.trimmingCharacters(in: .whitespacesAndNewlines))
        if needsRate { body.rate = Nullable(customRate?.description) }
        guard !personal else { return body }
        if multiplePayers {
            body.paidBy = members.compactMap { member in
                guard let amount = Currency.parseInput(payerAmounts[member.id] ?? ""), amount > 0 else { return nil }
                return .init(memberId: member.id, amount: Currency.apiString(amount, currency))
            }
        } else if let payerId {
            body.paidBy = [.init(memberId: payerId, amount: nil)]
        }
        let lines = splitMembers(members).map { member -> ExpenseBody.Split.Line in
            let value = Currency.parseInput(values[member.id] ?? "") ?? 0
            return switch method {
            case .equal: .init(memberId: member.id, value: nil)
            case .exact: .init(memberId: member.id, value: Currency.apiString(value, currency))
            case .percent, .shares: .init(memberId: member.id, value: value.description)
            }
        }
        body.split = .init(method: method, lines: lines)
        return body
    }

    // MARK: Setup

    /// A new expense in `group`: the caller pays, everyone active shares equally.
    mutating func reset(for group: LedgerGroup, keepCurrency: Bool) {
        if !keepCurrency { setCurrency(group.defaultCurrency) }
        if groupCurrency != group.defaultCurrency {
            groupCurrency = group.defaultCurrency
            rateText = nil
            marketRate = nil
        }
        payerId = group.me?.id ?? group.activeMembers.first?.id
        multiplePayers = false
        payerAmounts = [:]
        method = .equal
        included = Set(group.activeMembers.map(\.id))
        values = [:]
    }

    /// The draft for editing `expense`.
    init(editing expense: Expense, in group: LedgerGroup) {
        currency = expense.currency
        groupCurrency = group.defaultCurrency
        if let rate = expense.rate, expense.groupCurrency == group.defaultCurrency {
            if expense.customRate == true {
                rateText = rate.formatted(.number.precision(.fractionLength(0...12)).grouping(.never))
            } else {
                marketRate = rate
            }
        }
        amountText = Currency.inputString(expense.amount, expense.currency)
        description = expense.description
        category = expense.categoryValue
        categoryChosen = true
        date = expense.day
        note = expense.note ?? ""
        if expense.paidBy.count == 1 {
            payerId = expense.paidBy[0].memberId
        } else {
            multiplePayers = true
            payerId = group.me?.id
            for payer in expense.paidBy {
                payerAmounts[payer.memberId] = Currency.inputString(payer.amount, expense.currency)
            }
        }
        method = expense.split.method
        included = Set(expense.split.lines.map(\.memberId))
        for line in expense.split.lines {
            switch expense.split.method {
            case .equal: break
            case .exact: values[line.memberId] = Currency.inputString(line.amount, expense.currency)
            case .percent, .shares: values[line.memberId] = Self.plainText(line.value ?? 0)
            }
        }
    }

    init() {}

    static func plainText(_ value: Decimal) -> String {
        value.formatted(.number.precision(.fractionLength(0...4)).grouping(.never))
    }
}
