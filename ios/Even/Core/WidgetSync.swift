import AppIntents
import Foundation
import WidgetKit

/// Keeps the widgets' snapshot current: this month's spending, the last
/// seven days, and your balance in the current group.
@MainActor
enum WidgetSync {
    static func publish(ledger: LedgerStore, groupId: String?) async {
        guard ledger.me != nil else { return }
        let currency = ledger.defaultCurrency
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: .now)
        let monthStart = calendar.dateInterval(of: .month, for: .now)?.start ?? today
        let weekStart = calendar.date(byAdding: .day, value: -6, to: today) ?? today
        async let monthly = try? ledger.spending(from: monthStart, to: .now, currency: currency, groupId: nil)
        async let weekly = try? ledger.spending(from: weekStart, to: .now, currency: currency, groupId: nil)
        let (month, week) = await (monthly, weekly)
        guard let month else { return }

        var byDay: [Date: Double] = [:]
        for item in week?.byDay ?? [] {
            byDay[calendar.startOfDay(for: item.day), default: 0] += item.amount.doubleValue
        }
        let days = (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: weekStart) }
        let group = ledger.groups.first { $0.id == groupId }
        let balance = (group?.myBalance ?? [])
            .filter { $0.amount != 0 }
            .map { WidgetSnapshot.Line(text: Currency.format(abs($0.amount), $0.currency), owedToMe: $0.amount > 0) }

        WidgetSnapshot(
            monthSpent: Currency.format(month.total, currency),
            monthName: Date.now.formatted(.dateTime.month(.wide)),
            week: days.map { byDay[$0] ?? 0 },
            groupName: ledger.title(ofGroup: groupId),
            balance: balance,
            updatedAt: .now
        ).save()
        WidgetCenter.shared.reloadAllTimelines()
    }

    /// Signing out leaves nothing personal on the Home Screen.
    static func clear() {
        UserDefaults(suiteName: WidgetSnapshot.appGroup)?.removeObject(forKey: "widgetSnapshot")
        WidgetCenter.shared.reloadAllTimelines()
    }
}

/// Siri and Spotlight: "Add an expense in Even".
struct EvenShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: AddExpenseIntent(),
            phrases: ["Add an expense in \(.applicationName)", "Log spending in \(.applicationName)"],
            shortTitle: "Add expense",
            systemImageName: "plus.circle")
    }
}
