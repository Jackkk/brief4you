import Foundation

/// The chapters of a saved video: the creator's when the video has some, otherwise made by the AI
/// from the timestamped transcript. Prepared by the server on first request, then kept.
nonisolated struct VideoChapters: Decodable, Sendable, Equatable {
    enum Status: String, Sendable {
        /// Not made yet: POST builds them.
        case none
        /// Another request is building them: ask again in a few seconds.
        case pending
        case done
        /// This video can't have chapters (no captions, too short, …).
        case unavailable
        /// The last attempt failed; `retryable` says if trying again may work.
        case error
    }

    enum Source: String, Sendable { case creator, ai }

    struct Chapter: Decodable, Sendable, Equatable, Identifiable {
        let start: Int
        let title: String
        var id: Int { start }

        enum CodingKeys: String, CodingKey {
            case start = "start_seconds"
            case title
        }

        init(start: Int, title: String) {
            self.start = start
            self.title = title
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            let seconds = (try? container.decodeIfPresent(Double.self, forKey: .start)) ?? nil
            start = max(0, Int(seconds ?? 0))
            title = ((try? container.decodeIfPresent(String.self, forKey: .title)) ?? nil)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        }
    }

    let status: Status
    let source: Source?
    let duration: Int?
    let chapters: [Chapter]
    /// Why there are no chapters (already in the profile language).
    let message: String?
    let code: String?
    let retryable: Bool

    enum CodingKeys: String, CodingKey {
        case status, source, chapters, message, code, retryable
        case duration = "video_duration_seconds"
    }

    init(status: Status, source: Source? = nil, duration: Int? = nil, chapters: [Chapter] = [],
         message: String? = nil, code: String? = nil, retryable: Bool = false) {
        self.status = status
        self.source = source
        self.duration = duration
        self.chapters = chapters
        self.message = message
        self.code = code
        self.retryable = retryable
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let state = ((try? container.decodeIfPresent(String.self, forKey: .status)) ?? nil).flatMap(Status.init(rawValue:))
        let list = ((try? container.decodeIfPresent([Chapter].self, forKey: .chapters)) ?? nil) ?? []
        // Sorted, without empty titles or two chapters at the same second.
        var seen = Set<Int>()
        let cleaned = list.filter { !$0.title.isEmpty }.sorted { $0.start < $1.start }.filter { seen.insert($0.start).inserted }
        status = state ?? (cleaned.isEmpty ? .none : .done)
        chapters = status == .done ? cleaned : []
        source = ((try? container.decodeIfPresent(String.self, forKey: .source)) ?? nil).flatMap(Source.init(rawValue:))
        duration = ((try? container.decodeIfPresent(Double.self, forKey: .duration)) ?? nil).map { Int($0) }
        let text = ((try? container.decodeIfPresent(String.self, forKey: .message)) ?? nil)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        message = text?.isEmpty == false ? text : nil
        code = (try? container.decodeIfPresent(String.self, forKey: .code)) ?? nil
        retryable = ((try? container.decodeIfPresent(Bool.self, forKey: .retryable)) ?? nil) ?? false
    }

    /// The chapter playing at this time (the last one that started).
    func current(at seconds: Double) -> Chapter? {
        chapters.last { Double($0.start) <= seconds + 0.5 }
    }

    /// Where a chapter ends: the next one's start, or the end of the video.
    func end(of chapter: Chapter) -> Int? {
        chapters.first { $0.start > chapter.start }?.start ?? duration
    }
}

/// "4:05", "1:02:09"
nonisolated enum TimeText {
    static func clock(_ seconds: Int) -> String {
        let total = max(0, seconds)
        let hours = total / 3600, minutes = (total % 3600) / 60, rest = total % 60
        return hours > 0
            ? String(format: "%d:%02d:%02d", hours, minutes, rest)
            : String(format: "%d:%02d", minutes, rest)
    }

    /// For VoiceOver: "4 minutes 5 seconds".
    static func spoken(_ seconds: Int) -> String {
        let formatter = DateComponentsFormatter()
        formatter.unitsStyle = .full
        formatter.allowedUnits = seconds >= 3600 ? [.hour, .minute, .second] : [.minute, .second]
        formatter.calendar?.locale = AppLanguage.current.locale
        return formatter.string(from: TimeInterval(max(0, seconds))) ?? clock(seconds)
    }
}

