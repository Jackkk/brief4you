import Foundation

/// Talks to the backend (see auth-contract v2). Every /api call sends the Google sign-in token
/// (Authorization: Bearer …) or, while nobody has signed in, the old shared X-API-Key.
nonisolated enum LinksAPI {
    enum APIError: LocalizedError, Equatable {
        /// Nobody is signed in and there is no API key to fall back to.
        case signedOut
        case badBaseURL
        /// 401: the token is missing, expired or revoked.
        case unauthorized
        /// 403, with the server's explanation.
        case forbidden(String?)
        case notFound
        /// 400 / 422, with the server's explanation.
        case invalidInput(String?)
        case server(status: Int, detail: String?)

        var errorDescription: String? {
            switch self {
            case .signedOut:
                L("Open My Test App to sign in.")
            case .badBaseURL:
                L("The server address in Config.swift isn't valid. It should look like https://my-app.onrender.com")
            case .unauthorized:
                L("Your session has expired. Please sign in again in My Test App.")
            case .forbidden(let detail):
                detail ?? L("You aren't allowed to do this.")
            case .notFound:
                L("The server couldn't find this link anymore (404).")
            case .invalidInput(let detail):
                detail ?? L("The server says this isn't a valid URL.")
            case .server(let status, let detail):
                detail ?? L("The server returned an error (\(status)). Try again in a moment.")
            }
        }
    }

    /// Answer of POST /api/links: `isNew` is false when the video was already in the library.
    struct SaveResult: Sendable {
        let link: SavedLink?
        let isNew: Bool
    }

    struct TokenResponse: Decodable, Sendable {
        let token: String
        let user: Me?
    }

    // MARK: - Account

    /// Exchanges the one-time code from the sign-in page for a long-lived token (no auth header).
    static func exchange(code: String, verifier: String) async throws -> TokenResponse {
        let body = ["code": code, "code_verifier": verifier]
        return try decode(await send("POST", "/api/auth/mobile/token", body: body, authenticated: false))
    }

    static func me() async throws -> Me {
        try decode(await send("GET", "/api/me"))
    }

    static func updateLanguage(_ language: AppLanguage) async throws -> Me {
        try decode(await send("PATCH", "/api/me", body: ["language": language.rawValue]))
    }

    /// Revokes the current token on the server.
    static func logout() async throws {
        _ = try await send("POST", "/api/auth/logout")
    }

    // MARK: - Links

    static func links() async throws -> [SavedLink] {
        try decode(await send("GET", "/api/links"))
    }

    /// Saves the link. For a YouTube video the server also fetches the transcript and
    /// analyzes it before answering, so this can take a while.
    static func save(_ url: String, title: String? = nil) async throws -> SaveResult {
        var body = ["url": url]
        if let title, !title.isEmpty { body["title"] = title }
        let (data, status) = try await send("POST", "/api/links", body: body)
        return SaveResult(link: try? JSONDecoder().decode(SavedLink.self, from: data), isNew: status != 200)
    }

    /// Runs the video analysis again (normal users: only after an error).
    static func analyze(id: String) async throws -> SavedLink? {
        let (data, _) = try await send("POST", "/api/links/\(escaped(id))/analyze")
        return try? JSONDecoder().decode(SavedLink.self, from: data)
    }

    /// Removes the link from your library only.
    static func deleteLink(id: String) async throws {
        _ = try await send("DELETE", "/api/links/\(escaped(id))")
    }

    // MARK: - Prompts (admins only)

    struct PromptChanges: Encodable, Sendable {
        var title: String?
        var instruction: String?
        var position: Int?
        var enabled: Bool?
    }

    static func prompts() async throws -> [Prompt] {
        try decode(await send("GET", "/api/prompts"))
    }

    static func createPrompt(title: String, instruction: String) async throws {
        _ = try await send("POST", "/api/prompts", body: PromptChanges(title: title, instruction: instruction))
    }

    static func updatePrompt(id: Int, _ changes: PromptChanges) async throws {
        _ = try await send("PUT", "/api/prompts/\(id)", body: changes)
    }

    static func deletePrompt(id: Int) async throws {
        _ = try await send("DELETE", "/api/prompts/\(id)")
    }

    // MARK: - Plumbing

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = Config.requestTimeout
        configuration.timeoutIntervalForResource = Config.requestTimeout + 30
        return URLSession(configuration: configuration)
    }()

    /// The server address. In debug builds it can be replaced for testing with a local server.
    static var baseURL: String {
        #if DEBUG
        if let override = AppGroup.defaults.string(forKey: "apiBaseURL"), !override.isEmpty {
            return override
        }
        #endif
        return Config.baseURL
    }

    /// True if a call can be made: someone signed in, or the temporary API key is set.
    static var hasCredentials: Bool {
        TokenStore.token != nil || hasAPIKey
    }

    private static var hasAPIKey: Bool {
        !Config.apiKey.isEmpty && !Config.apiKey.contains("PASTE-YOUR")
    }

    private static func escaped(_ id: String) -> String {
        id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? id
    }

    private static func send(
        _ method: String,
        _ path: String,
        body: (any Encodable & Sendable)? = nil,
        authenticated: Bool = true
    ) async throws -> (Data, Int) {
        let base = baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        guard let endpoint = URL(string: base + path), endpoint.host != nil else {
            throw APIError.badBaseURL
        }

        var request = URLRequest(url: endpoint, timeoutInterval: Config.requestTimeout)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(AppLanguage.current.rawValue, forHTTPHeaderField: "Accept-Language")
        if authenticated {
            if let token = TokenStore.token {
                request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            } else if hasAPIKey {
                request.setValue(Config.apiKey, forHTTPHeaderField: "X-API-Key")
            } else {
                throw APIError.signedOut
            }
        }
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONEncoder().encode(body)
        }

        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        let detail = serverDetail(data)
        switch status {
        case 200...299:
            return (data, status)
        case 401:
            throw APIError.unauthorized
        case 403:
            throw APIError.forbidden(detail)
        case 404:
            throw APIError.notFound
        case 400, 422:
            throw APIError.invalidInput(detail)
        default:
            throw APIError.server(status: status, detail: detail)
        }
    }

    private static func decode<T: Decodable>(_ response: (Data, Int)) throws -> T {
        try JSONDecoder().decode(T.self, from: response.0)
    }

    /// FastAPI errors: {"detail": "text"} or {"detail": [{"msg": "text"}, …]}.
    private static func serverDetail(_ data: Data) -> String? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        if let text = object["detail"] as? String { return text }
        if let list = object["detail"] as? [[String: Any]], let message = list.first?["msg"] as? String {
            return message.replacingOccurrences(of: "Value error, ", with: "")
        }
        return nil
    }

    /// Turns any error into a sentence a person can act on.
    static func message(for error: Error) -> String {
        guard let urlError = error as? URLError else {
            return error.localizedDescription
        }
        switch urlError.code {
        case .timedOut:
            return L("The server didn't answer within \(Int(Config.requestTimeout)) seconds. It may still be waking up. Try again.")
        case .cannotFindHost, .dnsLookupFailed:
            return L("Can't find the server. Check baseURL in Config.swift.")
        case .cannotConnectToHost, .networkConnectionLost:
            return L("Can't reach the server. It may be down or starting up. Try again.")
        case .notConnectedToInternet:
            return L("No internet connection. Check your connection and try again.")
        case .appTransportSecurityRequiresSecureConnection:
            return L("The server address must start with https:// (see Config.swift).")
        default:
            return urlError.localizedDescription
        }
    }
}
