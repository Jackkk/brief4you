import Foundation

/// Talks to the backend. Every /api call sends the Google sign-in token (Authorization: Bearer …).
nonisolated enum LinksAPI {
    enum APIError: LocalizedError, Equatable {
        /// Nobody is signed in and there is no API key to fall back to.
        case signedOut
        case badBaseURL
        /// 401: the token is missing, expired or revoked.
        case unauthorized
        /// 403, with the server's explanation.
        case forbidden(String?)
        case notFound(String?)
        /// 400 / 422, with the server's explanation.
        case invalidInput(String?)
        /// 409, e.g. a project with this name already exists.
        case conflict(String?)
        case server(status: Int, detail: String?)
        /// 409 confirmation_required: the server needs the user's OK first (e.g. a retry that may be billed again).
        case needsConfirmation(String?)

        var errorDescription: String? {
            switch self {
            case .signedOut:
                L("Open Brief4you to sign in.")
            case .badBaseURL:
                L("The server address in Config.swift isn't valid. It should look like https://my-app.onrender.com")
            case .unauthorized:
                L("Your session has expired. Please sign in again in Brief4you.")
            case .forbidden(let detail):
                detail ?? L("You aren't allowed to do this.")
            case .notFound:
                L("This link or project no longer exists. Refresh and try again.")
            case .invalidInput(let detail):
                detail ?? L("The server says this isn't a valid URL.")
            case .conflict(let detail):
                detail ?? L("A project with this name already exists.")
            case .server(let status, let detail):
                detail ?? L("The server returned an error (\(status)). Try again in a moment.")
            case .needsConfirmation(let detail):
                detail ?? L("Please confirm first.")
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

    /// Permanently deletes the signed-in user's account and private data (Apple Guideline 5.1.1(v)).
    static func deleteAccount() async throws {
        _ = try await send("DELETE", "/api/me")
    }

    // MARK: - Links

    static func links() async throws -> [SavedLink] {
        try decode(await send("GET", "/api/links"))
    }

    static func link(id: String) async throws -> SavedLink {
        try decode(await send("GET", "/api/links/\(escaped(id))"))
    }

    /// Saves the link. For a YouTube video the server also fetches the transcript and
    /// analyzes it before answering, unless `analyzeInBackground` is true (in which case
    /// the server saves immediately and runs the AI analysis in a background task).
    /// `projectIDs` are added to the link's projects (never removing any), also when the
    /// video was already saved.
    static func save(
        _ url: String,
        title: String? = nil,
        projectIDs: [String] = [],
        analyzeInBackground: Bool = false
    ) async throws -> SaveResult {
        struct Body: Encodable, Sendable {
            let url: String
            let title: String?
            let project_ids: [JSONID]?
            let analyze_in_background: Bool?
        }
        let body = Body(
            url: url,
            title: title.flatMap { $0.isEmpty ? nil : $0 },
            project_ids: projectIDs.isEmpty ? nil : JSONID.list(projectIDs),
            analyze_in_background: analyzeInBackground ? true : nil
        )
        let (data, status) = try await send("POST", "/api/links", body: body)
        return SaveResult(link: try? JSONDecoder().decode(SavedLink.self, from: data), isNew: status != 200)
    }

    /// Runs the video analysis again (normal users: only after an error).
    static func analyze(id: String) async throws -> SavedLink? {
        let (data, _) = try await send("POST", "/api/links/\(escaped(id))/analyze")
        return try? JSONDecoder().decode(SavedLink.self, from: data)
    }

    /// Translates an existing brief into `language` (returns cached brief instantly when available).
    static func translateLink(id: String, language: String) async throws -> SavedLink {
        try decode(await send("POST", "/api/links/\(escaped(id))/translate", body: ["language": language]))
    }

    /// Removes the link from your library only.
    static func deleteLink(id: String) async throws {
        _ = try await send("DELETE", "/api/links/\(escaped(id))")
    }

    /// Replaces the link's set of projects (an empty list removes it from all of them).
    static func setProjects(linkID: String, projectIDs: [String]) async throws -> SavedLink {
        try decode(await send("PUT", "/api/links/\(escaped(linkID))/projects", body: ["project_ids": JSONID.list(projectIDs)]))
    }

    /// Adds the link to these projects in one atomic call, keeping its other projects and never re-running
    /// its analysis. An unknown project fails with notFound and changes nothing.
    /// A 409 means a concurrent change on the server; the call is idempotent, so it is retried once.
    static func addProjects(linkID: String, projectIDs: [String]) async throws -> SavedLink {
        let path = "/api/links/\(escaped(linkID))/projects"
        let body = ["project_ids": JSONID.list(projectIDs)]
        do {
            return try decode(await send("POST", path, body: body))
        } catch APIError.conflict {
            return try decode(await send("POST", path, body: body))
        }
    }

    // MARK: - Projects

    static func projects() async throws -> [Project] {
        try decode(await send("GET", "/api/projects"))
    }

    static func project(id: String) async throws -> Project {
        try decode(await send("GET", "/api/projects/\(escaped(id))"))
    }

    static func createProject(name: String) async throws -> Project {
        try decode(await send("POST", "/api/projects", body: ["name": name]))
    }

    static func renameProject(id: String, name: String) async throws -> Project {
        try decode(await send("PUT", "/api/projects/\(escaped(id))", body: ["name": name]))
    }

    static func updateProjectLanguage(id: String, name: String, language: String) async throws -> Project {
        try decode(await send("PUT", "/api/projects/\(escaped(id))", body: ["name": name, "language": language]))
    }

    /// Deletes the project only: its videos stay in the library.
    static func deleteProject(id: String) async throws {
        _ = try await send("DELETE", "/api/projects/\(escaped(id))")
    }

    /// Adds links to the project (links already in it are ignored).
    static func addLinks(_ linkIDs: [String], toProject id: String) async throws -> Project {
        try decode(await send("POST", "/api/projects/\(escaped(id))/links", body: ["link_ids": JSONID.list(linkIDs)]))
    }

    /// Takes the link out of the project; it stays in the library.
    static func removeLink(_ linkID: String, fromProject id: String) async throws {
        _ = try await send("DELETE", "/api/projects/\(escaped(id))/links/\(escaped(linkID))")
    }

    /// Writes (or rewrites) the combined summary from the videos' analyses. Takes a few seconds.
    static func generateSummary(projectID id: String) async throws -> Project {
        try decode(await send("POST", "/api/projects/\(escaped(id))/summary"))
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

    // MARK: - Shareable Briefs

    /// Creates (or returns existing) unlisted read-only share link for a video or web brief.
    static func shareBrief(linkID id: String) async throws -> SharedBriefInfo {
        try decode(await send("POST", "/api/links/\(escaped(id))/share"))
    }

    /// Revokes the unlisted share link for a video or web brief.
    static func unshareBrief(linkID id: String) async throws {
        _ = try await send("DELETE", "/api/links/\(escaped(id))/share")
    }

    // MARK: - Private Podcast RSS Feed

    static func rssConfig() async throws -> RssConfig {
        try decode(await send("GET", "/api/podcasts/rss-config"))
    }

    /// Enables or rotates the user's private Podcast RSS feed URL.
    static func rotateRssConfig() async throws -> RssConfig {
        try decode(await send("POST", "/api/podcasts/rss-config"))
    }

    /// Revokes the user's private Podcast RSS feed URL.
    static func disableRssConfig() async throws {
        _ = try await send("DELETE", "/api/podcasts/rss-config")
    }

    // MARK: - Podcast Queue ("Podcasts to be created")

    static func podcastQueue() async throws -> PodcastQueue {
        try decode(await send("GET", "/api/podcast-queue"))
    }

    static func addToPodcastQueue(linkIDs: [String]) async throws -> PodcastQueue {
        try decode(await send("POST", "/api/podcast-queue", body: ["link_ids": JSONID.list(linkIDs)]))
    }

    static func removeFromPodcastQueue(linkID: String) async throws -> PodcastQueue {
        try decode(await send("DELETE", "/api/podcast-queue/\(escaped(linkID))"))
    }

    static func clearPodcastQueue() async throws {
        _ = try await send("DELETE", "/api/podcast-queue")
    }

    // MARK: - Configurable UI Texts (Admin-editable EN/FR)

    struct ExtensionTexts: Decodable, Sendable {
        let aboutPitchText: [String: String]?

        enum CodingKeys: String, CodingKey {
            case aboutPitchText = "about_pitch_text"
        }
    }

    static func extensionSettings() async throws -> ExtensionTexts {
        try decode(await send("GET", "/api/extension-settings"))
    }

    // MARK: - RSS Feed Reader, Podcast Schedules & Messages

    struct FeedCreateBody: Encodable, Sendable {
        let url: String
        var title: String?
        var project_ids: [Int]?
        var priority_weight: Int = 2
    }

    struct FeedUpdateBody: Encodable, Sendable {
        var title: String?
        var enabled: Bool?
        var priority_weight: Int?
        var project_ids: [Int]?
    }

    struct PollResult: Decodable, Sendable {
        let new_posts: Int
    }

    struct ScheduleRunResult: Decodable, Sendable {
        let created_podcast_ids: [Int]
        let skipped_reason: String?
    }

    static func discoverFeeds(url: String) async throws -> [RssDiscoveredFeed] {
        try decode(await send("POST", "/api/rss/discover", body: ["url": url]))
    }

    static func rssFeeds(projectID: String? = nil) async throws -> [RssFeed] {
        if let projectID, let pid = Int(projectID) {
            return try decode(await send("GET", "/api/rss/feeds?project_id=\(pid)"))
        }
        return try decode(await send("GET", "/api/rss/feeds"))
    }

    static func createRssFeed(url: String, title: String? = nil, projectIDs: [String] = [], priorityWeight: Int = 2) async throws -> RssFeed {
        let pids = projectIDs.compactMap(Int.init)
        return try decode(await send("POST", "/api/rss/feeds", body: FeedCreateBody(
            url: url, title: title, project_ids: pids, priority_weight: priorityWeight
        )))
    }

    static func updateRssFeed(id: Int, title: String? = nil, enabled: Bool? = nil, priorityWeight: Int? = nil, projectIDs: [String]? = nil) async throws -> RssFeed {
        let pids = projectIDs?.compactMap(Int.init)
        return try decode(await send("PATCH", "/api/rss/feeds/\(id)", body: FeedUpdateBody(
            title: title, enabled: enabled, priority_weight: priorityWeight, project_ids: pids
        )))
    }

    static func deleteRssFeed(id: Int) async throws {
        _ = try await send("DELETE", "/api/rss/feeds/\(id)")
    }

    static func pollAllRssFeeds() async throws -> PollResult {
        try decode(await send("POST", "/api/rss/feeds/poll"))
    }

    static func pollRssFeed(id: Int) async throws -> PollResult {
        try decode(await send("POST", "/api/rss/feeds/\(id)/poll"))
    }

    static func rssPosts(feedID: Int? = nil, limit: Int = 150) async throws -> [RssPostHeader] {
        var path = "/api/rss/posts?limit=\(limit)"
        if let feedID { path += "&feed_id=\(feedID)" }
        return try decode(await send("GET", path))
    }

    static func rssPost(id: Int) async throws -> RssPostDetail {
        try decode(await send("GET", "/api/rss/posts/\(id)"))
    }

    static func summarizeRssPost(id: Int) async throws -> RssPostDetail {
        try decode(await send("POST", "/api/rss/posts/\(id)/summarize"))
    }

    static func podcastSchedules() async throws -> [PodcastScheduleConfig] {
        try decode(await send("GET", "/api/podcast-schedules"))
    }

    static func createPodcastSchedule(_ config: PodcastScheduleConfig) async throws -> PodcastScheduleConfig {
        try decode(await send("POST", "/api/podcast-schedules", body: config))
    }

    static func updatePodcastSchedule(id: Int, _ config: PodcastScheduleConfig) async throws -> PodcastScheduleConfig {
        try decode(await send("PUT", "/api/podcast-schedules/\(id)", body: config))
    }

    static func deletePodcastSchedule(id: Int) async throws {
        _ = try await send("DELETE", "/api/podcast-schedules/\(id)")
    }

    static func runPodcastScheduleNow(id: Int) async throws -> ScheduleRunResult {
        try decode(await send("POST", "/api/podcast-schedules/\(id)/run-now"))
    }

    static func podcastSchedule() async throws -> PodcastScheduleConfig {
        try decode(await send("GET", "/api/podcast-schedule"))
    }

    static func savePodcastSchedule(_ config: PodcastScheduleConfig) async throws -> PodcastScheduleConfig {
        try decode(await send("PUT", "/api/podcast-schedule", body: config))
    }

    static func deletePodcastSchedule() async throws {
        _ = try await send("DELETE", "/api/podcast-schedule")
    }

    static func runPodcastScheduleNow() async throws -> ScheduleRunResult {
        try decode(await send("POST", "/api/podcast-schedule/run-now"))
    }

    // MARK: Per-document Chat

    static func chatHistory(linkID: String) async throws -> ChatHistory {
        try decode(await send("GET", "/api/links/\(linkID)/chat"))
    }

    static func sendChatMessage(linkID: String, message: String) async throws -> ChatHistory {
        try decode(await send("POST", "/api/links/\(linkID)/chat", body: ["message": message]))
    }

    static func clearChat(linkID: String) async throws {
        _ = try await send("DELETE", "/api/links/\(linkID)/chat")
    }

    static func messages() async throws -> MessagesInbox {
        try decode(await send("GET", "/api/messages"))
    }

    static func markMessageRead(id: Int) async throws {
        _ = try await send("POST", "/api/messages/\(id)/read")
    }

    static func markAllMessagesRead() async throws {
        _ = try await send("POST", "/api/messages/read-all")
    }

    static func deleteMessage(id: Int) async throws {
        _ = try await send("DELETE", "/api/messages/\(id)")
    }

    // MARK: - Plumbing

    static let session: URLSession = {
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

    /// True if a signed-in Google session token is stored.
    static var hasCredentials: Bool {
        TokenStore.token != nil
    }

    static func escaped(_ id: String) -> String {
        id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? id
    }

    static func send(
        _ method: String,
        _ path: String,
        body: (any Encodable & Sendable)? = nil,
        authenticated: Bool = true
    ) async throws -> (Data, Int) {
        let request = try makeRequest(method, path, body: body, authenticated: authenticated)
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        try check(http, data: data)
        return (data, http.statusCode)
    }

    /// A request to the server with the sign-in token and the profile language.
    static func makeRequest(
        _ method: String,
        _ path: String,
        body: (any Encodable & Sendable)? = nil,
        authenticated: Bool = true
    ) throws -> URLRequest {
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
            } else {
                throw APIError.signedOut
            }
        }
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONEncoder().encode(body)
        }
        return request
    }

    /// Turns an error status into an APIError (with the server's explanation, if any).
    static func check(_ response: HTTPURLResponse, data: Data?) throws {
        let status = response.statusCode
        let detail = data.flatMap(serverDetail)
        switch status {
        case 200...299:
            return
        case 401:
            throw APIError.unauthorized
        case 403:
            throw APIError.forbidden(detail)
        case 404:
            throw APIError.notFound(detail)
        case 409 where data.flatMap(serverCode) == "confirmation_required":
            throw APIError.needsConfirmation(detail)
        case 409:
            throw APIError.conflict(detail)
        case 400, 422:
            throw APIError.invalidInput(detail)
        default:
            throw APIError.server(status: status, detail: detail)
        }
    }

    static func decode<T: Decodable>(_ response: (Data, Int)) throws -> T {
        try JSONDecoder().decode(T.self, from: response.0)
    }

    /// The machine-readable reason of an error, e.g. {"detail": "…", "code": "budget_exhausted"}.
    static func serverCode(_ data: Data) -> String? {
        (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["code"] as? String
    }

    /// FastAPI errors: {"detail": "text"} or {"detail": [{"msg": "text"}, …]}.
    static func timeReclaimed() async throws -> ServerTimeReclaimedResponse {
        let (data, _) = try await send("GET", "/api/stats/time-reclaimed")
        return try JSONDecoder().decode(ServerTimeReclaimedResponse.self, from: data)
    }

    static func serverDetail(_ data: Data) -> String? {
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