/// How the library shows its items: a plain list, a list with small previews, or a gallery of large ones.
nonisolated enum LibraryLayout: String, Sendable, CaseIterable, Codable {
    case list, thumbnails, gallery
}

/// The administrator's display defaults (GET /api/display-settings). Each person can then pick
/// another view for themselves on this iPhone.
nonisolated struct DisplaySettings: Decodable, Sendable, Equatable {
    var defaultLayout: LibraryLayout
    /// Width of the preview in the list with thumbnails, in points.
    var listThumbnailWidth: Int
    /// Smallest width of a gallery card, in points: more columns fit on wider screens.
    var galleryCardMinWidth: Int
    /// True while the administrator hasn't changed anything.
    var isDefault = true
    var updatedAt: Date?

    static let standard = DisplaySettings(defaultLayout: .thumbnails, listThumbnailWidth: 120, galleryCardMinWidth: 280)
    static let listRange = 60...200
    static let galleryRange = 160...480

    /// The three settings an administrator can change (PUT /api/display-settings).
    struct Changes: Encodable, Sendable, Equatable {
        var defaultLayout: LibraryLayout
        var listThumbnailWidth: Int
        var galleryCardMinWidth: Int

        enum CodingKeys: String, CodingKey {
            case defaultLayout = "default_library_view"
            case listThumbnailWidth = "list_thumbnail_width"
            case galleryCardMinWidth = "gallery_card_min_width"
        }
    }

    var changes: Changes {
        Changes(defaultLayout: defaultLayout, listThumbnailWidth: listThumbnailWidth, galleryCardMinWidth: galleryCardMinWidth)
    }

    enum CodingKeys: String, CodingKey {
        case defaultLayout = "default_library_view"
        case listThumbnailWidth = "list_thumbnail_width"
        case galleryCardMinWidth = "gallery_card_min_width"
        case isDefault = "is_default"
        case updatedAt = "updated_at"
    }

    init(defaultLayout: LibraryLayout, listThumbnailWidth: Int, galleryCardMinWidth: Int) {
        self.defaultLayout = defaultLayout
        self.listThumbnailWidth = listThumbnailWidth
        self.galleryCardMinWidth = galleryCardMinWidth
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let standard = Self.standard
        let layout = ((try? container.decodeIfPresent(String.self, forKey: .defaultLayout)) ?? nil).flatMap(LibraryLayout.init(rawValue:))
        defaultLayout = layout ?? standard.defaultLayout
        let list = (try? container.decodeIfPresent(Int.self, forKey: .listThumbnailWidth)) ?? nil
        listThumbnailWidth = list.map { $0.clamped(to: Self.listRange) } ?? standard.listThumbnailWidth
        let gallery = (try? container.decodeIfPresent(Int.self, forKey: .galleryCardMinWidth)) ?? nil
        galleryCardMinWidth = gallery.map { $0.clamped(to: Self.galleryRange) } ?? standard.galleryCardMinWidth
        isDefault = ((try? container.decodeIfPresent(Bool.self, forKey: .isDefault)) ?? nil) ?? true
        updatedAt = ServerDate.parse(try? container.decodeIfPresent(String.self, forKey: .updatedAt))
    }
}

extension Comparable {
    nonisolated func clamped(to range: ClosedRange<Self>) -> Self {
        min(max(self, range.lowerBound), range.upperBound)
    }
}

