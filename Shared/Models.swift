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
    /// What was saved (pdf-api-contract v1.1). Older servers don't send it: guessed from the address.
    let sourceType: SourceType
    /// The YouTube video id (null for PDFs and other pages).
    let videoID: String?
    /// The video's public preview image (null for PDFs and other pages, or an older server).
    let thumbnailURL: URL?
    /// Length of the video, when the server knows it.
    let durationSeconds: Int?
    /// false: YouTube doesn't allow this video in other apps, so it opens in YouTube. nil: unknown.
    let embeddable: Bool?
    /// The stored PDF's details; nil for videos and web pages.
    let document: Document?

    enum AnalysisStatus: String, Sendable {
        case none, done, error
    }

    enum SourceType: String, Sendable {
        case web, youtube, pdf
    }

    /// `document` of a PDF item: the file kept privately on the server.
    struct Document: Decodable, Sendable, Equatable {
        var filename: String?
        /// The address it was imported from; nil when it came from the device.
        var sourceURL: String?
        var sizeBytes: Int?
        var pageCount: Int?
        var pagesRead: Int?
        var pagesWithoutText: Int?
        var textChars: Int?
        var textTruncated = false
        var analysisInputTruncated = false
        /// "full", "partial" (some scanned pages) or "none" (scanned / image-only).
        var textLayer: String?
        /// How the last good analysis was made: "text" or "pages" (Gemini reading the page images).
        var analysisMode: String?
        /// Scanned pages the last analysis couldn't read.
        var analysisPagesNotCovered = 0

        enum CodingKeys: String, CodingKey {
            case filename
            case sourceURL = "source_url"
            case sizeBytes = "size_bytes"
            case pageCount = "page_count"
            case pagesRead = "pages_read"
            case pagesWithoutText = "pages_without_text"
            case textChars = "text_chars"
            case textTruncated = "text_truncated"
            case analysisInputTruncated = "analysis_input_truncated"
            case textLayer = "text_layer"
            case analysisMode = "analysis_mode"
            case analysisPagesNotCovered = "analysis_pages_not_covered"
        }

        init() {}

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            func int(_ key: CodingKeys) -> Int? { (try? container.decodeIfPresent(Int.self, forKey: key)) ?? nil }
            func text(_ key: CodingKeys) -> String? { (try? container.decodeIfPresent(String.self, forKey: key)) ?? nil }
            func flag(_ key: CodingKeys) -> Bool { ((try? container.decodeIfPresent(Bool.self, forKey: key)) ?? nil) ?? false }
            filename = text(.filename)
            sourceURL = text(.sourceURL)
            sizeBytes = int(.sizeBytes)
            pageCount = int(.pageCount)
            pagesRead = int(.pagesRead)
            pagesWithoutText = int(.pagesWithoutText)
            textChars = int(.textChars)
            textTruncated = flag(.textTruncated)
            analysisInputTruncated = flag(.analysisInputTruncated)
            textLayer = text(.textLayer)
            analysisMode = text(.analysisMode)
            analysisPagesNotCovered = int(.analysisPagesNotCovered) ?? 0
        }

        /// True when the PDF has text a podcast can use even without an analysis.
        var hasText: Bool { (textChars ?? 0) > 0 && textLayer != "none" }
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
        case sourceType = "source_type"
        case document
        case videoID = "video_id"
        case thumbnailURL = "thumbnail_url"
        case durationSeconds = "duration_seconds"
        case embeddable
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
        document = (try? container.decodeIfPresent(Document.self, forKey: .document)) ?? nil
        let type = ((try? container.decodeIfPresent(String.self, forKey: .sourceType)) ?? nil).flatMap(SourceType.init(rawValue:))
        sourceType = type ?? (document != nil ? .pdf : ((url ?? "").isYouTubeURL ? .youtube : .web))
        let video = ((try? container.decodeIfPresent(String.self, forKey: .videoID)) ?? nil)?
            .trimmingCharacters(in: .whitespaces)
        videoID = sourceType == .pdf ? nil : (video?.isEmpty == false ? video : (url ?? "").youTubeVideoID)
        let thumbnail = (try? container.decodeIfPresent(String.self, forKey: .thumbnailURL)) ?? nil
        // Only YouTube's own image servers (the contract's promise, checked again here).
        thumbnailURL = thumbnail.flatMap { URL(string: $0) }.flatMap { url in
            url.scheme == "https" && ["i.ytimg.com", "img.youtube.com"].contains(url.host() ?? "") ? url : nil
        }
        let duration = (try? container.decodeIfPresent(Double.self, forKey: .durationSeconds)) ?? nil
        durationSeconds = duration.flatMap { $0.isFinite && $0 > 0 ? Int($0) : nil }
        embeddable = (try? container.decodeIfPresent(Bool.self, forKey: .embeddable)) ?? nil
    }

    /// Text of the error, or a generic one if the server didn't say.
    var errorReason: String {
        analysisError.flatMap { $0.isEmpty ? nil : $0 } ?? L("unknown error")
    }

    var isPDF: Bool { sourceType == .pdf }

    /// A YouTube video that can be watched (in the app, or in YouTube when embedding isn't allowed).
    var isVideo: Bool { !isPDF && videoID != nil }

    /// https://www.youtube.com/watch?v=<id>&t=<s>s, to open the video in YouTube.
    func youTubeURL(at seconds: Int = 0) -> URL? {
        guard let videoID else { return url.flatMap(URL.init(string:)) }
        var components = URLComponents(string: "https://www.youtube.com/watch")
        components?.queryItems = [URLQueryItem(name: "v", value: videoID)]
            + (seconds > 0 ? [URLQueryItem(name: "t", value: "\(seconds)s")] : [])
        return components?.url
    }

    /// The title, else the PDF's file name, else the address.
    var displayName: String {
        if let title, !title.isEmpty { return title }
        if isPDF, let name = document?.filename, !name.isEmpty { return name }
        return url ?? ""
    }

    /// Same rule as the server (pdf-api-contract §6): an analysis, or for a PDF its extracted text.
    var canFeedPodcast: Bool {
        analysisStatus == .done
            || (analysis.map { !$0.sections.isEmpty } ?? false)
            || (isPDF && document?.hasText == true)
    }
}

