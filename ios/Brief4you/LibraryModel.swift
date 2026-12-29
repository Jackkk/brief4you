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

    func load(_ app: AppModel, silent: Bool = false) async {
        if !silent { isLoading = true }
        defer { if !silent { isLoading = false } }
        do {
            links = try await LinksAPI.links()
            hasLoaded = true
            error = nil
        } catch {
            if error is CancellationError || (error as? URLError)?.code == .cancelled { return }
            let message = app.handle(error)
            if !silent { self.error = message }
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
            if error is CancellationError || (error as? URLError)?.code == .cancelled { return false }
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
        guard let index = links.firstIndex(where: { $0.id == link.id }) else { return }
        let removed = links.remove(at: index)
        do {
            try await LinksAPI.deleteLink(id: link.id)
        } catch {
            if !links.contains(where: { $0.id == removed.id }) {
                links.insert(removed, at: min(index, links.count))
            }
            self.error = app.handle(error)
        }
    }

    // MARK: - PDF documents

    /// Where a PDF import is: sending the file (0…1, when known) or waiting for the server.
    enum ImportStep: Equatable {
        case uploading(Double?)
        case fetching
    }

    private(set) var importStep: ImportStep?

    /// Imports a PDF picked on the iPhone (already copied to a private temporary file, deleted here).
    func importPDF(file: URL, filename: String, projectIDs: [String], _ app: AppModel) async throws {
        importStep = .uploading(nil)
        defer {
            importStep = nil
            DocumentFiles.remove(file)
        }
        let result = try await LinksAPI.importPDF(file: file, filename: filename, projectIDs: projectIDs) { [weak self] fraction in
            Task { @MainActor in
                if case .uploading = self?.importStep { self?.importStep = .uploading(fraction) }
            }
        }
        await imported(result, projectIDs: projectIDs, app)
    }

    /// Asks the server to fetch the PDF at this address.
    func importPDF(address: String, projectIDs: [String], _ app: AppModel) async throws {
        importStep = .fetching
        defer { importStep = nil }
        let result = try await LinksAPI.importPDF(address: address, projectIDs: projectIDs)
        await imported(result, projectIDs: projectIDs, app)
    }

    /// Shows the new PDF at the top and starts its summary (the import doesn't make one).
    private func imported(_ result: LinksAPI.ImportResult, projectIDs: [String], _ app: AppModel) async {
        let link = result.link
        error = nil
        links.removeAll { $0.id == link.id }
        links.insert(link, at: 0)
        highlightedID = link.id
        expandedIDs.insert(link.id)
        notice = result.isNew ? nil : L("You had already imported this PDF: here it is.")
        if !projectIDs.isEmpty {
            Task { await app.projects.load(app) }
        }
        if link.analysisStatus != .done, link.analysis?.sections.isEmpty ?? true {
            Task { await analyze(link, app) }
        }
    }

    // MARK: - Watching and reading

    /// What is open full screen: a video in the YouTube player, or a PDF in the viewer.
    enum Viewer: Identifiable {
        case video(SavedLink)
        case pdf(SavedLink)

        var id: String {
            switch self {
            case .video(let link): "video-" + link.id
            case .pdf(let link): "pdf-" + link.id
            }
        }
    }

    var viewer: Viewer?

    /// Opens the player for a video, or the viewer for a PDF (other pages have neither).
    func open(_ link: SavedLink) {
        if link.isPDF {
            viewer = .pdf(link)
        } else if link.isVideo {
            viewer = .video(link)
        }
    }

    // MARK: - Display

    /// The administrator's defaults (sizes, and the view used until the person picks one).
    private(set) var display = DisplaySettings.standard
    private var chosenLayout: LibraryLayout?
    private var userID: String?

    /// The view this person picked on this iPhone, else the administrator's default.
    var layout: LibraryLayout { chosenLayout ?? display.defaultLayout }

    func setLayout(_ layout: LibraryLayout) {
        chosenLayout = layout
        if let userID { UserDefaults.standard.set(layout.rawValue, forKey: Self.layoutKey(userID)) }
    }

    func loadDisplay(_ app: AppModel) async {
        userID = app.me?.id
        chosenLayout = userID.flatMap { UserDefaults.standard.string(forKey: Self.layoutKey($0)) }
            .flatMap(LibraryLayout.init(rawValue:))
        display = await LinksAPI.displaySettings()
    }

    /// After an administrator saved new defaults.
    func use(_ settings: DisplaySettings) {
        display = settings
    }

    private static func layoutKey(_ userID: String) -> String { "libraryLayout." + userID }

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
