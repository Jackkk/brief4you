import Foundation

/// What the server sends back after saving (only the fields we display).
/// Every field is optional so an older server (without video analysis) still works.
nonisolated struct SavedLink: Decodable, Sendable {
    let id: String?
    let url: String?
    let title: String?
    let analysisStatus: AnalysisStatus
    let analysisError: String?
    let analysis: Analysis?

    enum AnalysisStatus: String, Sendable {
        case none, done, error
    }

    struct Analysis: Decodable, Sendable {
        let model: String?
        let generatedAt: String?
        let sections: [Section]

        enum CodingKeys: String, CodingKey {
            case model
            case generatedAt = "generated_at"
            case sections
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            model = try? container.decodeIfPresent(String.self, forKey: .model)
            generatedAt = try? container.decodeIfPresent(String.self, forKey: .generatedAt)
            sections = (try? container.decodeIfPresent([Section].self, forKey: .sections)) ?? []
        }
    }

    struct Section: Decodable, Sendable {
        let promptID: Int?
        let title: String
        let content: String

        enum CodingKeys: String, CodingKey {
            case promptID = "prompt_id"
            case title
            case content
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            promptID = try? container.decodeIfPresent(Int.self, forKey: .promptID)
            title = (try? container.decodeIfPresent(String.self, forKey: .title)) ?? ""
            content = (try? container.decodeIfPresent(String.self, forKey: .content)) ?? ""
        }
    }

    enum CodingKeys: String, CodingKey {
        case id, url, title
        case analysisStatus = "analysis_status"
        case analysisError = "analysis_error"
        case analysis
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if let number = try? container.decodeIfPresent(Int.self, forKey: .id) {
            id = String(number)
        } else {
            id = try? container.decodeIfPresent(String.self, forKey: .id)
        }
        url = try? container.decodeIfPresent(String.self, forKey: .url)
        title = try? container.decodeIfPresent(String.self, forKey: .title)
        let status = (try? container.decodeIfPresent(String.self, forKey: .analysisStatus)) ?? nil
        analysisStatus = status.flatMap(AnalysisStatus.init(rawValue:)) ?? .none
        analysisError = try? container.decodeIfPresent(String.self, forKey: .analysisError)
        analysis = try? container.decodeIfPresent(Analysis.self, forKey: .analysis)
    }
}

/// Talks to the backend: POST {baseURL}/api/links with {"url": "..."}
/// and POST {baseURL}/api/links/{id}/analyze.
nonisolated enum LinksAPI {
    enum SaveError: LocalizedError {
        case notConfigured
        case badBaseURL
        case unauthorized
        case invalidURL
        case notFound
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
            case .notFound:
                "The server couldn't find this link anymore (404)."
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

    /// Saves the link. For a YouTube video the server also fetches the transcript and
    /// analyzes it before answering, so this can take a while.
    static func save(_ url: URL) async throws -> SavedLink? {
        try await post("/api/links", body: ["url": url.absoluteString])
    }

    /// Asks the server to run the video analysis again for an already saved link.
    static func analyze(id: String) async throws -> SavedLink? {
        let encoded = id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? id
        return try await post("/api/links/\(encoded)/analyze", body: nil)
    }

    private static func post(_ path: String, body: [String: String]?) async throws -> SavedLink? {
        guard !Config.baseURL.contains("YOUR-APP"), !Config.apiKey.contains("PASTE-YOUR") else {
            throw SaveError.notConfigured
        }
        let base = Config.baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        guard let endpoint = URL(string: base + path), endpoint.host != nil else {
            throw SaveError.badBaseURL
        }

        var request = URLRequest(url: endpoint, timeoutInterval: Config.requestTimeout)
        request.httpMethod = "POST"
        request.setValue(Config.apiKey, forHTTPHeaderField: "X-API-Key")
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONEncoder().encode(body)
        }

        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        switch status {
        case 200...299:
            return try? JSONDecoder().decode(SavedLink.self, from: data)
        case 401, 403:
            throw SaveError.unauthorized
        case 404:
            throw SaveError.notFound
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
