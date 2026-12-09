import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct ShareView: View {
    let items: [NSExtensionItem]
    let onDone: () -> Void

    @State private var content: SharedContent?
    @State private var saveState: SaveState = .idle

    enum SaveState {
        case idle
        case saving
        case saved(SavedLink?, isNew: Bool)
        case reanalyzing(SavedLink)
        case failed(String)
        /// Nobody is signed in in the app (and there is no API key to fall back to).
        case signedOut
    }

    /// Error from the last "Retry analysis" tap, shown under the saved link.
    @State private var retryAnalysisError: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    Image(systemName: "play.rectangle.fill")
                        .font(.system(size: 56))
                        .foregroundStyle(.red)

                    Text(L("Shared video"))
                        .font(.headline)

                    if let content {
                        Text(content.url?.absoluteString ?? L("No URL found"))
                            .font(.system(.body, design: .monospaced))
                            .textSelection(.enabled)
                            .padding()
                            .frame(maxWidth: .infinity)
                            .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 12))

                        if let url = content.url {
                            saveSection(for: url)
                        } else {
                            debugSection(content.debugLines)
                        }
                    } else {
                        ProgressView()
                    }
                }
                .padding()
            }
            .navigationTitle("My Test App")
            .navigationBarTitleDisplayMode(.inline)
            .environment(\.locale, AppLanguage.current.locale)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("Done"), action: onDone)
                }
            }
        }
        .task {
            let found = await SharedContentReader.read(items)
            content = found
            if let url = found.url {
                await save(url)
            }
        }
    }

    private func save(_ url: URL) async {
        guard LinksAPI.hasCredentials else {
            saveState = .signedOut
            return
        }
        saveState = .saving
        retryAnalysisError = nil
        do {
            let result = try await LinksAPI.save(url.absoluteString)
            saveState = .saved(result.link, isNew: result.isNew)
        } catch LinksAPI.APIError.signedOut {
            saveState = .signedOut
        } catch {
            saveState = .failed(LinksAPI.message(for: error))
        }
    }

    private func retryAnalysis(_ link: SavedLink, id: String) async {
        saveState = .reanalyzing(link)
        retryAnalysisError = nil
        do {
            saveState = .saved(try await LinksAPI.analyze(id: id) ?? link, isNew: true)
        } catch {
            retryAnalysisError = LinksAPI.message(for: error)
            saveState = .saved(link, isNew: true)
        }
    }

    @ViewBuilder
    private func saveSection(for url: URL) -> some View {
        switch saveState {
        case .idle:
            EmptyView()
        case .saving:
            if url.isYouTube {
                WaitingView(
                    title: L("Analyzing video…"),
                    detail: L("Getting the transcript and a summary. This usually takes 5–15 seconds, up to 2 minutes if the server is waking up.")
                )
            } else {
                WaitingView(title: L("Saving…"), detail: L("The server may take up to a minute to wake up."))
            }
        case .reanalyzing:
            WaitingView(title: L("Analyzing video…"), detail: L("This usually takes 5–15 seconds."))
        case .saved(let link, let isNew):
            savedView(link, isNew: isNew)
        case .signedOut:
            VStack(spacing: 10) {
                Label(L("Open My Test App to sign in."), systemImage: "person.crop.circle.badge.exclamationmark")
                    .font(.headline)
                    .multilineTextAlignment(.center)
                Text(L("Sign in once with your Google account in the app, then share the video again."))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
        case .failed(let message):
            VStack(spacing: 10) {
                Label(message, systemImage: "exclamationmark.triangle.fill")
                    .font(.subheadline)
                    .foregroundStyle(.orange)
                    .multilineTextAlignment(.center)
                Button(L("Retry")) {
                    Task { await save(url) }
                }
                .buttonStyle(.borderedProminent)
            }
        }
    }

    @ViewBuilder
    private func savedView(_ link: SavedLink?, isNew: Bool) -> some View {
        VStack(spacing: 16) {
            VStack(spacing: 6) {
                // On analysis errors the warning below already says the link was saved.
                if link?.analysisStatus != .error {
                    Label(isNew ? L("Saved ✓") : L("Already in your library ✓"), systemImage: "checkmark.circle.fill")
                        .font(.headline)
                        .foregroundStyle(.green)
                }
                if let title = link?.title, !title.isEmpty {
                    Text(title)
                        .font(.subheadline)
                        .multilineTextAlignment(.center)
                }
            }

            if let link {
                switch link.analysisStatus {
                case .none:
                    EmptyView()
                case .done:
                    analysisSections(link.analysis?.sections ?? [])
                case .error:
                    analysisFailed(link)
                    // A failed re-analysis keeps the previous result, so show it below the error.
                    if let sections = link.analysis?.sections, !sections.isEmpty {
                        analysisSections(sections)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func analysisSections(_ sections: [SavedLink.Section]) -> some View {
        if sections.isEmpty {
            Text(L("The analysis came back empty."))
                .font(.subheadline)
                .foregroundStyle(.secondary)
        } else {
            VStack(spacing: 12) {
                ForEach(Array(sections.enumerated()), id: \.offset) { _, section in
                    VStack(alignment: .leading, spacing: 8) {
                        if !section.title.isEmpty {
                            Text(section.title)
                                .font(.headline)
                        }
                        MarkdownText(section.content)
                    }
                    .padding()
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
                }
            }
        }
    }

    private func analysisFailed(_ link: SavedLink) -> some View {
        VStack(spacing: 10) {
            Label(L("Saved, but analysis failed: \(link.errorReason)"), systemImage: "exclamationmark.triangle.fill")
                .font(.subheadline)
                .foregroundStyle(.orange)
                .multilineTextAlignment(.center)
            if let retryAnalysisError {
                Text(retryAnalysisError)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            Button(L("Retry analysis")) {
                Task { await retryAnalysis(link, id: link.id) }
            }
            .buttonStyle(.borderedProminent)
        }
    }

    // Shown only when no URL was found, so you can see what the other app actually sent.
    private func debugSection(_ lines: [String]) -> some View {
        let report = lines.isEmpty ? L("Nothing was received.") : lines.joined(separator: "\n")
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(L("Debug info"))
                    .font(.subheadline.bold())
                Spacer()
                Button(L("Copy")) { UIPasteboard.general.string = report }
                    .font(.subheadline)
            }
            Text(report)
                .font(.system(.caption, design: .monospaced))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding()
        .background(.yellow.opacity(0.15), in: RoundedRectangle(cornerRadius: 12))
    }
}

nonisolated struct SharedContent: Sendable {
    var url: URL?
    var debugLines: [String]
}

/// Finds a link in whatever the sharing app (YouTube, Safari, …) put in the share sheet.
nonisolated enum SharedContentReader {
    struct Payload: Sendable {
        var urls: [URL]
        var preview: String
    }

    @MainActor
    static func read(_ items: [NSExtensionItem]) async -> SharedContent {
        var candidates: [URL] = []
        var debug: [String] = []

        for (index, item) in items.enumerated() {
            // 1. Text attached to the share item itself (some apps put the link here).
            let texts = [("contentText", item.attributedContentText), ("title", item.attributedTitle)]
            for case let (label, text?) in texts {
                debug.append("item[\(index)].\(label): \(preview(text.string))")
                candidates += links(in: text)
            }

            // 2. Every attachment, trying URL types first, then text, then anything else.
            for (pIndex, provider) in (item.attachments ?? []).enumerated() {
                let types = provider.registeredTypeIdentifiers
                debug.append("item[\(index)].attachment[\(pIndex)] types: \(types.joined(separator: ", "))")

                for type in orderedTypes(types) {
                    if bestURL(in: candidates)?.isWebURL == true { break }
                    let payload = await withCheckedContinuation { (continuation: CheckedContinuation<Payload, Never>) in
                        provider.loadItem(forTypeIdentifier: type, options: nil, completionHandler: makeHandler(continuation))
                    }
                    debug.append("  \(type) → \(payload.preview)")
                    candidates += payload.urls
                }
            }
        }

        if items.isEmpty { debug.append("No input items.") }
        return SharedContent(url: bestURL(in: candidates), debugLines: debug)
    }

    // Built outside the main actor because the item provider calls it on a background thread.
    static func makeHandler(_ continuation: CheckedContinuation<Payload, Never>) -> NSItemProvider.CompletionHandler {
        { item, error in
            continuation.resume(returning: payload(from: item, error: error))
        }
    }

    static func payload(from item: NSSecureCoding?, error: Error?) -> Payload {
        if let url = item as? URL {
            return Payload(urls: [url], preview: "URL: \(url.absoluteString)")
        }
        if let text = item as? String {
            return Payload(urls: links(in: text), preview: "String: \(preview(text))")
        }
        if let text = item as? NSAttributedString {
            return Payload(urls: links(in: text), preview: "AttributedString: \(preview(text.string))")
        }
        if let data = item as? Data {
            if let text = String(data: data, encoding: .utf8) {
                var urls = links(in: text)
                if urls.isEmpty, let url = URL(dataRepresentation: data, relativeTo: nil), url.scheme != nil {
                    urls = [url]
                }
                return Payload(urls: urls, preview: "Data(\(data.count) bytes): \(preview(text))")
            }
            if let url = URL(dataRepresentation: data, relativeTo: nil), url.scheme != nil {
                return Payload(urls: [url], preview: "Data(\(data.count) bytes) URL: \(url.absoluteString)")
            }
            return Payload(urls: [], preview: "Data(\(data.count) bytes), not text")
        }
        if let error {
            return Payload(urls: [], preview: "error: \(error.localizedDescription)")
        }
        if let item {
            return Payload(urls: [], preview: "unsupported \(type(of: item))")
        }
        return Payload(urls: [], preview: "nothing")
    }

    /// public.url first, then other URL types, then text, then file URLs, then everything else
    /// (images, video and audio are skipped).
    static func orderedTypes(_ identifiers: [String]) -> [String] {
        func rank(_ identifier: String) -> Int? {
            if identifier == UTType.url.identifier { return 0 }
            guard let type = UTType(identifier) else { return 4 }
            if type.conforms(to: .fileURL) { return 3 }
            if type.conforms(to: .url) { return 1 }
            if type.conforms(to: .text) { return 2 }
            if type.conforms(to: .image) || type.conforms(to: .audiovisualContent) { return nil }
            return 4
        }
        return identifiers
            .compactMap { id in rank(id).map { (id, $0) } }
            .enumerated()
            .sorted { ($0.element.1, $0.offset) < ($1.element.1, $1.offset) }
            .map(\.element.0)
    }

    static func links(in text: String) -> [URL] {
        var urls: [URL] = []
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let url = URL(string: trimmed), url.scheme != nil, !trimmed.contains(" ") {
            urls.append(url)
        }
        if let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) {
            let range = NSRange(text.startIndex..., in: text)
            urls += detector.matches(in: text, options: [], range: range).compactMap(\.url)
        }
        return urls
    }

    static func links(in text: NSAttributedString) -> [URL] {
        var urls: [URL] = []
        text.enumerateAttribute(.link, in: NSRange(location: 0, length: text.length)) { value, _, _ in
            if let url = value as? URL {
                urls.append(url)
            } else if let string = value as? String, let url = URL(string: string) {
                urls.append(url)
            }
        }
        return urls + links(in: text.string)
    }

    /// Prefers http(s) links; falls back to any other link, and file URLs only as a last resort.
    static func bestURL(in candidates: [URL]) -> URL? {
        candidates.first(where: \.isWebURL)
            ?? candidates.first(where: { !$0.isFileURL })
            ?? candidates.first
    }

    static func preview(_ text: String) -> String {
        let flat = text.replacingOccurrences(of: "\n", with: " ")
        return flat.count > 200 ? String(flat.prefix(200)) + "…" : flat
    }
}

/// A spinner with a short explanation and a seconds counter, so a long wait doesn't look stuck.
private struct WaitingView: View {
    let title: String
    let detail: String
    @State private var start = Date.now

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 10) {
                ProgressView()
                Text(title)
                    .font(.headline)
                TimelineView(.periodic(from: start, by: 1)) { context in
                    Text(verbatim: "\(Int(context.date.timeIntervalSince(start))) s")
                        .font(.subheadline)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
            }
            Text(detail)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
    }
}

private extension URL {
    nonisolated var isWebURL: Bool {
        scheme?.lowercased() == "http" || scheme?.lowercased() == "https"
    }

    /// Used only to pick the waiting message; the server decides what gets analyzed.
    nonisolated var isYouTube: Bool {
        guard let host = host?.lowercased() else { return false }
        return host == "youtu.be" || host == "youtube.com" || host.hasSuffix(".youtube.com")
    }
}
