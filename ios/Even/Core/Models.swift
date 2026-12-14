import Foundation

// The REST API's objects (docs/DESIGN.md, "Objects"). Keys are snake_case on
// the wire; APIClient converts them. Amounts are decimal strings on the wire
// and `Decimal` here.

struct User: Codable, Sendable, Hashable, Identifiable {
    var id: String
    var name: String
    var email: String?
    var defaultCurrency: String
    var personalGroupId: String
    var createdAt: Date
}

struct Member: Codable, Sendable, Hashable, Identifiable {
    var id: String
    var groupId: String
    var name: String
    var userId: String?
    var isMe: Bool
    /// False once the member has left or been removed; old expenses still name them.
    var active: Bool = true

    /// A placeholder is a name without an account, such as a grandparent.
    var isPlaceholder: Bool { userId == nil }
}

extension Member {
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        groupId = try container.decode(String.self, forKey: .groupId)
        name = try container.decode(String.self, forKey: .name)
        userId = try container.decodeIfPresent(String.self, forKey: .userId)
        isMe = try container.decodeIfPresent(Bool.self, forKey: .isMe) ?? false
        active = try container.decodeIfPresent(Bool.self, forKey: .active) ?? true
    }
}

struct Money: Codable, Sendable, Hashable {
    var currency: String
    @DecimalString var amount: Decimal

    var formatted: String { Currency.format(amount, currency) }
}

enum GroupKind: String, Codable, Sendable {
    case shared, personal

    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = GroupKind(rawValue: raw) ?? .shared
    }
}

struct GroupSummary: Codable, Sendable, Hashable, Identifiable {
    var id: String
    var name: String
    var emoji: String?
    var kind: GroupKind
    var defaultCurrency: String
    var simplifyDebts: Bool
    var myMemberId: String?
    var myBalance: [Money]
    var memberCount: Int
    var updatedAt: Date

    var isPersonal: Bool { kind == .personal }
}

struct MemberBalance: Codable, Sendable, Hashable {
    var memberId: String
    var balance: [Money]
}

struct Settlement: Codable, Sendable, Hashable, Identifiable {
    var fromMemberId: String
    var toMemberId: String
    var currency: String
    @DecimalString var amount: Decimal

    var id: String { "\(fromMemberId)>\(toMemberId):\(currency)" }
}

/// A group with its members, balances and suggested settlements.
struct LedgerGroup: Codable, Sendable, Hashable, Identifiable {
    var id: String
    var name: String
    var emoji: String?
    var kind: GroupKind
    var defaultCurrency: String
    var simplifyDebts: Bool
    var myMemberId: String?
    var myBalance: [Money]
    var memberCount: Int
    var updatedAt: Date
    var members: [Member]
    var balances: [MemberBalance]
    var settlements: [Settlement]
    var createdAt: Date

    var isPersonal: Bool { kind == .personal }

    var summary: GroupSummary {
        GroupSummary(
            id: id, name: name, emoji: emoji, kind: kind, defaultCurrency: defaultCurrency,
            simplifyDebts: simplifyDebts, myMemberId: myMemberId, myBalance: myBalance,
            memberCount: memberCount, updatedAt: updatedAt
        )
    }

    func member(_ id: String) -> Member? { members.first { $0.id == id } }

    /// Members who can be picked for new expenses, payments and invites.
    var activeMembers: [Member] { members.filter(\.active) }

    var me: Member? { members.first(where: \.isMe) }

    /// A member's name, or a stand-in for someone who has since left.
    func memberName(_ id: String) -> String {
        member(id)?.name ?? String(localized: "Former member")
    }

    func balance(of memberId: String) -> [Money] {
        balances.first { $0.memberId == memberId }?.balance ?? []
    }
}

/// Who made a change, and whether an agent made it for them.
struct Attribution: Codable, Sendable, Hashable {
    var userId: String
    var userName: String
    var via: String
    var agentName: String?

    var isAgent: Bool { via == "agent" }
}

struct PayerLine: Codable, Sendable, Hashable {
    var memberId: String
    @DecimalString var amount: Decimal
}

struct SplitLine: Codable, Sendable, Hashable {
    var memberId: String
    @OptionalDecimalString var value: Decimal?
    @DecimalString var amount: Decimal
}

