import Foundation
import Testing
@testable import Even

@Suite("Split math")
struct SplitMathTests {
    private func d(_ text: String) -> Decimal { Decimal(string: text)! }

    @Test func equalSplitGivesLeftoverToTheFirstLines() {
        let preview = SplitMath.preview(total: 1000, currency: "TWD", method: .equal, values: [nil, nil, nil])
        #expect(preview.isValid)
        #expect(preview.amounts == [334, 333, 333])
    }

    @Test func equalSplitInCents() {
        let preview = SplitMath.preview(total: d("10.00"), currency: "USD", method: .equal, values: [nil, nil, nil])
        #expect(preview.amounts == [d("3.34"), d("3.33"), d("3.33")])
        #expect(preview.amounts.reduce(0, +) == 10)
    }

    @Test func exactMustAddUp() {
        let ok = SplitMath.preview(total: 1000, currency: "TWD", method: .exact, values: [500, 300, 200])
        #expect(ok.isValid)
        #expect(ok.amounts == [500, 300, 200])

        let short = SplitMath.preview(total: 1000, currency: "TWD", method: .exact, values: [500, 300, nil])
        #expect(short.problem == .remaining(200))

        let over = SplitMath.preview(total: 1000, currency: "TWD", method: .exact, values: [800, 300])
        #expect(over.problem == .remaining(-100))

        let tooPrecise = SplitMath.preview(total: 1000, currency: "TWD", method: .exact, values: [d("500.5"), d("499.5")])
        #expect(tooPrecise.problem == .invalidValue)
    }

    @Test func percentages() {
        let ok = SplitMath.preview(total: 1000, currency: "TWD", method: .percent, values: [50, 25, 25])
        #expect(ok.isValid)
        #expect(ok.amounts == [500, 250, 250])

        let thirds = SplitMath.preview(total: 100, currency: "TWD", method: .percent, values: [d("33.34"), d("33.33"), d("33.33")])
        #expect(thirds.isValid)
        #expect(thirds.amounts.reduce(0, +) == 100)

        let wrong = SplitMath.preview(total: 1000, currency: "TWD", method: .percent, values: [50, 40])
        #expect(wrong.problem == .percentTotal(90))
    }

    @Test func shares() {
        let preview = SplitMath.preview(total: 1000, currency: "TWD", method: .shares, values: [2, 1, 1])
        #expect(preview.amounts == [500, 250, 250])

        let uneven = SplitMath.preview(total: 100, currency: "TWD", method: .shares, values: [1, 1, 1])
        #expect(uneven.amounts == [34, 33, 33])

        let zero = SplitMath.preview(total: 100, currency: "TWD", method: .shares, values: [0, 0])
        #expect(zero.problem == .zeroShares)
    }

    @Test func invalidTotals() {
        #expect(SplitMath.preview(total: nil, currency: "TWD", method: .equal, values: [nil]).problem == .invalidTotal)
        #expect(SplitMath.preview(total: 0, currency: "TWD", method: .equal, values: [nil]).problem == .invalidTotal)
        #expect(SplitMath.preview(total: d("10.5"), currency: "TWD", method: .equal, values: [nil]).problem == .invalidTotal)
        #expect(SplitMath.preview(total: 100, currency: "TWD", method: .equal, values: []).problem == .noMembers)
    }

    @Test func allocationNeverLosesUnits() {
        for total in [1, 7, 100, 999, 1001] {
            for count in 1...7 {
                let units = SplitMath.allocate(Decimal(total), weights: Array(repeating: 1, count: count))
                #expect(units.reduce(0, +) == Decimal(total))
                let spread = (units.max() ?? 0) - (units.min() ?? 0)
                #expect(spread <= 1)
            }
        }
    }
}
