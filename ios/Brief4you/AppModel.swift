import AuthenticationServices
import CryptoKit
import Foundation
import Observation
import SwiftUI
import UIKit

/// Who is signed in, their profile and the UI language. Shared by every screen of the app.
@MainActor
@Observable
final class AppModel {
    enum Phase { case loading, signedOut, signedIn }

    private(set) var phase: Phase = .loading
    private(set) var me: Me?
    private(set) var language: AppLanguage = AppLanguage.current
    /// Incremented when live UI text overrides update so SwiftUI views re-render in place.
    private(set) var textsRevision = 0
    private(set) var isSigningIn = false
    /// Shown on the sign-in screen (failed sign-in, or session expired).
    var signInMessage: String?

    /// Kept here (not in the views) so they survive the rebuild when the language changes.
    var page: MainView.Page = .links
    private(set) var library = LibraryModel()
    private(set) var prompts = PromptsModel()
    private(set) var projects = ProjectsModel()
    private(set) var podcasts = PodcastModel()
    private(set) var rss = RssModel()
    /// Kept for the whole session so a podcast keeps playing while moving between tabs.
    let player = PodcastPlayer()
    /// Pending video ID when opened via `linksapp://video/<id>` before sign-in finishes loading.
    private var pendingVideoLinkID: String?
    private var pendingAddURL: String?
    private var pendingPlayLatest = false
    private var pendingPlayPodcastID: String?
    /// Live SSE client while the app is active in the foreground.
    @ObservationIgnored private let eventStream = EventStream()
    @ObservationIgnored private var lastForegroundSync: Date = .distantPast
    @ObservationIgnored private var inFlightSync: Set<String> = []

    var isAdmin: Bool { me?.isAdmin ?? false }

    init() {
        BackgroundPlaybackBridge.playHandler = { [weak self] podcastID in
            await self?.playFromWidgetInBackground(podcastID: podcastID)
        }
    }

    /// At launch: if a token is saved, load the profile; otherwise show the sign-in screen.
    func start() async {
        guard TokenStore.token != nil else {
            phase = .signedOut
            return
        }
        phase = .signedIn
        await refreshProfile()
        await rss.refreshMessages()
        await openPendingVideoIfNeeded()
        await addPendingURLIfNeeded()
        await playLatestPodcastIfNeeded()
    }

    /// Handles deep links from the Share Extension (e.g., `linksapp://video/<linkID>`).
    func handleDeepLink(_ url: URL) {
        let scheme = url.scheme?.lowercased() ?? ""
        let allowedSchemes = [Config.authCallbackScheme.lowercased(), "brief4you"]
        guard allowedSchemes.contains(scheme) else { return }

        let host = url.host?.lowercased() ?? ""
        if host == "video" {
            let linkID = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            guard !linkID.isEmpty else { return }
            pendingVideoLinkID = linkID
            if phase == .signedIn {
                Task { await openPendingVideoIfNeeded() }
            }
            return
        }

        if host == "open" || host == "library" {
            page = .links
            return
        }

        if host == "podcasts" {
            page = .podcast
            return
        }

        if host == "create-podcast" {
            let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
            let voice = components?.queryItems?.first(where: { $0.name == "voice" })?.value
            page = .podcast
            podcasts.startTopicWithVoice = (voice == "1" || voice == "true")
            podcasts.showTopicSheet = true
            return
        }

        if host == "play-latest" || host == "play" {
            let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
            pendingPlayPodcastID = components?.queryItems?.first(where: { $0.name == "id" })?.value
            pendingPlayLatest = true
            if phase == .signedIn {
                Task { await playLatestPodcastIfNeeded() }
            }
            return
        }

        if host == "add" || host == "paste" {
            let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
            let paramURL = components?.queryItems?.first(where: { $0.name == "url" })?.value?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if let paramURL, !paramURL.isEmpty {
                pendingAddURL = paramURL
            } else if let clipURL = UIPasteboard.general.url?.absoluteString {
                pendingAddURL = clipURL
            } else if let clipText = UIPasteboard.general.string?.trimmingCharacters(in: .whitespacesAndNewlines),
                      clipText.lowercased().hasPrefix("http://") || clipText.lowercased().hasPrefix("https://") {
                pendingAddURL = clipText
            } else {
                page = .links
                library.notice = L("Copy a YouTube video or article link first, then trigger Brief4you.")
                return
            }
            if phase == .signedIn {
                Task { await addPendingURLIfNeeded() }
            }
        }
    }

