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
        let language: String?
        let sections: [Section]

        enum CodingKeys: String, CodingKey {
            case model
            case generatedAt = "generated_at"
            case language
            case sections
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            model = try? container.decodeIfPresent(String.self, forKey: .model)
            generatedAt = ServerDate.parse(try? container.decodeIfPresent(String.self, forKey: .generatedAt))
            language = try? container.decodeIfPresent(String.self, forKey: .language)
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
    var name: String
    var language: String?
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
        case id, name, language, summary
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
        language = try? container.decodeIfPresent(String.self, forKey: .language)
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

/// GET/POST/DELETE /api/podcast-queue: items queued for the next podcast ("Podcasts to be created").
nonisolated struct PodcastQueue: Decodable, Sendable {
    struct Item: Decodable, Sendable, Identifiable {
        var id: String { linkID }
        let linkID: String
        let addedAt: Date?
        let link: SavedLink

        enum CodingKeys: String, CodingKey {
            case link
            case linkID = "link_id"
            case addedAt = "added_at"
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            link = try c.decode(SavedLink.self, forKey: .link)
            linkID = ServerID.single(c, .linkID) ?? link.id
            addedAt = ServerDate.parse(try? c.decodeIfPresent(String.self, forKey: .addedAt))
        }
    }

    let linkIDs: [String]
    let items: [Item]
    let maxItems: Int

    enum CodingKeys: String, CodingKey {
        case items
        case linkIDs = "link_ids"
        case maxItems = "max_items"
    }

    init(linkIDs: [String] = [], items: [Item] = [], maxItems: Int = 20) {
        self.linkIDs = linkIDs
        self.items = items
        self.maxItems = maxItems
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        linkIDs = ServerID.list(c, .linkIDs)
        items = (try? c.decodeIfPresent([Item].self, forKey: .items)) ?? []
        maxItems = (try? c.decodeIfPresent(Int.self, forKey: .maxItems)) ?? 20
    }
}

// MARK: - RSS Reader, Podcast Schedules & User Inbox Messages

nonisolated struct RssDailyCount: Decodable, Sendable, Equatable, Identifiable {
    var id: String { date }
    let date: String
    let collected: Int
    let published: Int
    let count: Int
}

nonisolated struct RssFeed: Decodable, Sendable, Equatable, Identifiable {
    let id: Int
    let feedURL: String
    let siteURL: String?
    let title: String
    let kind: String // "rss" | "youtube"
    let enabled: Bool
    let priorityWeight: Int
    let projectIDs: [String]
    let postCount: Int
    let weekTotal: Int
    let weekCollected: Int
    let dailyCounts: [RssDailyCount]
    let lastCheckedAt: Date?
    let lastError: String?

    enum CodingKeys: String, CodingKey {
        case id, title, kind, enabled
        case feedURL = "feed_url"
        case siteURL = "site_url"
        case priorityWeight = "priority_weight"
        case projectIDs = "project_ids"
        case postCount = "post_count"
        case weekTotal = "week_total"
        case weekCollected = "week_collected"
        case dailyCounts = "daily_counts"
        case lastCheckedAt = "last_checked_at"
        case lastError = "last_error"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int.self, forKey: .id)
        feedURL = (try? c.decode(String.self, forKey: .feedURL)) ?? ""
        siteURL = try? c.decodeIfPresent(String.self, forKey: .siteURL)
        title = (try? c.decode(String.self, forKey: .title)) ?? "RSS"
        kind = (try? c.decode(String.self, forKey: .kind)) ?? "rss"
        enabled = (try? c.decode(Bool.self, forKey: .enabled)) ?? true
        priorityWeight = (try? c.decode(Int.self, forKey: .priorityWeight)) ?? 2
        let rawPIDs = (try? c.decode([Int].self, forKey: .projectIDs)) ?? []
        projectIDs = rawPIDs.map(String.init)
        postCount = (try? c.decode(Int.self, forKey: .postCount)) ?? 0
        weekTotal = (try? c.decode(Int.self, forKey: .weekTotal)) ?? 0
        weekCollected = (try? c.decode(Int.self, forKey: .weekCollected)) ?? 0
        dailyCounts = (try? c.decode([RssDailyCount].self, forKey: .dailyCounts)) ?? []
        lastCheckedAt = ServerDate.parse(try? c.decodeIfPresent(String.self, forKey: .lastCheckedAt))
        lastError = try? c.decodeIfPresent(String.self, forKey: .lastError)
    }
}

