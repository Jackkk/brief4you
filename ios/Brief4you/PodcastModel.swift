import Foundation
import Observation

/// The "Podcast" tab: the chosen project, ticked videos and options, the user's podcasts, and
/// their downloads to the iPhone.
@MainActor
@Observable
final class PodcastModel {
    private(set) var podcasts: [Podcast] = []
    private(set) var hasLoaded = false
    private(set) var isLoading = false
    /// What the server can do now (voice services set up, shared budget). nil until loaded.
    private(set) var options: PodcastOptions?
    /// Items queued via "Add to podcasts to be created" (Share extension, web, Chrome extension).
    private(set) var queue: PodcastQueue?
    /// True when the user opened the "Podcasts to be created" queue view.
    var isQueueOpen = false
    static let queueSelectionKey = "__podcast_queue__"
    /// The provider whose estimate or "Create podcast" request is being sent.
    private(set) var creatingWith: Podcast.Provider?
    /// The estimate shown before the user confirms "Create podcast".
    private(set) var pending: Pending?
    /// Podcasts whose retry is being sent.
    private(set) var retrying: Set<String> = []
    /// A retry that may be billed again, waiting for the user's OK.
    var retryToConfirm: Podcast?
    /// Download progress (0…1) of the podcasts being saved to the iPhone.
    private(set) var downloads: [String: Double] = [:]
    private(set) var downloadErrors: [String: String] = [:]
    /// Podcasts with a copy on the iPhone (kept here so the screens update when it changes).
    private(set) var savedIDs: Set<String> = []

    /// The project whose videos are shown, or nil for the list of projects.
    var openProjectID: String?
    /// The ticked videos, per project.
    var selections: [String: Set<String>] = [:]
    var style: Podcast.Style = .narrator
    var minutes = 10
    /// Speech speed multiplier (0.8, 0.9, 1.0, 1.1, 1.2), persisted across sessions.
    var speed: Double = {
        let saved = UserDefaults.standard.double(forKey: "brief4you_podcast_speed")
        return Podcast.speeds.contains(saved) ? saved : 1.0
    }() {
        didSet {
            UserDefaults.standard.set(speed, forKey: "brief4you_podcast_speed")
        }
    }
    /// Controls the on-the-fly topic podcast sheet (also triggered from the widget mic button).
    var showTopicSheet = false
    var startTopicWithVoice = false
    /// Spoken language selected for the next podcast (nil = follows the user's profile language).
    var spokenLanguage: Podcast.SpokenLanguage?
    var error: String?
    /// Problem with the last "Create podcast", shown next to the buttons.
    var createError: String?

    /// An estimate for exactly this request; it is forgotten as soon as the choices change.
    struct Pending: Equatable {
        let request: PodcastRequest
        let estimate: PodcastEstimate
    }

    /// The server makes one podcast at a time per person.
    var working: Podcast? { podcasts.first(where: \.isWorking) }

    @ObservationIgnored private var polling: Task<Void, Never>?
    /// Wait between two checks of a podcast being made.
    @ObservationIgnored var pollInterval: Duration = .seconds(4)
    /// Podcasts to play as soon as their download finishes.
    @ObservationIgnored private var playAfterDownload: Set<String> = []

    func podcasts(of projectID: String) -> [Podcast] {
        podcasts.filter { $0.projectID == projectID }
    }

    func selection(for projectID: String) -> Set<String> {
        selections[projectID] ?? []
    }

    func setSelection(_ ids: Set<String>, for projectID: String) {
        guard selections[projectID] ?? [] != ids else { return }
        selections[projectID] = ids
        choicesChanged()
    }

    /// The ticks, voices or length changed: the shown estimate no longer applies.
    func choicesChanged() {
        pending = nil
        createError = nil
    }

    func isSaved(_ podcast: Podcast) -> Bool {
        savedIDs.contains(podcast.id)
    }

    func load(_ app: AppModel, silent: Bool = false) async {
        if !silent { isLoading = true }
        defer { if !silent { isLoading = false } }
        do {
            async let list = LinksAPI.podcasts()
            async let serverOptions = try? LinksAPI.podcastOptions()
            async let serverQueue = try? LinksAPI.podcastQueue()
            podcasts = try await list
            if let loaded = await serverOptions { options = loaded }
            if let loadedQueue = await serverQueue { queue = loadedQueue }
            hasLoaded = true
            error = nil
            PodcastFiles.keepOnly(Set(podcasts.map(\.id)))
            refreshSaved()
            downloadReadyOnes(app)
            pollIfNeeded(app)
        } catch {
            let message = app.handle(error)
            if !silent { self.error = message }
        }
    }

    func effectiveLanguage(_ app: AppModel) -> Podcast.SpokenLanguage {
        spokenLanguage ?? (app.language == .french ? .french : .englishUS)
    }

    func request(_ provider: Podcast.Provider, projectID: String?, videos: [String], _ app: AppModel) -> PodcastRequest {
        PodcastRequest(
            projectID: projectID,
            linkIDs: videos,
            provider: provider,
            style: style,
            minutes: minutes,
            language: effectiveLanguage(app).rawValue,
            speed: speed
        )
    }

