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

    // MARK: - PDF documents

    /// Where a PDF import is: sending the file (0…1, when known) or waiting for the server.
    enum ImportStep: Equatable {
        case uploading(Double?)
        case fetching
    }

    private(set) var importStep: ImportStep?
    /// The PDF being downloaded to be shown, and the copy shown in the viewer.
    private(set) var openingDocumentID: String?
    var documentPreview: URL?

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

    /// Downloads the stored PDF (with the sign-in token) and shows it in the system viewer.
    func openDocument(_ link: SavedLink, _ app: AppModel) async {
        guard openingDocumentID == nil else { return }
        openingDocumentID = link.id
        defer { openingDocumentID = nil }
        do {
            documentPreview = try await LinksAPI.downloadDocument(link)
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