nonisolated struct RssDiscoveredFeed: Decodable, Sendable, Equatable {
    let feedURL: String
    let siteURL: String?
    let title: String
    let kind: String
    let recentItems: Int
    let weekTotal: Int

    enum CodingKeys: String, CodingKey {
        case title, kind
        case feedURL = "feed_url"
        case siteURL = "site_url"
        case recentItems = "recent_items"
        case weekTotal = "week_total"
    }
}

nonisolated struct RssPostHeader: Decodable, Sendable, Equatable, Identifiable {
    let id: Int
    let feedID: Int
    let feedTitle: String
    let feedKind: String
    let siteURL: String?
    let projectIDs: [String]
    let url: String
    let title: String
    let videoID: String?
    let publishedAt: Date?
    let summaryExcerpt: String?
    let wordCount: Int
    let analysisStatus: String

    enum CodingKeys: String, CodingKey {
        case id, url, title
        case feedID = "feed_id"
        case feedTitle = "feed_title"
        case feedKind = "feed_kind"
        case siteURL = "site_url"
        case projectIDs = "project_ids"
        case videoID = "video_id"
        case publishedAt = "published_at"
        case summaryExcerpt = "summary_excerpt"
        case wordCount = "word_count"
        case analysisStatus = "analysis_status"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int.self, forKey: .id)
        feedID = (try? c.decode(Int.self, forKey: .feedID)) ?? 0
        feedTitle = (try? c.decode(String.self, forKey: .feedTitle)) ?? "RSS"
        feedKind = (try? c.decode(String.self, forKey: .feedKind)) ?? "rss"
        siteURL = try? c.decodeIfPresent(String.self, forKey: .siteURL)
        let rawPIDs = (try? c.decode([Int].self, forKey: .projectIDs)) ?? []
        projectIDs = rawPIDs.map(String.init)
        url = (try? c.decode(String.self, forKey: .url)) ?? ""
        title = (try? c.decode(String.self, forKey: .title)) ?? ""
        videoID = try? c.decodeIfPresent(String.self, forKey: .videoID)
        publishedAt = ServerDate.parse(try? c.decodeIfPresent(String.self, forKey: .publishedAt))
        summaryExcerpt = try? c.decodeIfPresent(String.self, forKey: .summaryExcerpt)
        wordCount = (try? c.decode(Int.self, forKey: .wordCount)) ?? 0
        analysisStatus = (try? c.decode(String.self, forKey: .analysisStatus)) ?? "none"
    }
}

nonisolated struct RssPostDetail: Decodable, Sendable, Identifiable {
    let id: Int
    let feedTitle: String
    let feedKind: String
    let url: String
    let title: String
    let videoID: String?
    let publishedAt: Date?
    let contentText: String
    let analysisStatus: String
    let analysisError: String?
    let analysis: SavedLink.Analysis?

    enum CodingKeys: String, CodingKey {
        case id, url, title, analysis
        case feedTitle = "feed_title"
        case feedKind = "feed_kind"
        case videoID = "video_id"
        case publishedAt = "published_at"
        case contentText = "content_text"
        case analysisStatus = "analysis_status"
        case analysisError = "analysis_error"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int.self, forKey: .id)
        feedTitle = (try? c.decode(String.self, forKey: .feedTitle)) ?? "RSS"
        feedKind = (try? c.decode(String.self, forKey: .feedKind)) ?? "rss"
        url = (try? c.decode(String.self, forKey: .url)) ?? ""
        title = (try? c.decode(String.self, forKey: .title)) ?? ""
        videoID = try? c.decodeIfPresent(String.self, forKey: .videoID)
        publishedAt = ServerDate.parse(try? c.decodeIfPresent(String.self, forKey: .publishedAt))
        contentText = (try? c.decode(String.self, forKey: .contentText)) ?? ""
        analysisStatus = (try? c.decode(String.self, forKey: .analysisStatus)) ?? "none"
        analysisError = try? c.decodeIfPresent(String.self, forKey: .analysisError)
        analysis = try? c.decodeIfPresent(SavedLink.Analysis.self, forKey: .analysis)
    }
}

