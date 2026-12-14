import AppIntents
import Foundation

/// Opens Even straight to Quick Add. Used by the Control Center button,
/// the Action button and Siri ("Add an expense in Even").
struct AddExpenseIntent: AppIntent {
    static let title: LocalizedStringResource = "Add expense"
    static let description = IntentDescription("Open Even ready to log an expense.")
    static let openAppWhenRun = true

    func perform() async throws -> some IntentResult & OpensIntent {
        .result(opensIntent: OpenURLIntent(URL(string: "even://add")!))
    }
}
