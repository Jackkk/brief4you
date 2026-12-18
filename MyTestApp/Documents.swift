import Foundation
import UIKit

/// PDF documents (pdf-api-contract v1.1): import from the iPhone or from a web address, and open the
/// stored file. A PDF is a normal library item (`SavedLink` with `sourceType == .pdf`).
nonisolated extension LinksAPI {
    /// Answer of an import: `isNew` is false when you had already imported the same file.
    struct ImportResult: Sendable {
        let link: SavedLink
        let isNew: Bool
    }

    /// Uploads a PDF file (raw bytes, not multipart) and adds it to these projects.
    /// The AI summary is not made here: call `analyze(id:)` next.
    static func importPDF(
        file: URL,
        filename: String,
        projectIDs: [String],
        onProgress: @escaping @Sendable (Double) -> Void = { _ in }
    ) async throws -> ImportResult {
        let size = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        let request = try uploadRequest(filename: filename, projectIDs: projectIDs, size: size)
        let delegate = UploadProgress(onProgress: onProgress)
        let backgroundTask = await UIApplication.shared.beginBackgroundTask(withName: "pdf-upload")
        defer {
            Task { @MainActor in UIApplication.shared.endBackgroundTask(backgroundTask) }
        }
        let (data, response) = try await transferSession.upload(for: request, fromFile: file, delegate: delegate)
        return try importResult(data, response)
    }

    /// The server downloads the PDF at this public address and keeps it privately.
    static func importPDF(address: String, projectIDs: [String]) async throws -> ImportResult {
        struct Body: Encodable, Sendable {
            let url: String
            let title: String?
            let project_ids: [JSONID]
        }
        let request = try makeRequest("POST", "/api/documents/from-url",
                                      body: Body(url: address, title: nil, project_ids: JSONID.list(projectIDs)))
        let (data, response) = try await transferSession.data(for: request)
        return try importResult(data, response)
    }

    /// The import request: `POST /api/documents?filename=…&project_ids=3&project_ids=7` with the raw PDF.
    static func uploadRequest(filename: String, projectIDs: [String], size: Int) throws -> URLRequest {
        var request = try makeRequest("POST", uploadPath(filename: filename, projectIDs: projectIDs))
        request.setValue("application/pdf", forHTTPHeaderField: "Content-Type")
        request.setValue(String(size), forHTTPHeaderField: "Content-Length")
        return request
    }

    static func uploadPath(filename: String, projectIDs: [String]) -> String {
        var components = URLComponents()
        components.queryItems = [URLQueryItem(name: "filename", value: filename)]
            + JSONID.list(projectIDs).map { URLQueryItem(name: "project_ids", value: $0.value) }
        // "+" would be read as a space by the server.
        return "/api/documents?" + (components.percentEncodedQuery ?? "").replacingOccurrences(of: "+", with: "%2B")
    }

    /// Downloads the stored PDF (with the sign-in token) into a private temporary folder, named after
    /// the file so the viewer and "Save to Files" show a readable name.
    static func downloadDocument(_ link: SavedLink) async throws -> URL {
        var request = try makeRequest("GET", "/api/links/\(escaped(link.id))/document")
        request.setValue("application/pdf, application/json", forHTTPHeaderField: "Accept")
        let (file, response) = try await FileDownload.run(request) { _ in }
        guard (200...299).contains(response.statusCode) else {
            let data = try? Data(contentsOf: file)
            try? FileManager.default.removeItem(at: file)
            try check(response, data: data)
            throw URLError(.badServerResponse)
        }
        DocumentFiles.clear()
        let folder = DocumentFiles.folder.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let destination = folder.appending(path: DocumentFiles.safeName(link.document?.filename ?? link.displayName))
        try FileManager.default.moveItem(at: file, to: destination)
        try? (destination as NSURL).setResourceValue(URLFileProtection.complete, forKey: .fileProtectionKey)
        return destination
    }

    /// Uploads and downloads can take minutes on a slow network (the files are up to ~20 MB).
    private static let transferSession: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = Config.requestTimeout
        configuration.timeoutIntervalForResource = 10 * 60
        return URLSession(configuration: configuration)
    }()

    private static func importResult(_ data: Data, _ response: URLResponse) throws -> ImportResult {
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        try checkImport(http, data: data)
        guard let link = try? JSONDecoder().decode(SavedLink.self, from: data) else {
            throw URLError(.cannotParseResponse)
        }
        return ImportResult(link: link, isNew: http.statusCode != 200)
    }

    /// Import errors: the server's message (already in the profile language) when there is one,
    /// otherwise our own text for its `code`.
    static func checkImport(_ response: HTTPURLResponse, data: Data) throws {
        let status = response.statusCode
        guard !(200...299).contains(status) else { return }
        let code = serverCode(data)
        if code == nil, status == 404 || status == 405 {
            // An older server without /api/documents.
            throw APIError.server(status: status, detail: L("This server can't import PDFs yet."))
        }
        if serverDetail(data) == nil, let code, let text = importMessage(code) {
            throw status == 400 || status == 422 ? APIError.invalidInput(text) : APIError.server(status: status, detail: text)
        }
        try check(response, data: data)
    }

    static func importMessage(_ code: String) -> String? {
        switch code {
        case "pdf_too_large": L("This PDF is too large for the server.")
        case "not_pdf", "url_not_pdf": L("This isn't a PDF file.")
        case "pdf_encrypted": L("This PDF is protected by a password, so it can't be read. Remove the password and try again.")
        case "pdf_malformed": L("This PDF is damaged or invalid.")
        case "pdf_empty": L("This PDF has no pages.")
        case "pdf_too_complex": L("This PDF is too complex to read.")
        case "url_not_allowed": L("This address can't be used. Use a public https:// address.")
        case "too_many_redirects": L("This address redirects too many times.")
        case "download_failed": L("The server couldn't download this PDF. Check the address and try again.")
        case "storage_not_configured": L("PDF storage isn't set up on the server yet.")
        case "storage_failed": L("The server couldn't store the PDF. Nothing was saved. Try again.")
        case "length_required": L("The upload failed. Try again.")
        default: nil
        }
    }
}