nonisolated struct PodcastScheduleConfig: Codable, Sendable, Equatable {
    var id: Int?
    var name: String
    var exists: Bool?
    var enabled: Bool
    var planAllowed: Bool
    var timezone: String
    var times: [String]
    var groupingMode: String // "global" | "per_project"
    var dayMode: String // "same_every_day" | "per_day"
    var activeDays: [Int]
    var projectIDs: [Int]
    var feedIDs: [Int]
    var dayProjects: [String: [Int]]
    var provider: String
    var style: String
    var durationMinutes: Int
    var language: String?
    var priorityPrompt: String
    var minPostWords: Int
    var maxPostsPerEpisode: Int
    var lastRunAt: Date?

    enum CodingKeys: String, CodingKey {
        case id, name, exists, enabled, timezone, times, provider, style, language
        case planAllowed = "plan_allowed"
        case groupingMode = "grouping_mode"
        case dayMode = "day_mode"
        case activeDays = "active_days"
        case projectIDs = "project_ids"
        case feedIDs = "feed_ids"
        case dayProjects = "day_projects"
        case durationMinutes = "duration_minutes"
        case priorityPrompt = "priority_prompt"
        case minPostWords = "min_post_words"
        case maxPostsPerEpisode = "max_posts_per_episode"
        case lastRunAt = "last_run_at"
    }

    init(
        id: Int? = nil,
        name: String = "",
        exists: Bool? = false,
        enabled: Bool = true,
        planAllowed: Bool = true,
        timezone: String = TimeZone.current.identifier,
        times: [String] = ["07:30"],
        groupingMode: String = "global",
        dayMode: String = "same_every_day",
        activeDays: [Int] = [0, 1, 2, 3, 4, 5, 6],
        projectIDs: [Int] = [],
        feedIDs: [Int] = [],
        dayProjects: [String: [Int]] = [:],
        provider: String = "google",
        style: String = "two_hosts",
        durationMinutes: Int = 10,
        language: String? = nil,
        priorityPrompt: String = "",
        minPostWords: Int = 80,
        maxPostsPerEpisode: Int = 8,
        lastRunAt: Date? = nil
    ) {
        self.id = id
        self.name = name
        self.exists = exists
        self.enabled = enabled
        self.planAllowed = planAllowed
        self.timezone = timezone
        self.times = times
        self.groupingMode = groupingMode
        self.dayMode = dayMode
        self.activeDays = activeDays
        self.projectIDs = projectIDs
        self.feedIDs = feedIDs
        self.dayProjects = dayProjects
        self.provider = provider
        self.style = style
        self.durationMinutes = durationMinutes
        self.language = language
        self.priorityPrompt = priorityPrompt
        self.minPostWords = minPostWords
        self.maxPostsPerEpisode = maxPostsPerEpisode
        self.lastRunAt = lastRunAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(Int.self, forKey: .id)
        name = (try? c.decode(String.self, forKey: .name)) ?? ""
        exists = try c.decodeIfPresent(Bool.self, forKey: .exists)
        enabled = (try? c.decode(Bool.self, forKey: .enabled)) ?? false
        planAllowed = (try? c.decode(Bool.self, forKey: .planAllowed)) ?? true
        timezone = (try? c.decode(String.self, forKey: .timezone)) ?? "UTC"
        times = (try? c.decode([String].self, forKey: .times)) ?? ["07:30"]
        groupingMode = (try? c.decode(String.self, forKey: .groupingMode)) ?? "global"
        dayMode = (try? c.decode(String.self, forKey: .dayMode)) ?? "same_every_day"
        activeDays = (try? c.decode([Int].self, forKey: .activeDays)) ?? [0, 1, 2, 3, 4, 5, 6]
        projectIDs = (try? c.decode([Int].self, forKey: .projectIDs)) ?? []
        feedIDs = (try? c.decode([Int].self, forKey: .feedIDs)) ?? []
        dayProjects = (try? c.decode([String: [Int]].self, forKey: .dayProjects)) ?? [:]
        provider = (try? c.decode(String.self, forKey: .provider)) ?? "google"
        style = (try? c.decode(String.self, forKey: .style)) ?? "two_hosts"
        durationMinutes = (try? c.decode(Int.self, forKey: .durationMinutes)) ?? 10
        language = try c.decodeIfPresent(String.self, forKey: .language)
        priorityPrompt = (try? c.decode(String.self, forKey: .priorityPrompt)) ?? ""
        minPostWords = (try? c.decode(Int.self, forKey: .minPostWords)) ?? 80
        maxPostsPerEpisode = (try? c.decode(Int.self, forKey: .maxPostsPerEpisode)) ?? 8
        lastRunAt = try? c.decodeIfPresent(Date.self, forKey: .lastRunAt)
    }
}

