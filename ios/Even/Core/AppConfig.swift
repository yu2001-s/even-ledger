import Foundation

/// Where the app finds the Even Worker.
enum AppConfig {
    /// The Worker's public host, from `EVEN_PUBLIC_HOST` in Config/Shared.xcconfig.
    static let publicHost: String = {
        let value = Bundle.main.object(forInfoDictionaryKey: "EvenPublicHost") as? String
        return value?.isEmpty == false ? value! : "even.example.workers.dev"
    }()

    static var publicURL: URL { URL(string: "https://\(publicHost)")! }

    /// The MCP connector URL people paste into Claude, ChatGPT or another agent.
    static var mcpURL: URL { publicURL.appending(path: "mcp") }

    /// The REST API origin. Debug builds accept `EVEN_API_BASE` as an environment
    /// variable or a launch argument (`-EVEN_API_BASE http://localhost:8787`).
    static var apiBase: URL {
        #if DEBUG
        if let override = debugAPIBase { return override }
        #endif
        return publicURL
    }

    #if DEBUG
    static var debugAPIBase: URL? {
        let raw = ProcessInfo.processInfo.environment["EVEN_API_BASE"]
            ?? UserDefaults.standard.string(forKey: "EVEN_API_BASE")
        guard let raw, !raw.isEmpty else { return nil }
        return URL(string: raw)
    }
    #endif

    static var appVersion: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "0"
        let build = info?["CFBundleVersion"] as? String ?? "0"
        return "\(version) (\(build))"
    }
}
