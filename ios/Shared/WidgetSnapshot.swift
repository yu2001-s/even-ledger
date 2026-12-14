import Foundation

/// What the widgets show, written by the app into the shared App Group
/// whenever its data changes. Amounts arrive already formatted so the
/// widgets need no currency logic of their own.
struct WidgetSnapshot: Codable, Sendable {
    /// "NT$14,265": the person's own spending this month in their default currency.
    var monthSpent: String
    /// The month's name for the caption, e.g. "October" / "10月".
    var monthName: String
    /// The last seven days' spending, oldest first, for the bars.
    var week: [Double]
    /// The current group's name ("My ledger" for the personal ledger).
    var groupName: String
    /// The person's balance in the current group, one line per currency:
    /// amount text and whether it is money owed to them.
    var balance: [Line]
    var updatedAt: Date

    struct Line: Codable, Sendable, Hashable {
        var text: String
        var owedToMe: Bool
    }

    static let appGroup = "group.com.example.even"
    private static let key = "widgetSnapshot"

    static func load() -> WidgetSnapshot? {
        guard let data = UserDefaults(suiteName: appGroup)?.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(WidgetSnapshot.self, from: data)
    }

    func save() {
        guard let data = try? JSONEncoder().encode(self) else { return }
        UserDefaults(suiteName: Self.appGroup)?.set(data, forKey: Self.key)
    }

    /// Shown before the app has written anything, and in the widget gallery.
    static let placeholder = WidgetSnapshot(
        monthSpent: "NT$14,265", monthName: "October", week: [120, 0, 3450, 180, 0, 990, 860],
        groupName: "🏠 Home", balance: [Line(text: "NT$4,481", owedToMe: true)], updatedAt: .now)
}