nonisolated struct UserMessage: Decodable, Sendable, Equatable, Identifiable {
    let id: Int
    let kind: String
    let title: String
    let body: String
    let actionTarget: String?
    let isRead: Bool
    let createdAt: Date?

    enum CodingKeys: String, CodingKey {
        case id, kind, title, body
        case actionTarget = "action_target"
        case isRead = "is_read"
        case createdAt = "created_at"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int.self, forKey: .id)
        kind = (try? c.decode(String.self, forKey: .kind)) ?? "system"
        title = (try? c.decode(String.self, forKey: .title)) ?? ""
        body = (try? c.decode(String.self, forKey: .body)) ?? ""
        actionTarget = try? c.decodeIfPresent(String.self, forKey: .actionTarget)
        isRead = (try? c.decode(Bool.self, forKey: .isRead)) ?? false
        createdAt = ServerDate.parse(try? c.decodeIfPresent(String.self, forKey: .createdAt))
    }
}

nonisolated struct MessagesInbox: Decodable, Sendable, Equatable {
    let unreadCount: Int
    let messages: [UserMessage]

    enum CodingKeys: String, CodingKey {
        case messages
        case unreadCount = "unread_count"
    }
}

// MARK: - Per-Document AI Chat

nonisolated struct ChatMessage: Decodable, Sendable, Equatable, Identifiable {
    let id: Int
    let role: String // "user" | "assistant"
    let content: String
    let model: String?
    let createdAt: Date?

    enum CodingKeys: String, CodingKey {
        case id, role, content, model
        case createdAt = "created_at"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int.self, forKey: .id)
        role = (try? c.decode(String.self, forKey: .role)) ?? "assistant"
        content = (try? c.decode(String.self, forKey: .content)) ?? ""
        model = try? c.decodeIfPresent(String.self, forKey: .model)
        createdAt = ServerDate.parse(try? c.decodeIfPresent(String.self, forKey: .createdAt))
    }
}

nonisolated struct ChatHistory: Decodable, Sendable, Equatable {
    let model: String
    let messages: [ChatMessage]
}