nonisolated extension LinksAPI {
    /// Why chapters couldn't be loaded.
    enum ChaptersError: Error, Equatable {
        /// An older server without chapters.
        case notSupported
        /// Asking again won't help: today's limit is used up (429 daily_limit), or the item isn't a video.
        case refused(String)
        /// A problem that may go away: the app offers Retry.
        case failed(String)
    }

    /// GET /api/links/{id}/chapters: what the server already has. Instant and free.
    static func chapters(linkID: String) async throws -> VideoChapters {
        try await chaptersCall("GET", linkID: linkID)
    }

    /// POST /api/links/{id}/chapters: makes them the first time (3–15 s, up to 120 s), or returns the saved ones.
    /// A `pending` answer (202) means another request is already making them.
    static func makeChapters(linkID: String) async throws -> VideoChapters {
        try await chaptersCall("POST", linkID: linkID)
    }

    private static func chaptersCall(_ method: String, linkID: String) async throws -> VideoChapters {
        let request = try makeRequest(method, "/api/links/\(escaped(linkID))/chapters")
        let data: Data
        let http: HTTPURLResponse
        do {
            let (body, response) = try await session.data(for: request)
            guard let response = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
            data = body
            http = response
        } catch {
            throw ChaptersError.failed(message(for: error))
        }
        let code = serverCode(data)
        switch http.statusCode {
        case 200...299:
            guard let chapters = try? JSONDecoder().decode(VideoChapters.self, from: data) else {
                throw ChaptersError.failed(L("The server sent chapters this app can't read."))
            }
            return chapters
        // FastAPI's own answer for an unknown address (no "code"): this server has no chapters yet.
        case 404 where code == nil, 405:
            throw ChaptersError.notSupported
        case 429:
            throw ChaptersError.refused(serverDetail(data) ?? L("You've reached today's limit of new chapters. Try again tomorrow."))
        case 409 where code == "not_a_video":
            throw ChaptersError.refused(serverDetail(data) ?? L("Only YouTube videos have chapters."))
        // 503 provider_* and 500 internal_error: the server says they can be retried.
        case 500...599:
            throw ChaptersError.failed(serverDetail(data) ?? L("The chapter service isn't available right now. Try again in a moment."))
        default:
            do {
                try check(http, data: data)
            } catch let error as APIError where error == .unauthorized {
                throw error
            } catch {
                throw ChaptersError.failed(error.localizedDescription)
            }
            throw ChaptersError.failed(L("Chapters couldn't be loaded."))
        }
    }

    /// The administrator's display defaults; the built-in ones on an older server or on failure.
    static func displaySettings() async -> DisplaySettings {
        guard let response = try? await send("GET", "/api/display-settings"),
              let settings = try? JSONDecoder().decode(DisplaySettings.self, from: response.0) else {
            return .standard
        }
        return settings
    }

    /// Admins: the saved display settings, or nil when this server doesn't have them.
    static func adminDisplaySettings() async throws -> DisplaySettings? {
        do {
            return try decode(try await send("GET", "/api/display-settings"))
        } catch APIError.notFound(let detail) where detail == nil || detail == "Not Found" {
            return nil
        }
    }

    static func saveDisplaySettings(_ changes: DisplaySettings.Changes) async throws -> DisplaySettings {
        try decode(try await send("PUT", "/api/display-settings", body: changes))
    }

    static func resetDisplaySettings() async throws -> DisplaySettings {
        try decode(try await send("DELETE", "/api/display-settings"))
    }

    // MARK: Chapter prompt (admins), same shape as the podcast prompt.

    /// nil when this server has no chapters yet.
    static func chapterPrompt() async throws -> PodcastPrompt? {
        do {
            return try decode(await send("GET", "/api/chapter-prompt"))
        } catch APIError.notFound(let detail) where detail == nil || detail == "Not Found" {
            return nil
        }
    }

    static func updateChapterPrompt(_ instruction: String) async throws -> PodcastPrompt {
        try decode(await send("PUT", "/api/chapter-prompt", body: ["instruction": instruction]))
    }

    static func resetChapterPrompt() async throws -> PodcastPrompt {
        try decode(await send("DELETE", "/api/chapter-prompt"))
    }
}
