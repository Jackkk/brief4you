import Foundation

/// What the server sends back after saving (only the fields we display).
nonisolated struct SavedLink: Decodable, Sendable {
    let url: String?
    let title: String?
}

/// Talks to the backend: POST {baseURL}/api/links with {"url": "..."}.
nonisolated enum LinksAPI {
    enum SaveError: LocalizedError {
        case notConfigured
        case badBaseURL
        case unauthorized
        case invalidURL
        case server(status: Int)

        var errorDescription: String? {
            switch self {
            case .notConfigured:
                "The server isn't set up yet. Put your server address and API key in Config.swift, then run the app again."
            case .badBaseURL:
                "The server address in Config.swift isn't valid. It should look like https://my-app.onrender.com"
            case .unauthorized:
                "The server rejected the API key (401). Check apiKey in Config.swift."
            case .invalidURL:
                "The server says this isn't a valid URL (422)."
            case .server(let status):
                "The server returned an error (\(status)). Try again in a moment."
            }
        }
    }

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = Config.requestTimeout
        configuration.timeoutIntervalForResource = Config.requestTimeout + 30
        return URLSession(configuration: configuration)
    }()

    static func save(_ url: URL) async throws -> SavedLink? {
        guard !Config.baseURL.contains("YOUR-APP"), !Config.apiKey.contains("PASTE-YOUR") else {
            throw SaveError.notConfigured
        }
        let base = Config.baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        guard let endpoint = URL(string: base + "/api/links"), endpoint.host != nil else {
            throw SaveError.badBaseURL
        }

        var request = URLRequest(url: endpoint, timeoutInterval: Config.requestTimeout)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(Config.apiKey, forHTTPHeaderField: "X-API-Key")
        request.httpBody = try JSONEncoder().encode(["url": url.absoluteString])

        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        switch status {
        case 200...299:
            return try? JSONDecoder().decode(SavedLink.self, from: data)
        case 401, 403:
            throw SaveError.unauthorized
        case 422:
            throw SaveError.invalidURL
        default:
            throw SaveError.server(status: status)
        }
    }

    /// Turns any error into a sentence a person can act on.
    static func message(for error: Error) -> String {
        guard let urlError = error as? URLError else {
            return error.localizedDescription
        }
        switch urlError.code {
        case .timedOut:
            return "The server didn't answer within \(Int(Config.requestTimeout)) seconds. It may still be waking up. Tap Retry."
        case .cannotFindHost, .dnsLookupFailed:
            return "Can't find the server. Check baseURL in Config.swift."
        case .cannotConnectToHost, .networkConnectionLost:
            return "Can't reach the server. It may be down or starting up. Tap Retry."
        case .notConnectedToInternet:
            return "No internet connection. Check your connection and tap Retry."
        case .appTransportSecurityRequiresSecureConnection:
            return "The server address must start with https:// (see Config.swift)."
        default:
            return urlError.localizedDescription
        }
    }
}