/// The signed-in user, from GET /api/me.
nonisolated struct Me: Decodable, Sendable, Equatable {
    let id: String
    let email: String
    let name: String?
    let image: String?
    let language: AppLanguage
    let preferredLanguages: [String]
    let isAdmin: Bool
    let role: String
    let isOwner: Bool
    let canSeeCosts: Bool
    /// nil means unlimited (admins).
    let dailyLimit: Int?
    let analysesToday: Int
    let autoAnalyzeOnCapture: Bool?

    /// Compact role / plan label shown next to the user profile ("Owner", "Admin", or "Free").
    var planLabel: String {
        if isOwner || role == "owner" { return "Owner" }
        if isAdmin || role == "admin" { return "Admin" }
        return "Free"
    }

    enum CodingKeys: String, CodingKey {
        case id, email, name, image, language, role
        case preferredLanguages = "preferred_languages"
        case isAdmin = "is_admin"
        case isOwner = "is_owner"
        case canSeeCosts = "can_see_costs"
        case dailyLimit = "daily_limit"
        case analysesToday = "analyses_today"
        case autoAnalyzeOnCapture = "auto_analyze_on_capture"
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
        let decodedPrefs = (try? container.decodeIfPresent([String].self, forKey: .preferredLanguages)) ?? nil
        if let decodedPrefs, !decodedPrefs.isEmpty {
            preferredLanguages = decodedPrefs
        } else {
            preferredLanguages = language == .french ? ["fr", "en"] : ["en", "fr"]
        }
        isAdmin = (try? container.decodeIfPresent(Bool.self, forKey: .isAdmin)) ?? false
        isOwner = (try? container.decodeIfPresent(Bool.self, forKey: .isOwner)) ?? false
        role = (try? container.decodeIfPresent(String.self, forKey: .role)) ?? (isOwner ? "owner" : (isAdmin ? "admin" : "user"))
        canSeeCosts = (try? container.decodeIfPresent(Bool.self, forKey: .canSeeCosts)) ?? isOwner
        dailyLimit = try? container.decodeIfPresent(Int.self, forKey: .dailyLimit)
        analysesToday = (try? container.decodeIfPresent(Int.self, forKey: .analysesToday)) ?? 0
        autoAnalyzeOnCapture = try? container.decodeIfPresent(Bool.self, forKey: .autoAnalyzeOnCapture)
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

    /// True when the input points to a YouTube channel (`@handle`, `/@handle`, `/channel/UC...`, `/c/...`, `/user/...`) rather than a video.
    nonisolated var isYouTubeChannelURL: Bool {
        let trimmed = trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.range(of: #"^@[A-Za-z0-9._-]{3,30}$"#, options: .regularExpression) != nil {
            return true
        }
        guard !trimmed.isYouTubeURL, let u = URL(string: trimmed), let host = u.host?.lowercased() else { return false }
        guard host == "youtube.com" || host == "www.youtube.com" || host == "m.youtube.com" else { return false }
        let p = u.path
        if p.hasPrefix("/feeds/videos.xml") { return true }
        if p.hasPrefix("/@") && p.count > 2 { return true }
        return p.hasPrefix("/channel/") || p.hasPrefix("/c/") || p.hasPrefix("/user/")
    }
}

struct ServerTimeReclaimedWindow: Codable, Sendable {
    let window: String
    let totalSavedSeconds: Int
    let briefCount: Int
    let briefOriginalSeconds: Int
    let briefReadSeconds: Int
    let briefSavedSeconds: Int
    let podcastCount: Int
    let podcastSourceSeconds: Int
    let podcastAudioSeconds: Int
    let podcastSavedSeconds: Int
    let nextMilestoneHours: Int?
    let milestoneProgress: Double
    let reachedMilestoneHours: Int?

    enum CodingKeys: String, CodingKey {
        case window
        case totalSavedSeconds = "total_saved_seconds"
        case briefCount = "brief_count"
        case briefOriginalSeconds = "brief_original_seconds"
        case briefReadSeconds = "brief_read_seconds"
        case briefSavedSeconds = "brief_saved_seconds"
        case podcastCount = "podcast_count"
        case podcastSourceSeconds = "podcast_source_seconds"
        case podcastAudioSeconds = "podcast_audio_seconds"
        case podcastSavedSeconds = "podcast_saved_seconds"
        case nextMilestoneHours = "next_milestone_hours"
        case milestoneProgress = "milestone_progress"
        case reachedMilestoneHours = "reached_milestone_hours"
    }
}

struct ServerTimeReclaimedResponse: Codable, Sendable {
    let month: ServerTimeReclaimedWindow
    let all: ServerTimeReclaimedWindow
}
