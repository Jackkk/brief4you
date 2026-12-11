import Foundation
import Observation

/// The user's saved links and what is happening to them (adding, analysing, …).
@MainActor
@Observable
final class LibraryModel {
    private(set) var links: [SavedLink] = []
    private(set) var hasLoaded = false
    private(set) var isLoading = false
    private(set) var isAdding = false
    private(set) var analyzingIDs: Set<String> = []
    /// The link just added or found again: highlighted and with its analysis open.
    private(set) var highlightedID: String?
    var expandedIDs: Set<String> = []
    var error: String?
    var notice: String?

    func load(_ app: AppModel) async {
        isLoading = true
        defer { isLoading = false }
        do {
            links = try await LinksAPI.links()
            hasLoaded = true
            error = nil
        } catch {
            self.error = app.handle(error)
        }
    }

    /// Saves a link. For a YouTube video, the server answers once the analysis is done (~10 s).
    func add(url: String, title: String, _ app: AppModel) async -> Bool {
        isAdding = true
        error = nil
        notice = nil
        defer { isAdding = false }
        do {
            let result = try await LinksAPI.save(url, title: title)
            if let link = result.link {
                links.removeAll { $0.id == link.id }
                links.insert(link, at: 0)
                highlightedID = link.id
                expandedIDs.insert(link.id)
            } else {
                await load(app)
            }
            if !result.isNew {
                notice = L("This video is already saved: here is its analysis.")
            }
            Task { await app.refreshProfile() }
            return true
        } catch {
            self.error = app.handle(error)
            return false
        }
    }

    /// Puts the server's new version of a link in the list.
    func replace(_ link: SavedLink) {
        if let index = links.firstIndex(where: { $0.id == link.id }) {
            links[index] = link
        }
    }

    func delete(_ link: SavedLink, _ app: AppModel) async {
        do {
            try await LinksAPI.deleteLink(id: link.id)
            links.removeAll { $0.id == link.id }
        } catch {
            self.error = app.handle(error)
        }
    }

    func analyze(_ link: SavedLink, _ app: AppModel) async {
        analyzingIDs.insert(link.id)
        defer { analyzingIDs.remove(link.id) }
        do {
            if let updated = try await LinksAPI.analyze(id: link.id),
               let index = links.firstIndex(where: { $0.id == link.id }) {
                links[index] = updated
                expandedIDs.insert(link.id)
            }
            Task { await app.refreshProfile() }
        } catch {
            self.error = app.handle(error)
        }
    }
}
