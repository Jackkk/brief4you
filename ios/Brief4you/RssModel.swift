import Foundation
import Observation

/// Shared state for subscribed RSS feeds, "From my RSS" posts, and the user's inbox messages.
@MainActor
@Observable
final class RssModel {
    private(set) var feeds: [RssFeed] = []
    private(set) var posts: [RssPostHeader] = []
    private(set) var messages: [UserMessage] = []
    private(set) var unreadCount: Int = 0
    private(set) var isLoading = false
    private(set) var isPolling = false
    var error: String?
    var openScheduleRequested = false

    func load(_ app: AppModel, silent: Bool = false) async {
        if !silent { isLoading = true }
        defer { if !silent { isLoading = false } }
        do {
            async let f = LinksAPI.rssFeeds()
            async let p = LinksAPI.rssPosts()
            async let m = LinksAPI.messages()
            feeds = try await f
            posts = try await p
            let inbox = try await m
            messages = inbox.messages
            unreadCount = inbox.unreadCount
            error = nil
        } catch {
            // Task cancellation (e.g. tab switch or pull-to-refresh) is not a user-facing error.
            if error is CancellationError { return }
            if let urlError = error as? URLError, urlError.code == .cancelled { return }
            // Gracefully ignore 404 on older servers; surface real errors
            if case LinksAPI.APIError.notFound = error { return }
            let message = app.handle(error)
            if !silent { self.error = message }
        }
    }

    func refreshMessages() async {
        if let inbox = try? await LinksAPI.messages() {
            messages = inbox.messages
            unreadCount = inbox.unreadCount
        }
    }

    func pollAll(_ app: AppModel) async {
        isPolling = true
        defer { isPolling = false }
        do {
            _ = try await LinksAPI.pollAllRssFeeds()
            await load(app)
        } catch {
            if error is CancellationError { return }
            if let urlError = error as? URLError, urlError.code == .cancelled { return }
            self.error = app.handle(error)
        }
    }

    func feeds(inProject projectID: String) -> [RssFeed] {
        feeds.filter { $0.projectIDs.contains(projectID) }
    }

    func reset() {
        feeds = []
        posts = []
        messages = []
        unreadCount = 0
        error = nil
    }
}
