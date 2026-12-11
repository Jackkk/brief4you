import Foundation

/// A link of the library, as the server sends it.
/// Every field is decoded leniently so an older server (without video analysis) still works.
nonisolated struct SavedLink: Decodable, Sendable, Identifiable {
    let id: String
    let url: String?
    let title: String?
    let createdAt: Date?
    let language: String?
    let analysisStatus: AnalysisStatus
    let analysisError: String?
    let analysis: Analysis?
    /// The projects this link belongs to (empty when in none, or with an older server).
    let projectIDs: [String]

    enum AnalysisStatus: String, Sendable {
        case none, done, error
    }

    struct Analysis: Decodable, Sendable {
        let model: String?
        let generatedAt: Date?
        let sections: [Section]

        enum CodingKeys: String, CodingKey {
            case model
            case generatedAt = "generated_at"
            case sections
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            model = try? container.decodeIfPresent(String.self, forKey: .model)
            generatedAt = ServerDate.parse(try? container.decodeIfPresent(String.self, forKey: .generatedAt))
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
        case id, url, title, language
        case createdAt = "created_at"
        case analysisStatus = "analysis_status"
        case analysisError = "analysis_error"
        case analysis
        case projectIDs = "project_ids"
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        url = try? container.decodeIfPresent(String.self, forKey: .url)
        if let number = try? container.decodeIfPresent(Int.self, forKey: .id) {
            id = String(number)
        } else {
            id = (try? container.decodeIfPresent(String.self, forKey: .id)) ?? url ?? UUID().uuidString
        }
        title = try? container.decodeIfPresent(String.self, forKey: .title)
        createdAt = ServerDate.parse(try? container.decodeIfPresent(String.self, forKey: .createdAt))
        language = try? container.decodeIfPresent(String.self, forKey: .language)
        let status = (try? container.decodeIfPresent(String.self, forKey: .analysisStatus)) ?? nil
        analysisStatus = status.flatMap(AnalysisStatus.init(rawValue:)) ?? .none
        analysisError = try? container.decodeIfPresent(String.self, forKey: .analysisError)
        analysis = try? container.decodeIfPresent(Analysis.self, forKey: .analysis)
        projectIDs = ServerID.list(container, .projectIDs)
    }

    /// Text of the error, or a generic one if the server didn't say.
    var errorReason: String {
        analysisError.flatMap { $0.isEmpty ? nil : $0 } ?? L("unknown error")
    }
}

/// A user's project: a named group of saved links, with an on-demand combined summary.
nonisolated struct Project: Decodable, Sendable, Identifiable {
    let id: String
    let name: String
    let createdAt: Date?
    let linkCount: Int
    /// Links with a saved video analysis: the inputs of the combined summary.
    let analysedLinkCount: Int
    /// Status of the summary in the profile's current language.
    let summaryStatus: SavedLink.AnalysisStatus
    let summaryError: String?
    /// True when videos were added, removed or re-analysed since the summary was written.
    let summaryOutdated: Bool
    let summary: Summary?

    struct Summary: Decodable, Sendable {
        let model: String?
        /// The "last refreshed" date.
        let generatedAt: Date?
        let language: String?
        let content: String
        let linkCount: Int?
        let inputTruncated: Bool

        enum CodingKeys: String, CodingKey {
            case model, language, content
            case generatedAt = "generated_at"
            case linkCount = "link_count"
            case inputTruncated = "input_truncated"
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            model = try? container.decodeIfPresent(String.self, forKey: .model)
            generatedAt = ServerDate.parse(try? container.decodeIfPresent(String.self, forKey: .generatedAt))
            language = try? container.decodeIfPresent(String.self, forKey: .language)
            content = (try? container.decodeIfPresent(String.self, forKey: .content)) ?? ""
            linkCount = try? container.decodeIfPresent(Int.self, forKey: .linkCount)
            inputTruncated = (try? container.decodeIfPresent(Bool.self, forKey: .inputTruncated)) ?? false
        }
    }

    enum CodingKeys: String, CodingKey {
        case id, name, summary
        case createdAt = "created_at"
        case linkCount = "link_count"
        case analysedLinkCount = "analysed_link_count"
        case summaryStatus = "summary_status"
        case summaryError = "summary_error"
        case summaryOutdated = "summary_outdated"
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = ServerID.single(container, .id) ?? UUID().uuidString
        name = (try? container.decodeIfPresent(String.self, forKey: .name)) ?? ""
        createdAt = ServerDate.parse(try? container.decodeIfPresent(String.self, forKey: .createdAt))
        linkCount = (try? container.decodeIfPresent(Int.self, forKey: .linkCount)) ?? 0
        analysedLinkCount = (try? container.decodeIfPresent(Int.self, forKey: .analysedLinkCount)) ?? 0
        let status = (try? container.decodeIfPresent(String.self, forKey: .summaryStatus)) ?? nil
        summaryStatus = status.flatMap(SavedLink.AnalysisStatus.init(rawValue:)) ?? .none
        summaryError = try? container.decodeIfPresent(String.self, forKey: .summaryError)
        summaryOutdated = (try? container.decodeIfPresent(Bool.self, forKey: .summaryOutdated)) ?? false
        summary = try? container.decodeIfPresent(Summary.self, forKey: .summary)
    }

    var choice: ProjectChoice { ProjectChoice(id: id, name: name) }
}

/// Ids are numbers on the server; the app keeps them as text.
nonisolated enum ServerID {
    static func single<K: CodingKey>(_ container: KeyedDecodingContainer<K>, _ key: K) -> String? {
        if let number = try? container.decodeIfPresent(Int.self, forKey: key) { return String(number) }
        return try? container.decodeIfPresent(String.self, forKey: key)
    }

    static func list<K: CodingKey>(_ container: KeyedDecodingContainer<K>, _ key: K) -> [String] {
        if let numbers = try? container.decodeIfPresent([Int].self, forKey: key) { return numbers.map(String.init) }
        return (try? container.decodeIfPresent([String].self, forKey: key)) ?? []
    }
}

/// Sends an id back as a number when it is one (the server's ids are integers).
nonisolated struct JSONID: Encodable, Sendable {
    let value: String

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        if let number = Int(value) {
            try container.encode(number)
        } else {
            try container.encode(value)
        }
    }

    static func list(_ ids: some Sequence<String>) -> [JSONID] {
        var seen = Set<String>()
        return ids.filter { seen.insert($0).inserted }.map(JSONID.init)
    }
}