/// "2 videos", "1 document", "2 videos and 1 document" (links that aren't PDFs count as videos).
nonisolated enum SourceText {
    static func items(videos: Int, documents: Int) -> String {
        let videoText = videos == 1 ? L("1 video") : L("\(videos) videos")
        let documentText = documents == 1 ? L("1 document") : L("\(documents) documents")
        if documents == 0 { return videoText }
        if videos == 0 { return documentText }
        return L("\(videoText) and \(documentText)")
    }

    static func items(_ links: [SavedLink]) -> String {
        let documents = links.filter(\.isPDF).count
        return items(videos: links.count - documents, documents: documents)
    }

    /// "2 videos ticked.", "1 document ticked.", "1 video and 1 document ticked."
    static func ticked(videos: Int, documents: Int) -> String {
        if documents == 0 { return videos == 1 ? L("1 video ticked.") : L("\(videos) videos ticked.") }
        if videos == 0 { return documents == 1 ? L("1 document ticked.") : L("\(documents) documents ticked.") }
        return L("\(items(videos: videos, documents: documents)) ticked.")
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

/// Unlisted share link returned by POST /api/links/{id}/share.
nonisolated struct SharedBriefInfo: Decodable, Sendable, Equatable {
    let slug: String
    let path: String
    let createdAt: String?

    enum CodingKeys: String, CodingKey {
        case slug, path
        case createdAt = "created_at"
    }
}

/// Private Podcast RSS feed configuration from /api/podcasts/rss-config.
nonisolated struct RssConfig: Decodable, Sendable, Equatable {
    let enabled: Bool
    let feedURL: String?

    enum CodingKeys: String, CodingKey {
        case enabled
        case feedURL = "feed_url"
    }
}

/// The signed-in user, from GET /api/me.
nonisolated struct Me: Decodable, Sendable, Equatable {
    let id: String
    let email: String
    let name: String?
    let image: String?
    let language: AppLanguage
    let isAdmin: Bool
    let role: String
    let isOwner: Bool
    let canSeeCosts: Bool
    /// nil means unlimited (admins).
    let dailyLimit: Int?
    let analysesToday: Int

    /// Compact role / plan label shown next to the user profile ("Owner", "Admin", or "Free").
    var planLabel: String {
        if isOwner || role == "owner" { return "Owner" }
        if isAdmin || role == "admin" { return "Admin" }
        return "Free"
    }

    enum CodingKeys: String, CodingKey {
        case id, email, name, image, language, role
        case isAdmin = "is_admin"
        case isOwner = "is_owner"
        case canSeeCosts = "can_see_costs"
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
        isOwner = (try? container.decodeIfPresent(Bool.self, forKey: .isOwner)) ?? false
        role = (try? container.decodeIfPresent(String.self, forKey: .role)) ?? (isOwner ? "owner" : (isAdmin ? "admin" : "user"))
        canSeeCosts = (try? container.decodeIfPresent(Bool.self, forKey: .canSeeCosts)) ?? isOwner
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

    /// The 11-character video id of a YouTube address (for older servers without `video_id`).
    nonisolated var youTubeVideoID: String? {
        let pattern = #"^https?://(?:(?:www\.|m\.|music\.)?youtube\.com/(?:watch\?(?:.*&)?v=|shorts/|live/|embed/)|youtu\.be/)([\w-]{11})"#
        let text = trimmingCharacters(in: .whitespacesAndNewlines)
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let range = Range(match.range(at: 1), in: text) else { return nil }
        return String(text[range])
    }
}