struct SplitInfo: Codable, Sendable, Hashable {
    var method: SplitMethod
    var lines: [SplitLine]

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let raw = try container.decode(String.self, forKey: .method)
        method = SplitMethod(rawValue: raw) ?? .exact
        lines = try container.decode([SplitLine].self, forKey: .lines)
    }
}

struct Expense: Codable, Sendable, Hashable, Identifiable {
    var id: String
    var groupId: String
    var kind: String
    var description: String
    var category: String
    var currency: String
    @DecimalString var amount: Decimal
    /// Units of the group's currency one unit of `currency` was worth; nil when they're the same.
    @OptionalDecimalString var rate: Decimal?
    /// The rate was typed in rather than the market rate of `date`.
    var customRate: Bool?
    /// The group's currency and the amount in it, which balances count.
    /// Missing from servers before groups had one currency.
    var groupCurrency: String?
    @OptionalDecimalString var groupAmount: Decimal?
    var date: String
    var note: String?
    var paidBy: [PayerLine]
    var split: SplitInfo
    @OptionalDecimalString var myShare: Decimal?
    @OptionalDecimalString var myNet: Decimal?
    var createdBy: Attribution
    var updatedBy: Attribution?
    var createdAt: Date
    var updatedAt: Date

    var isPayment: Bool { kind == "payment" }
    var categoryValue: ExpenseCategory { isPayment ? .payment : ExpenseCategory(key: category) }

    /// The amount in the group's currency when the expense is in another one.
    var converted: Money? {
        guard let groupCurrency, groupCurrency != currency, let groupAmount else { return nil }
        return Money(currency: groupCurrency, amount: groupAmount)
    }
    var day: Date { APIDate.date(from: date) ?? createdAt }
}

struct Activity: Codable, Sendable, Hashable, Identifiable {
    var id: String
    var groupId: String
    var groupName: String
    var action: String
    var summary: String
    var actor: Attribution
    var expenseId: String?
    var createdAt: Date
}

struct ExpensePage: Codable, Sendable {
    var expenses: [Expense]
    var next: String?
}

struct ActivityPage: Codable, Sendable {
    var activity: [Activity]
    var next: String?
}

struct GroupList: Codable, Sendable {
    var groups: [GroupSummary]
}

struct CategoryAmount: Codable, Sendable, Hashable, Identifiable {
    var category: String
    @DecimalString var amount: Decimal

    var id: String { category }
    var value: ExpenseCategory { ExpenseCategory(key: category) }
}

struct MonthAmount: Codable, Sendable, Hashable, Identifiable {
    var month: String
    @DecimalString var amount: Decimal

    var id: String { month }
    /// The first day of the month, for charts.
    var start: Date { APIDate.date(from: "\(month)-01") ?? .distantPast }
}

struct DayAmount: Codable, Sendable, Hashable, Identifiable {
    var date: String
    @DecimalString var amount: Decimal

    var id: String { date }
    var day: Date { APIDate.date(from: date) ?? .distantPast }
}

struct Spending: Codable, Sendable, Hashable {
    var currency: String
    @DecimalString var total: Decimal
    var byCategory: [CategoryAmount]
    var byMonth: [MonthAmount]
    /// Present from servers that report days and counts.
    var byDay: [DayAmount]?
    var count: Int?
}

/// The market rate an expense would get: units of `to` per unit of `from`.
struct RateQuote: Codable, Sendable, Hashable {
    var from: String
    var to: String
    var date: String
    @DecimalString var rate: Decimal
}

struct AgentGrant: Codable, Sendable, Hashable, Identifiable {
    var id: String
    var clientName: String
    var createdAt: Date
}

struct AccessToken: Codable, Sendable, Hashable, Identifiable {
    var id: String
    var label: String
    var createdAt: Date
    var lastUsedAt: Date?
}

struct AgentsInfo: Codable, Sendable {
    var grants: [AgentGrant]
    var tokens: [AccessToken]
}

struct CreatedToken: Codable, Sendable, Hashable, Identifiable {
    var id: String
    var label: String
    var token: String
    var createdAt: Date
}

struct AgentConnectRequest: Codable, Sendable, Hashable, Identifiable {
    var id: String
    var clientName: String
    var clientDomain: String?
    var redirectHost: String
    /// Access goes to a program on a computer (such as Claude Code), not a website.
    var redirectIsLoopback: Bool?
    var status: String
    var expiresAt: Date

    var isPending: Bool { status == "pending" }
}

struct Invite: Codable, Sendable, Hashable {
    var code: String
    var url: URL
    var expiresAt: Date
}