    private func addPendingURLIfNeeded() async {
        guard let urlString = pendingAddURL, phase == .signedIn else { return }
        pendingAddURL = nil
        page = .links
        _ = await library.add(url: urlString, title: "", self)
    }

    private func playLatestPodcastIfNeeded() async {
        guard pendingPlayLatest, phase == .signedIn else { return }
        let targetID = pendingPlayPodcastID
        pendingPlayLatest = false
        pendingPlayPodcastID = nil
        page = .podcast

        // Fast path: if the widget's podcast is already downloaded locally on this iPhone,
        // start playing immediately (0 ms network wait) before refreshing metadata in the background.
        if let targetID, let file = PodcastFiles.localURL(for: targetID) {
            if player.track?.id == targetID {
                if !player.isPlaying { player.togglePlayPause() }
            } else {
                let snapshot = WidgetSnapshot.load()
                let title = podcasts.podcasts.first(where: { $0.id == targetID })?.title
                    ?? snapshot?.latestPodcastTitle
                    ?? L("Podcast")
                let track = PodcastPlayer.Track(
                    id: targetID,
                    title: title,
                    subtitle: L("Private Podcast"),
                    fileURL: file
                )
                player.play(track)
            }
            if !podcasts.hasLoaded {
                Task { await podcasts.load(self, silent: true) }
            }
            return
        }

        if !podcasts.hasLoaded || (targetID != nil && !podcasts.podcasts.contains(where: { $0.id == targetID })) {
            await podcasts.load(self, silent: true)
        }
        let target = targetID.flatMap { id in podcasts.podcasts.first(where: { $0.id == id && $0.status == .ready }) }
            ?? podcasts.podcasts.first(where: { $0.status == .ready })
        if let target {
            if player.track?.id == target.id {
                if !player.isPlaying { player.togglePlayPause() }
            } else {
                podcasts.play(target, player: player, self)
            }
        }
    }

    /// Triggered by `PlayPodcastIntent` (`AudioPlaybackIntent`) directly from the Home Screen widget
    /// without bringing the app UI to the foreground. Plays immediately if downloaded, or downloads
    /// and starts playing in the background if not yet on the iPhone.
    func playFromWidgetInBackground(podcastID: String?) async {
        guard phase == .signedIn || TokenStore.token != nil else { return }
        let targetID = podcastID ?? WidgetSnapshot.load()?.latestPodcastID

        // If already loaded, toggle play/pause right away.
        if let targetID, player.track?.id == targetID {
            player.togglePlayPause()
            return
        }

        // Fast path: MP3 already saved locally on this iPhone.
        if let targetID, let file = PodcastFiles.localURL(for: targetID) {
            let snapshot = WidgetSnapshot.load()
            let title = podcasts.podcasts.first(where: { $0.id == targetID })?.title
                ?? snapshot?.latestPodcastTitle
                ?? L("Podcast")
            player.play(
                PodcastPlayer.Track(
                    id: targetID,
                    title: title,
                    subtitle: L("Private Podcast"),
                    fileURL: file
                )
            )
            return
        }

        // Not downloaded yet: fetch metadata if needed, download MP3 silently, then play.
        var resolvedID = targetID
        var resolvedTitle = WidgetSnapshot.load()?.latestPodcastTitle ?? L("Podcast")
        var resolvedExt = "mp3"

        if let id = resolvedID, let pod = podcasts.podcasts.first(where: { $0.id == id }) {
            resolvedTitle = pod.title
            resolvedExt = pod.audio?.format ?? "mp3"
        } else {
            await podcasts.load(self, silent: true)
            let chosen = resolvedID.flatMap { id in podcasts.podcasts.first(where: { $0.id == id && $0.status == .ready }) }
                ?? podcasts.podcasts.first(where: { $0.status == .ready })
            guard let chosen else { return }
            resolvedID = chosen.id
            resolvedTitle = chosen.title
            resolvedExt = chosen.audio?.format ?? "mp3"
        }

        guard let finalID = resolvedID else { return }
        if let cached = PodcastFiles.localURL(for: finalID) {
            player.play(
                PodcastPlayer.Track(
                    id: finalID,
                    title: resolvedTitle,
                    subtitle: L("Private Podcast"),
                    fileURL: cached
                )
            )
            return
        }

        do {
            let request = try LinksAPI.podcastAudioRequest(id: finalID)
            let (tempFile, response) = try await FileDownload.run(request) { _ in }
            defer { try? FileManager.default.removeItem(at: tempFile) }
            guard (200...299).contains(response.statusCode) else { return }
            let saved = try PodcastFiles.store(tempFile, id: finalID, title: resolvedTitle, fileExtension: resolvedExt)
            podcasts.refreshSaved()
            player.play(
                PodcastPlayer.Track(
                    id: finalID,
                    title: resolvedTitle,
                    subtitle: L("Private Podcast"),
                    fileURL: saved
                )
            )
        } catch {
            // Silent failure in background intent — user can retry from the app.
        }
    }

