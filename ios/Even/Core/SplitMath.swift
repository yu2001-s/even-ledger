import Foundation

enum SplitMethod: String, Codable, CaseIterable, Identifiable, Sendable {
    case equal, exact, percent, shares

    var id: String { rawValue }

    var title: LocalizedStringResource {
        switch self {
        case .equal: "Equally"
        case .exact: "Amounts"
        case .percent: "Percent"
        case .shares: "Shares"
        }
    }

    var symbol: String {
        switch self {
        case .equal: "equal"
        case .exact: "number"
        case .percent: "percent"
        case .shares: "chart.pie"
        }
    }
}

/// What is wrong with a split, if anything.
enum SplitProblem: Equatable, Sendable {
    /// Enter an amount above zero that fits the currency.
    case invalidTotal
    /// Nobody is in the split.
    case noMembers
    /// A value is negative or has too many decimals.
    case invalidValue
    /// Exact amounts: this much is still unassigned (negative when over).
    case remaining(Decimal)
    /// Percentages add up to this instead of 100.
    case percentTotal(Decimal)
    /// Every share is zero.
    case zeroShares
}

struct SplitPreview: Equatable, Sendable {
    /// Each line's amount, in the order given.
    var amounts: [Decimal]
    var problem: SplitProblem?

    var isValid: Bool { problem == nil }
}

/// The client-side mirror of the server's split rules (docs/DESIGN.md,
/// "Split methods"), used to preview each person's share while editing. The
/// server stays authoritative: it recomputes every split it stores.
enum SplitMath {
    /// - Parameter values: one entry per split line; ignored for `.equal`.
    static func preview(
        total: Decimal?, currency: String, method: SplitMethod, values: [Decimal?]
    ) -> SplitPreview {
        let zeros = Array(repeating: Decimal.zero, count: values.count)
        guard !values.isEmpty else { return SplitPreview(amounts: [], problem: .noMembers) }
        guard let total, total > 0, let totalMinor = Currency.minorUnits(total, currency) else {
            return SplitPreview(amounts: zeros, problem: .invalidTotal)
        }

        switch method {
        case .equal:
            let units = allocate(totalMinor, weights: values.map { _ in 1 })
            return SplitPreview(amounts: units.map { Currency.fromMinorUnits($0, currency) })

        case .exact:
            let amounts = values.map { $0 ?? 0 }
            if amounts.contains(where: { $0 < 0 || !Currency.fitsMinorUnit($0, currency) }) {
                return SplitPreview(amounts: amounts, problem: .invalidValue)
            }
            let remaining = total - amounts.reduce(0, +)
            return SplitPreview(amounts: amounts, problem: remaining == 0 ? nil : .remaining(remaining))

        case .percent:
            let percents = values.map { $0 ?? 0 }
            if percents.contains(where: { $0 < 0 }) {
                return SplitPreview(amounts: zeros, problem: .invalidValue)
            }
            let sum = percents.reduce(0, +)
            guard sum == 100 else {
                // Show each line's raw share so the numbers still mean something.
                let raw = percents.map { Currency.rounded(total * $0 / 100, currency, mode: .down) }
                return SplitPreview(amounts: raw, problem: .percentTotal(sum))
            }
            let units = allocate(totalMinor, weights: percents)
            return SplitPreview(amounts: units.map { Currency.fromMinorUnits($0, currency) })

        case .shares:
            let weights = values.map { $0 ?? 0 }
            if weights.contains(where: { $0 < 0 }) {
                return SplitPreview(amounts: zeros, problem: .invalidValue)
            }
            guard weights.reduce(0, +) > 0 else {
                return SplitPreview(amounts: zeros, problem: .zeroShares)
            }
            let units = allocate(totalMinor, weights: weights)
            return SplitPreview(amounts: units.map { Currency.fromMinorUnits($0, currency) })
        }
    }

    /// Splits `total` minor units in proportion to `weights`: every line gets
    /// the floor of its share, then leftover units go one each to the lines
    /// with a nonzero weight, in order.
    static func allocate(_ total: Decimal, weights: [Decimal]) -> [Decimal] {
        let sum = weights.reduce(0, +)
        guard sum > 0 else { return weights.map { _ in 0 } }
        var units = weights.map { weight -> Decimal in
            var raw = total * weight / sum
            var floored = Decimal()
            NSDecimalRound(&floored, &raw, 0, .down)
            return floored
        }
        var leftover = total - units.reduce(0, +)
        var index = 0
        while leftover > 0, index < units.count * 2 {
            let line = index % units.count
            if weights[line] > 0 {
                units[line] += 1
                leftover -= 1
            }
            index += 1
        }
        return units
    }
}