struct InvitePreview: Codable, Sendable, Hashable {
    struct Group: Codable, Sendable, Hashable {
        var id: String
        var name: String
        var emoji: String?
        var memberCount: Int
    }

    var group: Group
    var claimable: [Member]
    var alreadyMember: Bool
}

struct AuthResponse: Codable, Sendable {
    var token: String
    var user: User
}

// MARK: Request bodies

struct AppleAuthBody: Encodable, Sendable {
    var identityToken: String
    var name: String?
}

struct NameBody: Encodable, Sendable {
    var name: String
}

struct UpdateMeBody: Encodable, Sendable {
    var name: String?
    var defaultCurrency: String?
}

struct CreateGroupBody: Encodable, Sendable {
    var name: String
    var emoji: String?
    var defaultCurrency: String?
    var members: [String]?
}

struct UpdateGroupBody: Encodable, Sendable {
    var name: String?
    var emoji: String?
    var defaultCurrency: String?
    var simplifyDebts: Bool?
}

struct MemberRefBody: Encodable, Sendable {
    var memberId: String?
}

struct ExpenseBody: Encodable, Sendable {
    struct Payer: Encodable, Sendable {
        var memberId: String
        var amount: String?
    }

    struct Split: Encodable, Sendable {
        struct Line: Encodable, Sendable {
            var memberId: String
            var value: String?
        }

        var method: SplitMethod
        var lines: [Line]
    }

    var description: String?
    var amount: String?
    var currency: String?
    /// A typed exchange rate, or null for the market rate; left out when the
    /// expense is in the group's currency.
    var rate: Nullable<String>?
    var category: String?
    var date: String?
    var note: String?
    var paidBy: [Payer]?
    var split: Split?
}

/// A value sent as JSON `null` when nil, where leaving the key out would mean "unchanged".
struct Nullable<Value: Encodable & Sendable>: Encodable, Sendable {
    var value: Value?

    init(_ value: Value?) { self.value = value }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        if let value { try container.encode(value) } else { try container.encodeNil() }
    }
}

struct PaymentBody: Encodable, Sendable {
    var fromMemberId: String
    var toMemberId: String
    var amount: String
    var currency: String?
    var date: String?
    var note: String?
}

struct TokenBody: Encodable, Sendable {
    var label: String
}

// MARK: Decimal strings

/// A decimal amount that is a string on the wire (`"12.50"`).
@propertyWrapper
struct DecimalString: Codable, Sendable, Hashable {
    var wrappedValue: Decimal

    init(wrappedValue: Decimal) { self.wrappedValue = wrappedValue }

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let text = try? container.decode(String.self), let value = Currency.parseAPI(text) {
            wrappedValue = value
        } else if let number = try? container.decode(Double.self) {
            wrappedValue = Decimal(string: String(number), locale: Currency.posix) ?? Decimal(number)
        } else {
            throw DecodingError.dataCorruptedError(
                in: container, debugDescription: "Expected a decimal string.")
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(wrappedValue.description)
    }
}

/// An optional decimal string; a missing key or `null` is nil.
@propertyWrapper
struct OptionalDecimalString: Codable, Sendable, Hashable {
    var wrappedValue: Decimal?

    init(wrappedValue: Decimal?) { self.wrappedValue = wrappedValue }

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            wrappedValue = nil
        } else {
            wrappedValue = try DecimalString(from: decoder).wrappedValue
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        if let wrappedValue {
            try container.encode(wrappedValue.description)
        } else {
            try container.encodeNil()
        }
    }
}

extension KeyedDecodingContainer {
    func decode(_ type: OptionalDecimalString.Type, forKey key: Key) throws -> OptionalDecimalString {
        try decodeIfPresent(type, forKey: key) ?? OptionalDecimalString(wrappedValue: nil)
    }
}

// MARK: Dates

/// Calendar dates (`2026-10-22`) and timestamps as the API writes them.
enum APIDate {
    private static func dayFormatter() -> DateFormatter {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Currency.posix
        formatter.timeZone = .current
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }

    static func date(from day: String) -> Date? { dayFormatter().date(from: day) }

    static func string(from date: Date) -> String { dayFormatter().string(from: date) }

    static func parseTimestamp(_ text: String) -> Date? {
        if let date = try? Date(text, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)) {
            return date
        }
        if let date = try? Date(text, strategy: .iso8601) { return date }
        return nil
    }
}