    private func openPendingVideoIfNeeded() async {
        guard let linkID = pendingVideoLinkID, phase == .signedIn else { return }
        page = .links
        if !library.hasLoaded || !library.links.contains(where: { $0.id == linkID }) {
            await library.load(self)
        }
        if let link = library.links.first(where: { $0.id == linkID }) {
            pendingVideoLinkID = nil
            library.open(link)
        }
    }

    /// Reloads the profile (language, admin, daily usage). Errors other than 401 are ignored:
    /// the screens show their own errors.
    func refreshProfile() async {
        do {
            apply(try await LinksAPI.me())
        } catch {
            _ = handle(error)
        }
    }

    // MARK: - Live SSE & Foreground Sync

    func startLiveSync() {
        guard phase == .signedIn else { return }
        eventStream.start(
            onDomains: { [weak self] domains in
                guard let self else { return }
                self.handleLiveDomains(domains)
            },
            onReconnect: { [weak self] in
                guard let self else { return }
                // Force catch-up after reconnect so mutations made while disconnected are never skipped by cooldown.
                Task { await self.syncOnForeground(activePage: self.page, force: true) }
            },
            onUnauthorized: { [weak self] in
                self?.endSession(message: L("Your session has expired. Please sign in again."))
            }
        )
    }

    func stopLiveSync() {
        eventStream.stop()
    }

    func refreshTexts() async {
        guard let url = URL(string: Config.baseURL) else { return }
        if await TextOverrides.refresh(baseURL: url) {
            textsRevision += 1
        }
    }

    func syncOnForeground(activePage: MainView.Page, force: Bool = false) async {
        guard phase == .signedIn else { return }
        let shareSavedAfterLastSync: Bool = {
            guard let ts = AppGroup.lastExternalMutation else { return false }
            return ts > lastForegroundSync
        }()
        let cooldownElapsed = Date().timeIntervalSince(lastForegroundSync) >= 15
        guard force || shareSavedAfterLastSync || cooldownElapsed else { return }
        lastForegroundSync = Date()
        await refreshTexts()

        switch activePage {
        case .links:
            await library.load(self, silent: true)
            await projects.load(self, silent: true)
            await rss.load(self, silent: true)
        case .rss:
            await rss.load(self, silent: true)
        case .projects:
            await projects.load(self, silent: true)
            await library.load(self, silent: true)
            await rss.load(self, silent: true)
        case .podcast:
            await podcasts.load(self, silent: true)
            await projects.load(self, silent: true)
            await library.load(self, silent: true)
            await rss.refreshMessages()
        case .messages:
            await rss.refreshMessages()
        case .prompts:
            await prompts.load(self)
            await rss.refreshMessages()
        case .profile:
            await refreshProfile()
            await rss.refreshMessages()
        }
    }

    private func handleLiveDomains(_ domains: [String]) {
        func runOnce(_ key: String, _ work: @escaping @MainActor () async -> Void) {
            guard !inFlightSync.contains(key) else { return }
            inFlightSync.insert(key)
            Task { @MainActor [weak self] in
                defer { self?.inFlightSync.remove(key) }
                await work()
            }
        }
        for domain in domains {
            switch domain {
            case "links":
                runOnce("links") { await self.library.load(self, silent: true) }
            case "projects":
                runOnce("projects") { await self.projects.load(self, silent: true) }
            case "rss":
                runOnce("rss") { await self.rss.load(self, silent: true) }
            case "podcasts", "queue":
                runOnce("podcasts") { await self.podcasts.load(self, silent: true) }
            case "messages":
                runOnce("messages") { await self.rss.refreshMessages() }
            case "me":
                runOnce("me") { await self.refreshProfile() }
            case "texts":
                runOnce("texts") { await self.refreshTexts() }
            default:
                break
            }
        }
    }

