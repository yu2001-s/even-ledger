import AuthenticationServices
import Foundation
import Observation

/// A link the app was opened with: `/join/<code>` or `/connect/<id>`, as a
/// universal link on the public host or as `even://join/<code>`.
enum DeepLink: Identifiable, Hashable, Sendable {
    case join(String)
    case connect(String)
    /// even://add — Quick Add, from widgets and the Control Center button.
    case add

    var id: String {
        switch self {
        case .join(let code): "join:\(code)"
        case .connect(let ref): "connect:\(ref)"
        case .add: "add"
        }
    }

    init?(url: URL) {
        var parts = url.pathComponents.filter { $0 != "/" }
        if url.scheme == "even", let host = url.host() { parts.insert(host, at: 0) }
        if parts == ["add"] {
            self = .add
            return
        }
        guard parts.count >= 2 else { return nil }
        let value = parts[1]
        switch parts[0] {
        case "join": self = .join(value)
        case "connect": self = .connect(value)
        default: return nil
        }
    }

    /// Accepts a pasted join link or a bare invite code.
    static func joinCode(from text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let url = URL(string: trimmed), url.scheme != nil, case .join(let code)? = DeepLink(url: url) {
            return code
        }
        guard !trimmed.contains("/"), !trimmed.contains(" ") else { return nil }
        return trimmed
    }
}

/// The signed-in session and app-wide navigation state.
@MainActor
@Observable
final class AppModel {
    enum Phase: Equatable {
        case signedOut
        case signedIn
    }

    private(set) var phase: Phase
    /// A link waiting to be shown once the person is signed in.
    var pendingLink: DeepLink?
    /// The link currently shown as a sheet.
    var presentedLink: DeepLink?
    /// The tab the person is on.
    var selectedTab: AppTab = .overview
    /// The group every tab shows and the add button adds to; nil means the
    /// personal ledger. Remembered across launches.
    var currentGroupId: String? = UserDefaults.standard.string(forKey: "currentGroupId") {
        didSet { UserDefaults.standard.set(currentGroupId, forKey: "currentGroupId") }
    }

    /// Show a group (for example one just joined or created) on the Overview tab.
    func show(groupId: String) {
        currentGroupId = groupId
        selectedTab = .overview
    }

    let api: APIClient
    let ledger: LedgerStore

    init() {
        let api = APIClient(base: AppConfig.apiBase)
        self.api = api
        ledger = LedgerStore(api: api)
        if let token = Keychain.readToken() {
            api.token = token
            phase = .signedIn
            ledger.loadCache()
        } else {
            phase = .signedOut
        }
        api.onUnauthorized = { [weak self] in self?.signOutLocally() }
    }

    // MARK: Signing in

    func signInWithApple(_ authorization: ASAuthorization) async throws {
        guard let credential = authorization.credential as? ASAuthorizationAppleIDCredential,
              let tokenData = credential.identityToken,
              let identityToken = String(data: tokenData, encoding: .utf8)
        else {
            throw APIError(
                status: 0, code: "apple",
                message: String(localized: "Apple did not return a sign-in token. Try again."))
        }
        // Apple only shares the name the first time someone signs in.
        let name = credential.fullName.flatMap { components -> String? in
            let formatted = PersonNameComponentsFormatter.localizedString(from: components, style: .default)
            return formatted.isEmpty ? nil : formatted
        }
        let response: AuthResponse = try await api.send(
            "POST", "v1/auth/apple", body: AppleAuthBody(identityToken: identityToken, name: name))
        didSignIn(response)
    }

    #if DEBUG
    func devSignIn(name: String) async throws {
        let response: AuthResponse = try await api.send("POST", "v1/auth/dev", body: NameBody(name: name))
        didSignIn(response)
    }
    #endif

    private func didSignIn(_ response: AuthResponse) {
        Keychain.saveToken(response.token)
        api.token = response.token
        ledger.reset()
        phase = .signedIn
        selectedTab = .overview
        currentGroupId = nil
        Task { try? await ledger.refreshAll() }
        showPendingLink()
    }

    // MARK: Signing out

    func signOut() async {
        try? await api.send("POST", "v1/auth/signout")
        signOutLocally()
    }

    func deleteAccount() async throws {
        try await api.send("DELETE", "v1/me")
        signOutLocally()
    }

    private func signOutLocally() {
        WidgetSync.clear()
        Keychain.deleteToken()
        api.token = nil
        ledger.reset()
        presentedLink = nil
        phase = .signedOut
    }

    // MARK: Links

    func open(_ url: URL) {
        // even://stats and even://overview pick a tab (widgets link there).
        if url.scheme == "even", let host = url.host() {
            if host == "stats" { selectedTab = .stats; return }
            if host == "overview" { selectedTab = .overview; return }
        }
        guard let link = DeepLink(url: url) else { return }
        pendingLink = link
        showPendingLink()
    }

    func showPendingLink() {
        guard phase == .signedIn, let link = pendingLink else { return }
        pendingLink = nil
        presentedLink = link
    }
}

/// The tabs, plus `add`: the separate round button beside the tab bar, which
/// opens Quick Add instead of switching tabs.
enum AppTab: Hashable {
    case overview, records, stats, settings, add
}
