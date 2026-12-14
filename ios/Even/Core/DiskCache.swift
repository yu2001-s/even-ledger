import Foundation

/// The last data the app saw, so launch shows something at once and reads work
/// offline. It is a cache only: every screen refreshes from the server.
struct LedgerSnapshot: Codable, Sendable {
    var me: User?
    var groups: [GroupSummary] = []
    var details: [String: LedgerGroup] = [:]
    var expenses: [String: [Expense]] = [:]
    var activity: [Activity] = []
}

enum DiskCache {
    private static var url: URL {
        URL.applicationSupportDirectory.appending(path: "ledger-cache.json")
    }

    static func load() -> LedgerSnapshot? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? APIClient.makeDecoder().decode(LedgerSnapshot.self, from: data)
    }

    static func save(_ snapshot: LedgerSnapshot) {
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(date.formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true)))
        }
        guard let data = try? encoder.encode(snapshot) else { return }
        let url = url
        Task.detached(priority: .utility) {
            try? FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        }
    }

    static func clear() {
        try? FileManager.default.removeItem(at: url)
    }
}