    /// Opens the web sign-in page (Google) in a secure browser sheet, then trades the
    /// one-time code it returns for a long-lived token (OAuth "code + PKCE" flow).
    func signIn(using session: WebAuthenticationSession) async {
        isSigningIn = true
        signInMessage = nil
        defer { isSigningIn = false }

        let verifier = Self.randomURLSafeString(bytes: 32)
        let state = Self.randomURLSafeString(bytes: 16)
        let challenge = Data(SHA256.hash(data: Data(verifier.utf8))).base64URLEncoded

        guard var components = URLComponents(string: LinksAPI.baseURL + "/mobile-login") else {
            signInMessage = LinksAPI.APIError.badBaseURL.localizedDescription
            return
        }
        components.queryItems = [
            URLQueryItem(name: "redirect_uri", value: "\(Config.authCallbackScheme)://auth"),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "code_challenge", value: challenge),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
        ]
        guard let loginURL = components.url else { return }

        do {
            let callback = try await session.authenticate(
                using: loginURL,
                callbackURLScheme: Config.authCallbackScheme,
                preferredBrowserSession: .shared
            )
            let items = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems ?? []
            // Servers often encode spaces as "+" (form encoding), which URLComponents keeps as is.
            func value(_ name: String) -> String? {
                items.first { $0.name == name }?.value?.replacingOccurrences(of: "+", with: " ")
            }

            guard value("state") == state else {
                signInMessage = L("Sign-in failed: the answer didn't match the request. Please try again.")
                return
            }
            if let error = value("error") {
                signInMessage = L("Sign-in failed: \(value("error_description") ?? error)")
                return
            }
            guard let code = value("code") else {
                signInMessage = L("Sign-in failed: no code received. Please try again.")
                return
            }

            let response = try await LinksAPI.exchange(code: code, verifier: verifier)
            guard TokenStore.save(response.token) else {
                signInMessage = L("Couldn't save your session on this iPhone. Please try again.")
                return
            }
            if let user = response.user {
                apply(user)
            } else {
                apply(try await LinksAPI.me())
            }
            phase = .signedIn
        } catch let error as ASWebAuthenticationSessionError where error.code == .canceledLogin {
            // The user closed the sign-in sheet: nothing to report.
        } catch {
            TokenStore.delete()
            signInMessage = L("Sign-in failed: \(LinksAPI.message(for: error))")
        }
    }

    func signOut() async {
        try? await LinksAPI.logout()
        endSession(message: nil)
    }

    /// Permanently deletes the user's account and private data on the server, then clears local session.
    func deleteAccount() async -> String? {
        do {
            try await LinksAPI.deleteAccount()
            endSession(message: nil)
            return nil
        } catch {
            return LinksAPI.message(for: error)
        }
    }

    /// Changes the language of the app (and of future analyses on the server).
    func setLanguage(_ newValue: AppLanguage) async -> String? {
        let previous = language
        setLocalLanguage(newValue)
        do {
            apply(try await LinksAPI.updateLanguage(newValue))
            return nil
        } catch {
            setLocalLanguage(previous)
            return handle(error)
        }
    }

    /// Returns a message to show for this error. A 401 signs out: the token is no longer valid.
    func handle(_ error: Error) -> String {
        if let apiError = error as? LinksAPI.APIError, apiError == .unauthorized || apiError == .signedOut {
            endSession(message: L("Your session has expired. Please sign in again."))
        }
        return LinksAPI.message(for: error)
    }

    private func endSession(message: String?) {
        stopLiveSync()
        TokenStore.delete()
        me = nil
        library = LibraryModel()
        prompts = PromptsModel()
        projects = ProjectsModel()
        podcasts.stopPolling()
        podcasts = PodcastModel()
        player.stop()
        page = .links
        signInMessage = message
        phase = .signedOut
    }

    private func apply(_ user: Me) {
        me = user
        setLocalLanguage(user.language)
    }

    private func setLocalLanguage(_ newValue: AppLanguage) {
        AppLanguage.current = newValue
        language = newValue
    }

    private static func randomURLSafeString(bytes count: Int) -> String {
        var generator = SystemRandomNumberGenerator()
        return Data((0..<count).map { _ in UInt8.random(in: .min ... .max, using: &generator) }).base64URLEncoded
    }
}

private extension Data {
    /// Base64 without padding, with - and _ instead of + and / (RFC 7636).
    var base64URLEncoded: String {
        base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}
