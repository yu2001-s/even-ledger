import Foundation

/// An error from the Even API (`{"error": {"code", "message"}}`) or the network.
struct APIError: LocalizedError, Sendable, Equatable {
    var status: Int
    var code: String
    var message: String

    var errorDescription: String? { message }

    static func network(_ error: Error) -> APIError {
        APIError(status: 0, code: "network", message: error.localizedDescription)
    }
}

/// Talks to the Worker's REST API (`/v1`). Every request carries the session
/// token; a 401 on an authenticated request signs the app out.
@MainActor
final class APIClient {
    let base: URL
    var token: String?
    /// Called when the server rejects the session token.
    var onUnauthorized: (() -> Void)?

    private let session: URLSession
    private let decoder: JSONDecoder
    private let encoder: JSONEncoder

    init(base: URL) {
        self.base = base
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = 30
        configuration.waitsForConnectivity = false
        session = URLSession(configuration: configuration)
        decoder = Self.makeDecoder()
        encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
    }

    nonisolated static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let text = try container.decode(String.self)
            guard let date = APIDate.parseTimestamp(text) else {
                throw DecodingError.dataCorruptedError(
                    in: container, debugDescription: "Unrecognized timestamp \(text)")
            }
            return date
        }
        return decoder
    }

    // MARK: Requests

    func get<Response: Decodable>(
        _ path: String, query: [String: String?] = [:], as type: Response.Type = Response.self
    ) async throws -> Response {
        let data = try await perform("GET", path, query: query, body: nil)
        return try decode(data)
    }

    func send<Response: Decodable>(
        _ method: String, _ path: String, body: (any Encodable)? = nil,
        as type: Response.Type = Response.self
    ) async throws -> Response {
        let data = try await perform(method, path, query: [:], body: body)
        return try decode(data)
    }

    /// For endpoints that answer 204.
    func send(_ method: String, _ path: String, body: (any Encodable)? = nil) async throws {
        _ = try await perform(method, path, query: [:], body: body)
    }

    // MARK: Plumbing

    /// The app's own language (en, zh-Hant or zh-Hans), then English.
    private static var acceptLanguage: String {
        let language = Bundle.main.preferredLocalizations.first ?? "en"
        return language == "en" ? "en" : "\(language), en;q=0.5"
    }

    private func perform(
        _ method: String, _ path: String, query: [String: String?], body: (any Encodable)?
    ) async throws -> Data {
        var components = URLComponents(
            url: base.appending(path: path), resolvingAgainstBaseURL: false)!
        let items = query.compactMap { key, value in value.map { URLQueryItem(name: key, value: $0) } }
        if !items.isEmpty { components.queryItems = items.sorted { $0.name < $1.name } }

        var request = URLRequest(url: components.url!)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        // The server writes activity summaries in this language and dates
        // "today" in this time zone.
        request.setValue(Self.acceptLanguage, forHTTPHeaderField: "Accept-Language")
        request.setValue(TimeZone.current.identifier, forHTTPHeaderField: "X-Timezone")
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try encoder.encode(body)
        }

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw APIError.network(error)
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            let error = apiError(status: status, data: data)
            if status == 401, token != nil { onUnauthorized?() }
            throw error
        }
        return data
    }

    private func decode<Response: Decodable>(_ data: Data) throws -> Response {
        do {
            return try decoder.decode(Response.self, from: data)
        } catch {
            throw APIError(
                status: 0, code: "decoding",
                message: String(localized: "The server sent something this version of Even does not understand.")
                    + " (\(error))")
        }
    }

    private struct Envelope: Decodable {
        struct Body: Decodable {
            var code: String
            var message: String
        }
        var error: Body
    }

    private func apiError(status: Int, data: Data) -> APIError {
        if let envelope = try? decoder.decode(Envelope.self, from: data) {
            return APIError(status: status, code: envelope.error.code, message: envelope.error.message)
        }
        return APIError(
            status: status, code: "http_\(status)",
            message: String(localized: "Something went wrong (\(status)). Try again."))
    }
}