    func createTopicPodcast(_ request: TopicPodcastRequest, _ app: AppModel) async throws -> Podcast {
        let podcast = try await LinksAPI.createTopicPodcast(request)
        store(podcast)
        pollIfNeeded(app)
        return podcast
    }

    func request(_ provider: Podcast.Provider, project: Project, videos: [String], _ app: AppModel) -> PodcastRequest {
        request(provider, projectID: project.id, videos: videos, app)
    }

    /// First step of "Create podcast": asks the server what it would cost and whether it can be made.
    func estimate(with provider: Podcast.Provider, project: Project, videos: [String], _ app: AppModel) async {
        await estimate(with: provider, projectID: project.id, videos: videos, app)
    }

    /// First step of "Create podcast" for either a project (`projectID != nil`) or the podcast queue (`projectID == nil`).
    func estimate(with provider: Podcast.Provider, projectID: String?, videos: [String], _ app: AppModel) async {
        guard creatingWith == nil, !videos.isEmpty else { return }
        creatingWith = provider
        createError = nil
        pending = nil
        defer { creatingWith = nil }
        let request = request(provider, projectID: projectID, videos: videos, app)
        do {
            let estimate = try await LinksAPI.estimatePodcast(request)
            if let budget = estimate.budget {
                options = options.map {
                    PodcastOptions(providers: $0.providers, canGenerate: $0.canGenerate, budget: budget,
                                   speeds: $0.speeds, topicSearchGrounded: $0.topicSearchGrounded)
                }
            }
            if estimate.canGenerate {
                pending = Pending(request: request, estimate: estimate)
            } else {
                createError = estimate.message.flatMap { $0.isEmpty ? nil : $0 }
                    ?? L("The server can't make this podcast right now.")
            }
        } catch {
            createError = app.handle(error)
        }
    }

    /// Second step: the user saw the estimate and confirmed. The podcast is then made in the background
    /// and checked every few seconds.
    func confirm(_ app: AppModel) async {
        guard let pending, creatingWith == nil else { return }
        creatingWith = pending.request.provider
        createError = nil
        defer { creatingWith = nil }
        do {
            let podcast = try await LinksAPI.createPodcast(pending.request)
            store(podcast)
            self.pending = nil
            selections[pending.request.projectID ?? Self.queueSelectionKey] = []
            if let refreshedQueue = try? await LinksAPI.podcastQueue() {
                queue = refreshedQueue
            }
            pollIfNeeded(app)
        } catch {
            createError = app.handle(error)
            // e.g. 409 podcast_in_progress: show the podcast that is already being made.
            if case LinksAPI.APIError.conflict = error { await refreshList(app) }
        }
    }

    func removeFromQueue(_ linkID: String, _ app: AppModel) async {
        do {
            queue = try await LinksAPI.removeFromPodcastQueue(linkID: linkID)
            var current = selection(for: Self.queueSelectionKey)
            current.remove(linkID)
            setSelection(current, for: Self.queueSelectionKey)
        } catch {
            self.error = app.handle(error)
        }
    }

    func clearQueue(_ app: AppModel) async {
        do {
            try await LinksAPI.clearPodcastQueue()
            queue = PodcastQueue(linkIDs: [], items: [], maxItems: queue?.maxItems ?? 20)
            setSelection([], for: Self.queueSelectionKey)
        } catch {
            self.error = app.handle(error)
        }
    }

    func cancelPending() {
        pending = nil
    }

    /// Resumes a failed podcast from its saved work. When the failed step may be billed again,
    /// the user is asked first (`retryToConfirm`), and `acceptRecharge` sends their OK.
    func retry(_ podcast: Podcast, acceptRecharge: Bool = false, _ app: AppModel) async {
        guard podcast.canRetry, !retrying.contains(podcast.id) else { return }
        if podcast.error?.mayRecharge == true && !acceptRecharge {
            retryToConfirm = podcast
            return
        }
        retrying.insert(podcast.id)
        defer { retrying.remove(podcast.id) }
        do {
            store(try await LinksAPI.retryPodcast(id: podcast.id, acceptPossibleRecharge: acceptRecharge))
            pollIfNeeded(app)
        } catch LinksAPI.APIError.needsConfirmation {
            retryToConfirm = podcast
        } catch {
            self.error = app.handle(error)
            await refreshList(app)
        }
    }

    private func refreshList(_ app: AppModel) async {
        if let list = try? await LinksAPI.podcasts() {
            podcasts = list
            refreshSaved()
            pollIfNeeded(app)
        }
    }

    /// Deletes the podcast on the server and its copy on the iPhone.
    func delete(_ podcast: Podcast, player: PodcastPlayer, _ app: AppModel) async {
        do {
            try await LinksAPI.deletePodcast(id: podcast.id)
        } catch LinksAPI.APIError.notFound {
            // Already gone on the server.
        } catch {
            self.error = app.handle(error)
            // e.g. 409 podcast_busy: it started meanwhile.
            await refreshList(app)
            return
        }
        removeLocalCopy(podcast, player: player)
        podcasts.removeAll { $0.id == podcast.id }
    }

