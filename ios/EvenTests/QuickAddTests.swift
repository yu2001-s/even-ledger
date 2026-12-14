import Foundation
import Testing
@testable import Even

@Suite("Category suggestions")
struct CategorySuggestionTests {
    @Test(arguments: [
        ("午餐", ExpenseCategory.food), ("晚餐 拉麵", .food), ("Coffee with Bob", .food), ("咖啡", .food),
        ("全聯", .groceries), ("家乐福", .groceries), ("Costco run", .groceries), ("7-11", .groceries),
        ("Uber home", .transport), ("高鐵", .transport), ("计程车", .transport), ("加油", .transport),
        ("房租", .housing), ("October rent", .housing),
        ("電費", .utilities), ("internet bill", .utilities),
        ("Netflix", .entertainment), ("電影", .entertainment),
        ("機票", .travel), ("Airbnb Kyoto", .travel), ("hotel breakfast", .travel),
        ("看醫生", .health), ("禮物", .gifts), ("貓飼料", .pets),
    ])
    func suggests(_ text: String, _ expected: ExpenseCategory) {
        #expect(ExpenseCategory.suggest(for: text) == expected)
    }

    @Test func wordsNotSubstrings() {
        #expect(ExpenseCategory.suggest(for: "business cards") == nil)
        #expect(ExpenseCategory.suggest(for: "category") == nil)
        #expect(ExpenseCategory.suggest(for: "") == nil)
    }
}

@Suite("Expense draft")
struct ExpenseDraftTests {
    private func member(_ id: String, me: Bool = false, active: Bool = true) -> Member {
        Member(id: id, groupId: "g", name: id.uppercased(), userId: me ? "u" : nil, isMe: me, active: active)
    }

    @Test func typingSuggestsUntilChosen() {
        var draft = ExpenseDraft()
        draft.describe("午餐")
        #expect(draft.category == .food)
        draft.describe("午餐便當")
        #expect(draft.category == .food)
        draft.category = .gifts
        draft.categoryChosen = true
        draft.describe("taxi")
        #expect(draft.category == .gifts)
    }

    @Test func emptyDescriptionUsesTheCategoryName() {
        var draft = ExpenseDraft()
        draft.category = .transport
        #expect(!draft.effectiveDescription.isEmpty)
    }

    @Test func bodyForAnEqualSplit() {
        let members = [member("a", me: true), member("b"), member("c")]
        var draft = ExpenseDraft()
        draft.amountText = "900"
        draft.setCurrency("TWD")
        draft.description = "Dinner"
        draft.payerId = "a"
        draft.included = ["a", "b", "c"]
        #expect(draft.canSave(personal: false, members: members))
        let body = draft.body(personal: false, members: members)
        #expect(body.amount == "900")
        #expect(body.paidBy?.count == 1)
        #expect(body.split?.method == .equal)
        #expect(body.split?.lines.map(\.memberId) == ["a", "b", "c"])
    }

    @Test func foreignCurrencyUsesTheMarketRateUnlessOneIsTyped() {
        var draft = ExpenseDraft()
        draft.amountText = "100"
        draft.setCurrency("CNY")
        draft.marketRate = Decimal(string: "4.4712")
        #expect(draft.needsRate)
        #expect(draft.convertedTotal == 447)
        let market = draft.body(personal: true, members: [])
        #expect(market.rate != nil && market.rate?.value == nil)

        draft.rateText = "4.5"
        #expect(draft.convertedTotal == 450)
        #expect(draft.body(personal: true, members: []).rate?.value == "4.5")

        draft.rateText = "0"
        #expect(draft.rateProblem != nil)
        #expect(!draft.canSave(personal: true, members: []))

        draft.setCurrency("TWD")
        #expect(draft.rateText == nil)
        #expect(draft.body(personal: true, members: []).rate == nil)
    }

    @Test func personalBodyLeavesSplitToTheServer() {
        var draft = ExpenseDraft()
        draft.amountText = "120"
        let body = draft.body(personal: true, members: [])
        #expect(body.paidBy == nil)
        #expect(body.split == nil)
        #expect(draft.canSave(personal: true, members: []))
    }

    @Test func percentDefaultsAddUpToAHundred() {
        let members = [member("a", me: true), member("b"), member("c")]
        var draft = ExpenseDraft()
        draft.amountText = "1000"
        draft.included = ["a", "b", "c"]
        draft.method = .percent
        draft.prepareValues(for: .percent, members: members)
        #expect(draft.values == ["a": "34", "b": "33", "c": "33"])
        #expect(draft.splitPreview(members).isValid)
    }

    @Test func invalidSplitBlocksSaving() {
        let members = [member("a", me: true), member("b")]
        var draft = ExpenseDraft()
        draft.amountText = "1000"
        draft.payerId = "a"
        draft.method = .exact
        draft.values = ["a": "300"]
        #expect(!draft.canSave(personal: false, members: members))
    }
}