/// Reports how much of an upload has been sent.
nonisolated final class UploadProgress: NSObject, URLSessionTaskDelegate, Sendable {
    private let onProgress: @Sendable (Double) -> Void

    init(onProgress: @escaping @Sendable (Double) -> Void) {
        self.onProgress = onProgress
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didSendBodyData bytesSent: Int64,
                    totalBytesSent: Int64, totalBytesExpectedToSend: Int64) {
        guard totalBytesExpectedToSend > 0 else { return }
        onProgress(Double(totalBytesSent) / Double(totalBytesExpectedToSend))
    }
}

/// Temporary copies of PDFs: the file being uploaded and the one being viewed.
/// They live in the app's private caches and are deleted as soon as they aren't needed.
nonisolated enum DocumentFiles {
    static var folder: URL {
        URL.cachesDirectory.appending(path: "Documents", directoryHint: .isDirectory)
    }

    /// Copies a file picked in Files (asking iOS for access, and downloading it from iCloud if needed)
    /// to a private temporary file for the upload.
    static func copyPicked(_ picked: URL) throws -> URL {
        let access = picked.startAccessingSecurityScopedResource()
        defer { if access { picked.stopAccessingSecurityScopedResource() } }
        let folder = folder.appending(path: "upload-" + UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let destination = folder.appending(path: safeName(picked.lastPathComponent))
        var coordinationError: NSError?
        var copyError: Error?
        NSFileCoordinator().coordinate(readingItemAt: picked, options: .withoutChanges, error: &coordinationError) { url in
            do {
                try FileManager.default.copyItem(at: url, to: destination)
            } catch {
                copyError = error
            }
        }
        if let error = coordinationError ?? copyError {
            try? FileManager.default.removeItem(at: folder)
            throw error
        }
        return destination
    }

    /// Deletes a temporary copy and its folder.
    static func remove(_ file: URL) {
        try? FileManager.default.removeItem(at: file.deletingLastPathComponent())
    }

    static func clear() {
        try? FileManager.default.removeItem(at: folder)
    }

    /// A file name without path separators, ending with .pdf.
    static func safeName(_ name: String) -> String {
        let forbidden = CharacterSet(charactersIn: "/\\:?%*|\"<>\n\r\t")
        var cleaned = name.components(separatedBy: forbidden).joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.isEmpty { cleaned = "document" }
        cleaned = String(cleaned.prefix(120))
        return cleaned.lowercased().hasSuffix(".pdf") ? cleaned : cleaned + ".pdf"
    }
}
