import Foundation
import UIKit

/// The podcasts saved on this iPhone, in the app's "Podcasts" folder. That folder is visible in the
/// Files app (On My iPhone › Brief4you › Podcasts), so a podcast can be copied or shared from there.
nonisolated enum PodcastFiles {
    private static let indexKey = "podcastFiles"

    static var folder: URL {
        URL.documentsDirectory.appending(path: "Podcasts", directoryHint: .isDirectory)
    }

    /// The saved file of this podcast, if it is on the iPhone.
    static func localURL(for id: String) -> URL? {
        guard let name = index[id] else { return nil }
        let url = folder.appending(path: name)
        guard FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) else { return nil }
        return url
    }

    /// Moves a downloaded file into the folder, named after the podcast, and remembers it.
    @discardableResult
    static func store(_ downloaded: URL, id: String, title: String, fileExtension: String) throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        delete(id)
        let name = fileName(title: title, id: id, fileExtension: fileExtension)
        let destination = folder.appending(path: name)
        if FileManager.default.fileExists(atPath: destination.path(percentEncoded: false)) {
            try FileManager.default.removeItem(at: destination)
        }
        try FileManager.default.moveItem(at: downloaded, to: destination)
        var updated = index
        updated[id] = name
        index = updated
        return destination
    }

    /// Removes the copy on the iPhone (the podcast stays on the server).
    static func delete(_ id: String) {
        if let name = index[id] {
            try? FileManager.default.removeItem(at: folder.appending(path: name))
        }
        var updated = index
        updated[id] = nil
        index = updated
    }

    struct DownloadedFile: Identifiable, Sendable {
        let id: String
        let fileName: String
        let url: URL
        let sizeBytes: Int64
    }

    /// All podcast MP3s currently saved on this iPhone, sorted largest first.
    static func allDownloaded() -> [DownloadedFile] {
        var result: [DownloadedFile] = []
        let fm = FileManager.default
        for (id, name) in index {
            let url = folder.appending(path: name)
            let path = url.path(percentEncoded: false)
            guard fm.fileExists(atPath: path) else { continue }
            let attrs = try? fm.attributesOfItem(atPath: path)
            let size = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
            result.append(DownloadedFile(id: id, fileName: name, url: url, sizeBytes: size))
        }
        return result.sorted { $0.sizeBytes > $1.sizeBytes }
    }

    static func totalSizeBytes() -> Int64 {
        allDownloaded().reduce(0) { $0 + $1.sizeBytes }
    }

    /// Deletes every downloaded MP3 from this iPhone (podcasts remain safe on the server).
    static func deleteAll() {
        for item in allDownloaded() {
            try? FileManager.default.removeItem(at: item.url)
        }
        index = [:]
    }

    static func formattedSize(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    /// Forgets the files of podcasts that no longer exist on the server.
    static func keepOnly(_ ids: Set<String>) {
        for id in index.keys where !ids.contains(id) {
            delete(id)
        }
    }

    /// "My project – 12 Dec (42).mp3": readable in Files, and unique thanks to the id.
    static func fileName(title: String, id: String, fileExtension: String) -> String {
        let forbidden = CharacterSet(charactersIn: "/\\:?%*|\"<>\n\r\t")
        let cleaned = title.components(separatedBy: forbidden).joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let base = String((cleaned.isEmpty ? "Podcast" : cleaned).prefix(80))
        let ext = fileExtension.isEmpty ? "mp3" : fileExtension
        return "\(base) (\(id)).\(ext)"
    }

    private static var index: [String: String] {
        get { UserDefaults.standard.dictionary(forKey: indexKey) as? [String: String] ?? [:] }
        set { UserDefaults.standard.set(newValue, forKey: indexKey) }
    }
}

/// Downloads one file with progress. The download keeps going for a while if the app is sent to
/// the background (iOS gives it extra time); if iOS stops it, it is started again next time.
nonisolated final class FileDownload: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let onProgress: @Sendable (Double) -> Void
    private var continuation: CheckedContinuation<(URL, HTTPURLResponse), Error>?
    private let lock = NSLock()

    private init(onProgress: @escaping @Sendable (Double) -> Void) {
        self.onProgress = onProgress
    }

    /// Returns a temporary copy of the file and the server's answer.
    static func run(_ request: URLRequest, onProgress: @escaping @Sendable (Double) -> Void) async throws -> (URL, HTTPURLResponse) {
        let download = FileDownload(onProgress: onProgress)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 60
        configuration.timeoutIntervalForResource = 15 * 60
        let session = URLSession(configuration: configuration, delegate: download, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }

        let backgroundTask = await UIApplication.shared.beginBackgroundTask(withName: "podcast-download")
        defer {
            Task { @MainActor in UIApplication.shared.endBackgroundTask(backgroundTask) }
        }

        let task = session.downloadTask(with: request)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                download.lock.withLock { download.continuation = continuation }
                task.resume()
            }
        } onCancel: {
            task.cancel()
        }
    }

    private func finish(_ result: Result<(URL, HTTPURLResponse), Error>) {
        let continuation = lock.withLock {
            let current = self.continuation
            self.continuation = nil
            return current
        }
        continuation?.resume(with: result)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        guard totalBytesExpectedToWrite > 0 else { return }
        onProgress(Double(totalBytesWritten) / Double(totalBytesExpectedToWrite))
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard let response = downloadTask.response as? HTTPURLResponse else {
            finish(.failure(URLError(.badServerResponse)))
            return
        }
        // The temporary file is deleted when this method returns: keep a copy.
        let copy = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        do {
            try FileManager.default.moveItem(at: location, to: copy)
            finish(.success((copy, response)))
        } catch {
            finish(.failure(error))
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error { finish(.failure(error)) }
    }
}
