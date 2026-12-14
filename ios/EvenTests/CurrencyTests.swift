import Foundation
import Testing
@testable import Even

@Suite("Currency")
struct CurrencyTests {
    let posix = Locale(identifier: "en_US")
    let german = Locale(identifier: "de_DE")

    @Test func exponents() {
        #expect(Currency.exponent("TWD") == 0)
        #expect(Currency.exponent("jpy") == 0)
        #expect(Currency.exponent("USD") == 2)
        #expect(Currency.exponent("XYZ") == 2)
    }

    @Test func parsesAPIStrings() {
        #expect(Currency.parseAPI("1280") == 1280)
        #expect(Currency.parseAPI("-12.50") == Decimal(string: "-12.5"))
        #expect(Currency.parseAPI("") == nil)
        #expect(Currency.parseAPI(nil) == nil)
    }

    @Test func parsesTypedInput() {
        #expect(Currency.parseInput("1,280", locale: posix) == 1280)
        #expect(Currency.parseInput(" 12.5 ", locale: posix) == Decimal(string: "12.5"))
        #expect(Currency.parseInput("12,50", locale: german) == Decimal(string: "12.5"))
        #expect(Currency.parseInput("1.280,75", locale: german) == Decimal(string: "1280.75"))
        #expect(Currency.parseInput("12.3.4", locale: posix) == nil)
        #expect(Currency.parseInput("-5", locale: posix) == nil)
        #expect(Currency.parseInput("abc", locale: posix) == nil)
        #expect(Currency.parseInput(".", locale: posix) == nil)
    }

    @Test func sanitizesAmountInput() {
        #expect(Currency.sanitizeInput("１２００", locale: posix) == "1200")
        #expect(Currency.sanitizeInput("ㄅㄉ12.5元", locale: posix) == "12.5")
        #expect(Currency.sanitizeInput("12。5", locale: posix) == "12.5")
        #expect(Currency.sanitizeInput("1,280", locale: posix) == "1,280")
    }

    @Test func apiStringsUseTheCurrencyDigits() {
        #expect(Currency.apiString(Decimal(string: "12.5")!, "USD") == "12.50")
        #expect(Currency.apiString(1280, "TWD") == "1280")
        #expect(Currency.apiString(Decimal(string: "1234567.8")!, "EUR") == "1234567.80")
        #expect(Currency.apiString(Decimal(string: "99.995")!, "USD") == "100.00")
    }

    @Test func minorUnits() {
        #expect(Currency.minorUnits(Decimal(string: "12.34")!, "USD") == 1234)
        #expect(Currency.minorUnits(1280, "TWD") == 1280)
        #expect(Currency.minorUnits(Decimal(string: "100.5")!, "TWD") == nil)
        #expect(Currency.minorUnits(Decimal(string: "1.234")!, "USD") == nil)
        #expect(Currency.fromMinorUnits(1234, "USD") == Decimal(string: "12.34"))
    }

    @Test func formatsForDisplay() {
        let twd = Currency.format(1280, "TWD", locale: posix)
        #expect(twd.contains("1,280"))
        #expect(!twd.contains("."))
        let usd = Currency.format(Decimal(string: "12.5")!, "USD", locale: posix)
        #expect(usd == "$12.50")
        let signed = Currency.format(-350, "TWD", signed: true, locale: posix)
        #expect(signed.contains("-") || signed.contains("−"))
    }

    @Test func inputStringRoundTrips() {
        let text = Currency.inputString(Decimal(string: "12.5")!, "USD", locale: posix)
        #expect(Currency.parseInput(text, locale: posix) == Decimal(string: "12.5"))
        #expect(Currency.inputString(1280, "TWD", locale: posix) == "1280")
    }
}

@Suite("Wire format")
struct WireFormatTests {
    @Test func decodesAnExpense() throws {
        let json = """
        {"id":"exp_1","group_id":"grp_1","kind":"expense","description":"Ramen","category":"food",
         "currency":"JPY","amount":"4200","date":"2026-10-20","note":"",
         "paid_by":[{"member_id":"mem_a","amount":"4200"}],
         "split":{"method":"equal","lines":[{"member_id":"mem_a","value":null,"amount":"1400"},
                                            {"member_id":"mem_b","value":null,"amount":"1400"},
                                            {"member_id":"mem_c","value":null,"amount":"1400"}]},
         "my_share":"1400","my_net":"2800",
         "created_by":{"user_id":"usr_1","user_name":"Alice","via":"agent","agent_name":"Claude"},
         "updated_by":null,
         "created_at":"2026-10-22T08:15:00.000Z","updated_at":"2026-10-22T08:15:00Z"}
        """
        let expense = try APIClient.makeDecoder().decode(Expense.self, from: Data(json.utf8))
        #expect(expense.amount == 4200)
        #expect(expense.split.method == .equal)
        #expect(expense.split.lines.count == 3)
        #expect(expense.split.lines[0].value == nil)
        #expect(expense.myNet == 2800)
        #expect(expense.createdBy.isAgent)
        #expect(expense.categoryValue == .food)
        #expect(expense.converted == nil)
    }

    @Test func decodesAnExpenseInAnotherCurrencyThanItsGroup() throws {
        let json = """
        {"id":"exp_1","group_id":"grp_1","kind":"expense","description":"Tea","category":"food",
         "currency":"CNY","amount":"88.00","rate":"4.8876406","custom_rate":false,
         "group_currency":"TWD","group_amount":"430","date":"2026-10-20","note":"",
         "paid_by":[{"member_id":"mem_a","amount":"88.00"}],
         "split":{"method":"equal","lines":[{"member_id":"mem_a","value":null,"amount":"88.00"}]},
         "my_share":"88.00","my_net":"0.00",
         "created_by":{"user_id":"usr_1","user_name":"Alice","via":"app","agent_name":null},
         "updated_by":null,"created_at":"2026-10-22T08:15:00.000Z","updated_at":"2026-10-22T08:15:00Z"}
        """
        let expense = try APIClient.makeDecoder().decode(Expense.self, from: Data(json.utf8))
        #expect(expense.rate == Decimal(string: "4.8876406"))
        #expect(expense.customRate == false)
        #expect(expense.converted == Money(currency: "TWD", amount: 430))
    }

    @Test func decodesMembersWithoutActiveFlag() throws {
        let json = #"{"id":"mem_1","group_id":"grp_1","name":"Mom","user_id":null,"is_me":false}"#
        let member = try APIClient.makeDecoder().decode(Member.self, from: Data(json.utf8))
        #expect(member.active)
        #expect(member.isPlaceholder)
    }

    @Test func encodesSnakeCaseBodies() throws {
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        let body = PaymentBody(fromMemberId: "a", toMemberId: "b", amount: "500", currency: "TWD", date: nil, note: nil)
        let object = try JSONSerialization.jsonObject(with: encoder.encode(body)) as? [String: Any]
        #expect(object?["from_member_id"] as? String == "a")
        #expect(object?["amount"] as? String == "500")
        #expect(object?["date"] == nil)
    }

    @Test func parsesDeepLinks() {
        #expect(DeepLink(url: URL(string: "https://even.example.dev/join/ABC123")!) == .join("ABC123"))
        #expect(DeepLink(url: URL(string: "even://connect/xyz")!) == .connect("xyz"))
        #expect(DeepLink(url: URL(string: "https://even.example.dev/other")!) == nil)
        #expect(DeepLink.joinCode(from: "https://even.example.dev/join/QQ11") == "QQ11")
        #expect(DeepLink.joinCode(from: "QQ11") == "QQ11")
        #expect(DeepLink.joinCode(from: "not a code") == nil)
    }
}
