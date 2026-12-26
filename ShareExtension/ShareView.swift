import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct ShareView: View {
    let items: [NSExtensionItem]
    var onOpenApp: ((URL) -> Void)? = nil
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

    // Projects: nil while loading.
    @State private var projects: [ProjectChoice]?
    @State private var projectsLoadError: String?
    @State private var selectedProjects: Set<String> = []
    /// Projects this video was added to from this sheet (the server's list is in the link).
    @State private var addedProjects: Set<String> = []
    @State private var isUpdatingProjects = false
    @State private var projectsError: String?
    @State private var projectsMessage: String?
    @State private var newProjectName = ""

    // Channel / RSS feed subscription mode (when sharing a YouTube channel or subscribing a site feed)
    @State private var isChannelMode = false
    @State private var discoveredFeed: RssDiscoveredFeed?
    @State private var isDiscoveringFeed = false
    @State private var isSubscribingFeed = false
    @State private var subscribedFeed: RssFeed?
    @State private var rssError: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    let isChannel = isChannelMode || (content?.url?.absoluteString.isYouTubeChannelURL ?? false)
                    let isYT = content?.url?.isYouTube ?? true
                    Image(systemName: isChannel ? "dot.radiowaves.up.forward" : (isYT ? "play.rectangle.fill" : "globe"))
                        .font(.system(size: 56))
                        .foregroundStyle(isChannel ? Color(hex: 0x6D28FC) : (isYT ? .red : Color(hex: 0x0055EB)))

                    Text(isChannel ? L("Channel / RSS Feed") : (isYT ? L("Shared video") : L("Shared link")))
                        .font(.headline)

                    if let content {
                        Text(content.url?.absoluteString ?? L("No URL found"))
                            .font(.system(.body, design: .monospaced))
                            .textSelection(.enabled)
                            .padding()
                            .frame(maxWidth: .infinity)
                            .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 12))

                        if let url = content.url {
                            if isChannelMode || url.absoluteString.isYouTubeChannelURL {
                                rssChannelSection(for: url)
                            } else {
                                saveSection(for: url)
                            }
                        } else {
                            Text(L("Try sharing a link from your browser or video app."))
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                        }
                    } else {
                        ProgressView()
                    }

                    Text(AppVersion.label)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("appVersion")
                }
                .padding()
            }
            .navigationTitle("Brief4you")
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
                async let list: Void = loadProjects()
                if url.absoluteString.isYouTubeChannelURL {
                    isChannelMode = true
                    await discoverChannelFeed(url)
                } else {
                    await save(url)
                }
                await list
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
            AppGroup.markExternalMutation()
            saveState = .saved(result.link, isNew: result.isNew)
        } catch LinksAPI.APIError.signedOut {
            saveState = .signedOut
        } catch {
            saveState = .failed(LinksAPI.message(for: error))
        }
    }

    private func loadProjects() async {
        guard LinksAPI.hasCredentials else { return }
        projectsLoadError = nil
        do {
            projects = try await LinksAPI.projects().map(\.choice)
        } catch {
            projectsLoadError = LinksAPI.message(for: error)
        }
    }

    private func createProject(_ name: String) async {
        isUpdatingProjects = true
        projectsError = nil
        defer { isUpdatingProjects = false }
        do {
            let project = try await LinksAPI.createProject(name: name)
            var list = projects ?? []
            list.append(project.choice)
            projects = list.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            selectedProjects.insert(project.id)
            newProjectName = ""
        } catch {
            projectsError = LinksAPI.message(for: error)
        }
    }

    /// Adds the video to the ticked projects, one by one. It only adds: the video stays in
    /// the projects it was already in.
    private func addToProjects(_ link: SavedLink) async {
        isUpdatingProjects = true
        projectsError = nil
        projectsMessage = nil
        defer { isUpdatingProjects = false }
        let chosen = (projects ?? []).filter { selectedProjects.contains($0.id) }
        guard !chosen.isEmpty else { return }
        do {
            // One atomic call: all chosen projects are added, or none if one was deleted meanwhile.
            // Keep the current `saveState` so the displayed analysis summary stays visible.
            let updated = try await LinksAPI.addProjects(linkID: link.id, projectIDs: chosen.map(\.id))
            addedProjects.formUnion(updated.projectIDs)
            selectedProjects.subtract(chosen.map(\.id))
            let names = chosen.map(\.name).formatted(.list(type: .and).locale(AppLanguage.current.locale))
            projectsMessage = L("Added to \(names) ✓")
        } catch {
            projectsError = LinksAPI.message(for: error)
            if case LinksAPI.APIError.notFound = error {
                // A chosen project no longer exists: refresh the list and keep the choices that still do.
                await loadProjects()
                let remaining = Set((projects ?? []).map(\.id))
                if projects != nil, !chosen.allSatisfy({ remaining.contains($0.id) }) {
                    projectsError = L("A project was deleted meanwhile, so nothing was added. Check your choice and try again.")
                }
                selectedProjects.formIntersection(remaining)
            }
        }
    }

    private func discoverChannelFeed(_ url: URL) async {
        guard LinksAPI.hasCredentials else {
            saveState = .signedOut
            return
        }
        isDiscoveringFeed = true
        rssError = nil
        defer { isDiscoveringFeed = false }
        do {
            discoveredFeed = try await LinksAPI.discoverFeeds(url: url.absoluteString).first
        } catch LinksAPI.APIError.signedOut {
            saveState = .signedOut
        } catch {
            rssError = LinksAPI.message(for: error)
        }
    }

    private func subscribeChannelFeed(_ url: URL) async {
        guard LinksAPI.hasCredentials else {
            saveState = .signedOut
            return
        }
        isSubscribingFeed = true
        rssError = nil
        defer { isSubscribingFeed = false }
        do {
            let feed = try await LinksAPI.createRssFeed(
                url: discoveredFeed?.feedURL ?? url.absoluteString,
                title: discoveredFeed?.title,
                projectIDs: Array(selectedProjects)
            )
            AppGroup.markExternalMutation()
            subscribedFeed = feed
        } catch {
            rssError = LinksAPI.message(for: error)
        }
    }

    @ViewBuilder
    private func rssChannelSection(for url: URL) -> some View {
        if case .signedOut = saveState {
            VStack(spacing: 10) {
                Label(L("Open Brief4you to sign in."), systemImage: "person.crop.circle.badge.exclamationmark")
                    .font(.headline)
                Text(L("Sign in once with your Google account in the app, then share the channel again."))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
        } else if let feed = subscribedFeed {
            VStack(spacing: 12) {
                Label(L("Subscribed to “\(feed.title)” ✓"), systemImage: "checkmark.circle.fill")
                    .font(.headline)
                    .foregroundStyle(.green)
                    .multilineTextAlignment(.center)
                Text(L("New videos and posts from this feed will automatically arrive in Brief4you for your scheduled podcasts."))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .padding()
            .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
        } else {
            VStack(spacing: 14) {
                if isDiscoveringFeed {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text(L("Discovering RSS feed…"))
                    }
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                } else if let disc = discoveredFeed {
                    VStack(spacing: 4) {
                        Text(disc.title)
                            .font(.headline)
                        Text(L("\(disc.weekTotal) items published in the last 7 days"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                VStack(alignment: .leading, spacing: 10) {
                    Text(L("Connect to projects (for podcasts)"))
                        .font(.headline)
                    if let projects {
                        if !projects.isEmpty {
                            ProjectChecklist(
                                projects: projects,
                                selection: $selectedProjects,
                                locked: [],
                                isDisabled: isUpdatingProjects || isSubscribingFeed
                            )
                        }
                        NewProjectField(name: $newProjectName, isBusy: isUpdatingProjects || isSubscribingFeed) { name in
                            await createProject(name)
                        }
                    } else {
                        ProgressView()
                    }
                }
                .padding()
                .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))

                if let rssError {
                    Text(rssError)
                        .font(.footnote)
                        .foregroundStyle(.red)
                }

                Button {
                    Task { await subscribeChannelFeed(url) }
                } label: {
                    HStack(spacing: 8) {
                        if isSubscribingFeed { ProgressView().tint(.white) }
                        Text(L("Subscribe to RSS feed"))
                            .fontWeight(.semibold)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 4)
                }
                .buttonStyle(.borderedProminent)
                .tint(Color(hex: 0x6D28FC))
                .disabled(isSubscribingFeed || isDiscoveringFeed)
            }
        }
    }

    private func retryAnalysis(_ link: SavedLink, id: String) async {
        saveState = .reanalyzing(link)
        retryAnalysisError = nil
        do {
            let updated = try await LinksAPI.analyze(id: id) ?? link
            AppGroup.markExternalMutation()
            saveState = .saved(updated, isNew: true)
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
            } else if url.isWebURL {
                WaitingView(
                    title: L("Analyzing webpage…"),
                    detail: L("Reading the article and creating a summary. This usually takes 5–15 seconds, up to 2 minutes if the server is waking up.")
                )
            } else {
                WaitingView(title: L("Saving…"), detail: L("The server may take up to a minute to wake up."))
            }
            projectsSection(nil)
        case .reanalyzing:
            WaitingView(title: L("Analyzing video…"), detail: L("This usually takes 5–15 seconds."))
        case .saved(let link, let isNew):
            savedView(link, isNew: isNew)
        case .signedOut:
            VStack(spacing: 10) {
                Label(L("Open Brief4you to sign in."), systemImage: "person.crop.circle.badge.exclamationmark")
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

            // Offer a direct button to open the video in Brief4you with chapters & summary ready.
            if let link, link.isVideo {
                Button {
                    if let url = URL(string: "\(Config.authCallbackScheme)://video/\(link.id)") {
                        onOpenApp?(url)
                    }
                } label: {
                    Label(L("Open in Brief4you to watch & chat"), systemImage: "play.circle.fill")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 4)
                }
                .buttonStyle(.borderedProminent)
                .tint(Color(hex: 0x0055EB))
                .accessibilityIdentifier("openAppButton")
            }

            if let link {
                projectsSection(link)
            }

            if let link, !link.isVideo, let pageURL = content?.url, pageURL.isWebURL {
                Button {
                    isChannelMode = true
                    Task { await discoverChannelFeed(pageURL) }
                } label: {
                    Label(L("Follow this site's RSS feed instead"), systemImage: "dot.radiowaves.up.forward")
                        .font(.footnote.weight(.semibold))
                }
                .buttonStyle(.bordered)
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

    /// "Add to projects": tick one or more projects (or none). Projects the video is already in
    /// stay ticked and can't be unticked here.
    @ViewBuilder
    private func projectsSection(_ link: SavedLink?) -> some View {
        let locked = Set(link?.projectIDs ?? []).union(addedProjects)
        let toAdd = selectedProjects.subtracting(locked)
        VStack(alignment: .leading, spacing: 10) {
            Text(L("Add to projects"))
                .font(.headline)
            if let projects {
                if projects.isEmpty {
                    Text(L("You have no projects yet. Create one to group videos and get a combined summary."))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                } else {
                    ProjectChecklist(
                        projects: projects,
                        selection: $selectedProjects,
                        locked: locked,
                        isDisabled: isUpdatingProjects
                    )
                }
                NewProjectField(name: $newProjectName, isBusy: isUpdatingProjects) { name in
                    await createProject(name)
                }
                if let projectsError {
                    Text(projectsError)
                        .font(.footnote)
                        .foregroundStyle(.red)
                        .accessibilityIdentifier("projectsErrorText")
                }
                if let projectsMessage {
                    Label(projectsMessage, systemImage: "checkmark.circle.fill")
                        .font(.subheadline)
                        .foregroundStyle(.green)
                }
                if link == nil {
                    Text(L("You can pick projects now: add them once the video is saved."))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                if !toAdd.isEmpty || link == nil {
                    Button {
                        if let link { Task { await addToProjects(link) } }
                    } label: {
                        if isUpdatingProjects {
                            ProgressView()
                        } else {
                            Text(toAdd.count <= 1 ? L("Add to project") : L("Add to \(toAdd.count) projects"))
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(link == nil || toAdd.isEmpty || isUpdatingProjects)
                    .frame(maxWidth: .infinity)
                    .accessibilityIdentifier("addToProjectsButton")
                }
            } else if let projectsLoadError {
                Text(projectsLoadError)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Button(L("Retry")) { Task { await loadProjects() } }
                    .buttonStyle(.bordered)
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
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