    /// Frees space on the iPhone; the podcast can be downloaded again from the server.
    func removeLocalCopy(_ podcast: Podcast, player: PodcastPlayer) {
        if player.track?.id == podcast.id { player.stop() }
        PodcastFiles.delete(podcast.id)
        refreshSaved()
    }

    /// Plays the copy on the iPhone, or downloads it from the server first.
    func play(_ podcast: Podcast, player: PodcastPlayer, _ app: AppModel) {
        guard podcast.status == .ready else { return }
        if player.track?.id == podcast.id {
            player.togglePlayPause()
            return
        }
        if let file = PodcastFiles.localURL(for: podcast.id) {
            player.play(track(podcast, file: file))
        } else {
            playAfterDownload.insert(podcast.id)
            download(podcast, player: player, app)
        }
    }

    func download(_ podcast: Podcast, player: PodcastPlayer? = nil, _ app: AppModel) {
        guard podcast.status == .ready, downloads[podcast.id] == nil else { return }
        downloads[podcast.id] = 0
        downloadErrors[podcast.id] = nil
        Task {
            defer { downloads[podcast.id] = nil }
            do {
                let request = try LinksAPI.podcastAudioRequest(id: podcast.id)
                let id = podcast.id
                let (file, response) = try await FileDownload.run(request) { fraction in
                    Task { @MainActor in
                        if self.downloads[id] != nil { self.downloads[id] = fraction }
                    }
                }
                defer { try? FileManager.default.removeItem(at: file) }
                if !(200...299).contains(response.statusCode) {
                    try LinksAPI.check(response, data: try? Data(contentsOf: file))
                }
                let saved = try PodcastFiles.store(file, id: podcast.id, title: podcast.title,
                                                   fileExtension: Self.fileExtension(response, podcast))
                refreshSaved()
                if playAfterDownload.remove(podcast.id) != nil, let player {
                    player.play(track(podcast, file: saved))
                }
            } catch {
                playAfterDownload.remove(podcast.id)
                downloadErrors[podcast.id] = app.handle(error)
            }
        }
    }

    /// Checks the podcasts being made until they are all ready or failed, then saves the new ones.
    func pollIfNeeded(_ app: AppModel) {
        guard polling == nil, podcasts.contains(where: \.isWorking) else { return }
        polling = Task {
            defer { polling = nil }
            while !Task.isCancelled {
                try? await Task.sleep(for: pollInterval)
                guard !Task.isCancelled else { return }
                let working = podcasts.filter(\.isWorking)
                if working.isEmpty { return }
                for podcast in working {
                    do {
                        store(try await LinksAPI.podcast(id: podcast.id))
                    } catch LinksAPI.APIError.notFound {
                        podcasts.removeAll { $0.id == podcast.id }
                    } catch {
                        // A network hiccup: try again at the next check. A 401 signs out.
                        _ = app.handle(error)
                        if app.phase != .signedIn { return }
                    }
                }
                downloadReadyOnes(app)
            }
        }
    }

    /// Stops checking (the app went to the background); `load` starts again when it comes back.
    func stopPolling() {
        polling?.cancel()
        polling = nil
    }

    private func downloadReadyOnes(_ app: AppModel) {
        for podcast in podcasts where podcast.status == .ready && !savedIDs.contains(podcast.id)
            && downloadErrors[podcast.id] == nil && Self.recentlyFinished(podcast) {
            download(podcast, app)
        }
    }

    /// New podcasts are saved to the iPhone automatically; older ones only when asked (to save space).
    private static func recentlyFinished(_ podcast: Podcast) -> Bool {
        guard let finished = podcast.completedAt ?? podcast.createdAt else { return true }
        return finished > Date.now.addingTimeInterval(-7 * 24 * 3600)
    }

    private func track(_ podcast: Podcast, file: URL) -> PodcastPlayer.Track {
        PodcastPlayer.Track(
            id: podcast.id,
            title: podcast.title,
            subtitle: podcast.projectName ?? "Brief4you",
            fileURL: file
        )
    }

    private func store(_ podcast: Podcast) {
        if let index = podcasts.firstIndex(where: { $0.id == podcast.id }) {
            podcasts[index] = podcast
        } else {
            podcasts.insert(podcast, at: 0)
        }
    }

    func refreshSaved() {
        savedIDs = Set(podcasts.map(\.id).filter { PodcastFiles.localURL(for: $0) != nil })
    }

    private static func fileExtension(_ response: HTTPURLResponse, _ podcast: Podcast) -> String {
        switch response.value(forHTTPHeaderField: "Content-Type")?.lowercased() {
        case let type? where type.contains("mpeg") || type.contains("mp3"): "mp3"
        case let type? where type.contains("mp4") || type.contains("m4a") || type.contains("aac"): "m4a"
        case let type? where type.contains("wav"): "wav"
        default: podcast.audio?.format ?? "mp3"
        }
    }
}