/// A question asked to Gemini about every YouTube video (admins only).
nonisolated struct Prompt: Codable, Sendable, Identifiable, Equatable {
    let id: Int
    var title: String
    var instruction: String
    var position: Int
    var enabled: Bool
}

/// The signed-in user, from GET /api/me.
nonisolated struct Me: Decodable, Sendable, Equatable {
    let id: String
    let email: String
    let name: String?
    let image: String?
    let language: AppLanguage
    let isAdmin: Bool
    /// nil means unlimited (admins).
    let dailyLimit: Int?
    let analysesToday: Int

    enum CodingKeys: String, CodingKey {
        case id, email, name, image, language
        case isAdmin = "is_admin"
        case dailyLimit = "daily_limit"
        case analysesToday = "analyses_today"
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if let number = try? container.decodeIfPresent(Int.self, forKey: .id) {
            id = String(number)
        } else {
            id = (try? container.decodeIfPresent(String.self, forKey: .id)) ?? ""
        }
        email = (try? container.decodeIfPresent(String.self, forKey: .email)) ?? ""
        name = try? container.decodeIfPresent(String.self, forKey: .name)
        image = try? container.decodeIfPresent(String.self, forKey: .image)
        let code = (try? container.decodeIfPresent(String.self, forKey: .language)) ?? nil
        language = code.flatMap(AppLanguage.init(rawValue:)) ?? .english
        isAdmin = (try? container.decodeIfPresent(Bool.self, forKey: .isAdmin)) ?? false
        dailyLimit = try? container.decodeIfPresent(Int.self, forKey: .dailyLimit)
        analysesToday = (try? container.decodeIfPresent(Int.self, forKey: .analysesToday)) ?? 0
    }
}

/// Server timestamps look like "2026-05-04T09:12:00Z" (sometimes with fractions of a second).
nonisolated enum ServerDate {
    static func parse(_ text: String?) -> Date? {
        guard let text else { return nil }
        if let date = try? Date(text, strategy: .iso8601) { return date }
        return try? Date(text, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true))
    }
}

extension String {
    /// Same rule as the backend (backend/app/youtube.py), used only for display.
    nonisolated var isYouTubeURL: Bool {
        let pattern = #"^https?://(?:(?:www\.|m\.|music\.)?youtube\.com/(?:watch\?(?:.*&)?v=|shorts/|live/|embed/)|youtu\.be/)[\w-]{11}"#
        return trimmingCharacters(in: .whitespacesAndNewlines)
            .range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
    }
}
