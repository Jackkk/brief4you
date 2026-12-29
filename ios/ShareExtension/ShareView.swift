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
    /// True while the server is running the video's AI analysis in the background.
    @State private var isAnalyzingInBackground = false
    @State private var analysisPollTask: Task<Void, Never>?
    @State private var saveTask: Task<Void, Never>?
    @State private var isFinishing = false

    // Podcast queue ("Podcasts to be created").
    @State private var podcastQueueLinkIDs: Set<String> = []
    @State private var wantInPodcastQueue = false
    @State private var serverInPodcastQueue = false
    @State private var isUpdatingPodcastQueue = false
    @State private var podcastQueueError: String?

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
    @State private var showProjectsSheet = false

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
                VStack(spacing: 16) {
                    let isChannel = isChannelMode || (content?.url?.absoluteString.isYouTubeChannelURL ?? false)
                    if isChannel {
                        Image(systemName: "dot.radiowaves.up.forward")
                            .font(.system(size: 48))
                            .foregroundStyle(Theme.accent)
                        Text(L("Channel / RSS Feed"))
                            .font(.headline)
                    }

                    if let content {
                        if let url = content.url {
                            if isChannelMode || url.absoluteString.isYouTubeChannelURL {
                                rssChannelSection(for: url)
                            } else {
                                saveSection(for: url)
                            }
                        } else {
                            Text(L("No URL found"))
                                .font(.headline)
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
            .navigationBarTitleDisplayMode(.inline)
            .environment(\.locale, AppLanguage.current.locale)
            .toolbarBackground(.white, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .sheet(isPresented: $showProjectsSheet) {
                projectsSheetContent(currentSavedLink)
            }
            .toolbar {
                ToolbarItem(placement: .principal) {
                    if let url = Bundle(for: ShareViewController.self).url(forResource: "BrandWordmark", withExtension: "png"),
                       let uiImage = UIImage(contentsOfFile: url.path) {
                        Image(uiImage: uiImage)
                            .resizable()
                            .scaledToFit()
                            .frame(height: 26)
                            .accessibilityLabel("Brief4you")
                    } else {
                        Text(verbatim: "Brief4you")
                            .font(.title3.weight(.bold))
                            .foregroundStyle(Theme.violet)
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if isFinishing {
                        ProgressView()
                    } else {
                        Button(L("Done")) {
                            Task { await finishAndClose() }
                        }
                        .accessibilityIdentifier("shareDoneButton")
                    }
                }
            }
        }
        .onDisappear {
            analysisPollTask?.cancel()
            analysisPollTask = nil
        }
        .task {
            let found = await SharedContentReader.read(items)
            content = found
            if let url = found.url {
                async let list: Void = loadProjects()
                async let queue: Void = loadPodcastQueue()
                if url.absoluteString.isYouTubeChannelURL {
                    isChannelMode = true
                    await discoverChannelFeed(url)
                } else {
                    let task = Task { await save(url) }
                    saveTask = task
                    await task.value
                }
                _ = await (list, queue)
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
        isAnalyzingInBackground = false
        analysisPollTask?.cancel()
        analysisPollTask = nil
        do {
            let result = try await LinksAPI.save(url.absoluteString, analyzeInBackground: true)
            saveState = .saved(result.link, isNew: result.isNew)
            if let link = result.link {
                // If the user already ticked/created projects while the video was saving,
                // assign them automatically now that we have the link ID.
                if !selectedProjects.isEmpty {
                    await addToProjects(link)
                } else {
                    AppGroup.markExternalMutation()
                }
                if podcastQueueLinkIDs.contains(link.id) {
                    serverInPodcastQueue = true
                    wantInPodcastQueue = true
                } else if wantInPodcastQueue {
                    await syncPodcastQueue(link, want: true)
                }
                if link.isVideo && link.analysisStatus == .none {
                    isAnalyzingInBackground = true
                    startAnalysisPolling(linkID: link.id, isNew: result.isNew)
                }
            } else {
                AppGroup.markExternalMutation()
            }
        } catch LinksAPI.APIError.signedOut {
            saveState = .signedOut
        } catch {
            saveState = .failed(LinksAPI.message(for: error))
        }
    }

    private func startAnalysisPolling(linkID: String, isNew: Bool) {
        analysisPollTask?.cancel()
        analysisPollTask = Task {
            for _ in 0..<90 {
                try? await Task.sleep(for: .seconds(2))
                guard !Task.isCancelled else { return }
                do {
                    let fresh = try await LinksAPI.link(id: linkID)
                    guard !Task.isCancelled else { return }
                    if fresh.analysisStatus != .none {
                        isAnalyzingInBackground = false
                        saveState = .saved(fresh, isNew: isNew)
                        AppGroup.markExternalMutation()
                        return
                    }
                } catch {
                    // Transient network hiccup while polling: keep trying until cancelled.
                }
            }
            if !Task.isCancelled {
                isAnalyzingInBackground = false
            }
        }
    }

    private func loadPodcastQueue() async {
        guard LinksAPI.hasCredentials else { return }
        if let queue = try? await LinksAPI.podcastQueue() {
            podcastQueueLinkIDs = Set(queue.linkIDs)
            if case .saved(let link?, _) = saveState, podcastQueueLinkIDs.contains(link.id) {
                serverInPodcastQueue = true
                wantInPodcastQueue = true
            }
        }
    }

    private func syncPodcastQueue(_ link: SavedLink, want: Bool) async {
        guard want != serverInPodcastQueue else { return }
        isUpdatingPodcastQueue = true
        podcastQueueError = nil
        defer { isUpdatingPodcastQueue = false }
        do {
            let updated: PodcastQueue
            if want {
                updated = try await LinksAPI.addToPodcastQueue(linkIDs: [link.id])
            } else {
                updated = try await LinksAPI.removeFromPodcastQueue(linkID: link.id)
            }
            podcastQueueLinkIDs = Set(updated.linkIDs)
            serverInPodcastQueue = podcastQueueLinkIDs.contains(link.id)
            wantInPodcastQueue = serverInPodcastQueue
            AppGroup.markExternalMutation()
        } catch {
            podcastQueueError = LinksAPI.message(for: error)
            wantInPodcastQueue = serverInPodcastQueue
        }
    }

    /// Commits any pending project selections and podcast-queue choice before closing,
    /// without waiting for the background AI analysis to finish.
    private func finishAndClose() async {
        guard !isFinishing else { return }
        if isChannelMode {
            onDone()
            return
        }
        isFinishing = true
        defer { isFinishing = false }

        if let saveTask {
            await saveTask.value
        }

        if case .saved(let link?, _) = saveState {
            await flushPendingProjects()
            if projectsError != nil { return }
            if wantInPodcastQueue != serverInPodcastQueue {
                await syncPodcastQueue(link, want: wantInPodcastQueue)
                if podcastQueueError != nil { return }
            }
            AppGroup.markExternalMutation()
        }

        analysisPollTask?.cancel()
        analysisPollTask = nil
        onDone()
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
        projectsMessage = nil
        defer { isUpdatingProjects = false }
        do {
            let project = try await LinksAPI.createProject(name: name)
            var list = projects ?? []
            list.append(project.choice)
            projects = list.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            newProjectName = ""
            // If the video is already saved, assign it immediately so the ticked state matches the server.
            if case .saved(let savedLink, _) = saveState, let link = savedLink {
                let updated = try await LinksAPI.addProjects(linkID: link.id, projectIDs: [project.id])
                addedProjects.formUnion(updated.projectIDs)
                projectsMessage = L("Added to \(project.name) ✓")
            } else {
                selectedProjects.insert(project.id)
            }
            AppGroup.markExternalMutation()
        } catch {
            projectsError = LinksAPI.message(for: error)
        }
    }

    /// Saves any ticked projects that haven't been committed yet before closing or switching to the app.
    private func flushPendingProjects() async {
        guard case .saved(let savedLink, _) = saveState,
              let link = savedLink,
              !selectedProjects.isEmpty else { return }
        await addToProjects(link)
    }

    /// Adds the video to the ticked projects, one by one. It only adds: the video stays in
    /// the projects it was already in.
    private func addToProjects(_ link: SavedLink) async {
        let locked = Set(link.projectIDs).union(addedProjects)
        let pendingIDs = Array(selectedProjects.subtracting(locked))
        guard !pendingIDs.isEmpty else { return }
        isUpdatingProjects = true
        projectsError = nil
        projectsMessage = nil
        defer { isUpdatingProjects = false }
        let chosen = (projects ?? []).filter { pendingIDs.contains($0.id) }
        do {
            // One atomic call: all chosen projects are added, or none if one was deleted meanwhile.
            // Keep the current `saveState` so the displayed analysis summary stays visible.
            let updated = try await LinksAPI.addProjects(linkID: link.id, projectIDs: pendingIDs)
            AppGroup.markExternalMutation()
            addedProjects.formUnion(updated.projectIDs)
            selectedProjects.subtract(pendingIDs)
            if !chosen.isEmpty {
                let names = chosen.map(\.name).formatted(.list(type: .and).locale(AppLanguage.current.locale))
                projectsMessage = L("Added to \(names) ✓")
            }
        } catch {
            projectsError = LinksAPI.message(for: error)
            if case LinksAPI.APIError.notFound = error {
                // A chosen project no longer exists: refresh the list and keep the choices that still do.
                await loadProjects()
                let remaining = Set((projects ?? []).map(\.id))
                if projects != nil, !pendingIDs.allSatisfy({ remaining.contains($0) }) {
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
                    title: L("AI analysis in progress…"),
                    detail: L("You can select projects, add to podcasts to be created, and tap Done without waiting."),
                    steps: ArtisanStep.analysis(isPDF: false, isYouTube: true)
                )
            } else if url.isWebURL {
                WaitingView(
                    title: L("Analyzing webpage…"),
                    detail: L("Reading the article and creating a summary. This usually takes 5–15 seconds, up to 2 minutes if the server is waking up."),
                    steps: ArtisanStep.analysis(isPDF: false, isYouTube: false)
                )
            } else {
                WaitingView(
                    title: L("Saving…"),
                    detail: L("The server may take up to a minute to wake up."),
                    steps: ArtisanStep.analysis(isPDF: true, isYouTube: false)
                )
            }
            podcastQueueSection(nil)
            addToProjectButton(nil)
        case .reanalyzing:
            WaitingView(
                title: L("Analyzing video…"),
                detail: L("This usually takes 5–15 seconds."),
                steps: ArtisanStep.analysis(isPDF: false, isYouTube: url.isYouTube)
            )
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
                    let task = Task { await save(url) }
                    saveTask = task
                }
                .buttonStyle(.borderedProminent)
            }
        }
    }

    @ViewBuilder
    private func savedView(_ link: SavedLink?, isNew: Bool) -> some View {
        let isYT = content?.url?.isYouTube ?? (link?.isVideo ?? false)
        VStack(alignment: .leading, spacing: 14) {
            if isAnalyzingInBackground {
                WaitingView(
                    title: L("AI analysis in progress…"),
                    detail: L("You can select projects, add to podcasts to be created, and tap Done without waiting.")
                )
                .padding()
                .frame(maxWidth: .infinity)
                .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
                .accessibilityIdentifier("aiAnalysisOngoingBanner")
            } else if let title = link?.title, !title.isEmpty {
                HStack(alignment: .top, spacing: 10) {
                    if isYT || link?.isVideo == true {
                        YouTubeLogoBadge()
                            .padding(.top, 2)
                    } else {
                        Image(systemName: "globe")
                            .font(.title3)
                            .foregroundStyle(Theme.accent)
                            .padding(.top, 1)
                    }
                    Text(title)
                        .font(.title3.weight(.bold))
                        .foregroundStyle(Theme.text)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("sharedVideoTitle")
            }

            if !isAnalyzingInBackground && link?.analysisStatus != .error {
                Badge(
                    text: isNew ? L("Saved ✓") : L("Already in your library ✓"),
                    kind: .success
                )
            }

            // Offer a direct button to open the video in Brief4you with chapters & summary ready.
            if let link, link.isVideo {
                Button {
                    Task {
                        await flushPendingProjects()
                        if wantInPodcastQueue != serverInPodcastQueue {
                            await syncPodcastQueue(link, want: wantInPodcastQueue)
                        }
                        if let url = URL(string: "\(Config.authCallbackScheme)://video/\(link.id)") {
                            onOpenApp?(url)
                        }
                    }
                } label: {
                    Label(L("Open in Brief4you to watch & chat"), systemImage: "play.circle.fill")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 4)
                }
                .buttonStyle(.borderedProminent)
                .tint(Theme.accent)
                .accessibilityIdentifier("openAppButton")
            }

            if let link {
                addToProjectButton(link)
                podcastQueueSection(link)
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

    /// "Add to podcasts to be created": queues the video for the next podcast even before AI analysis finishes.
    @ViewBuilder
    private func podcastQueueSection(_ link: SavedLink?) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle(isOn: Binding(
                get: { wantInPodcastQueue },
                set: { newValue in
                    wantInPodcastQueue = newValue
                    if let link {
                        Task { await syncPodcastQueue(link, want: newValue) }
                    }
                }
            )) {
                Label(L("Add to podcasts to be created"), systemImage: "waveform.badge.plus")
                    .font(.headline)
            }
            .tint(Theme.accent)
            .disabled(isUpdatingPodcastQueue)
            .accessibilityIdentifier("addToPodcastQueueToggle")

            if isUpdatingPodcastQueue {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.mini)
                    Text(L("Updating podcast list…"))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            } else if serverInPodcastQueue {
                Label(L("In your podcasts to be created ✓"), systemImage: "checkmark.circle.fill")
                    .font(.footnote)
                    .foregroundStyle(.green)
            } else if wantInPodcastQueue {
                Text(L("Will be added to your podcasts to be created."))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                Text(L("Queue this video to include it in your next podcast."))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            if let podcastQueueError {
                Text(podcastQueueError)
                    .font(.footnote)
                    .foregroundStyle(.red)
                    .accessibilityIdentifier("podcastQueueErrorText")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
    }

    /// Compact "Add to project" button that opens the project picker sheet.
    @ViewBuilder
    private func addToProjectButton(_ link: SavedLink?) -> some View {
        let locked = Set(link?.projectIDs ?? []).union(addedProjects)
        let pending = selectedProjects.subtracting(locked)
        let count = locked.count + pending.count
        VStack(alignment: .leading, spacing: 6) {
            Button {
                showProjectsSheet = true
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "folder.badge.plus")
                        .font(.subheadline.weight(.semibold))
                    Text(L("Add to project"))
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    if count > 0 {
                        Text("\(count)")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Theme.accentInk)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 2)
                            .background(Theme.accentSoft, in: Capsule())
                    }
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity)
                .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("openProjectsSheetButton")

            if let projectsMessage {
                Label(projectsMessage, systemImage: "checkmark.circle.fill")
                    .font(.footnote)
                    .foregroundStyle(.green)
                    .padding(.horizontal, 4)
            }
        }
    }

    private var currentSavedLink: SavedLink? {
        if case .saved(let link, _) = saveState {
            return link
        }
        return nil
    }

    /// Sheet containing the project checklist and "Create project" field.
    @ViewBuilder
    private func projectsSheetContent(_ link: SavedLink?) -> some View {
        let locked = Set(link?.projectIDs ?? []).union(addedProjects)
        let toAdd = selectedProjects.subtracting(locked)
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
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
                            .tint(Theme.accent)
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
                .padding()
            }
            .navigationTitle(L("Add to projects"))
            .navigationBarTitleDisplayMode(.inline)
            .environment(\.locale, AppLanguage.current.locale)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("Done")) { showProjectsSheet = false }
                }
            }
        }
        .presentationDetents([.medium, .large])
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

/// Compact YouTube play-button badge shown to the left of the video title.
private struct YouTubeLogoBadge: View {
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(Color(hex: 0xFF0000))
                .frame(width: 30, height: 21)
            Image(systemName: "play.fill")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(.white)
                .offset(x: 0.75)
        }
        .accessibilityLabel("YouTube")
    }
}

/// A spinner with a short explanation and a seconds counter, so a long wait doesn't look stuck.
private struct WaitingView: View {
    let title: String
    let detail: String
    var steps: [ArtisanStep]? = nil
    @State private var start = Date.now

    var body: some View {
        VStack(spacing: 10) {
            if let steps, !steps.isEmpty {
                ArtisanProgressView(steps: steps, size: 44)
                HStack(spacing: 6) {
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    TimelineView(.periodic(from: start, by: 1)) { context in
                        Text(verbatim: "· \(Int(context.date.timeIntervalSince(start))) s")
                            .font(.caption)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                }
            } else {
                HStack(spacing: 8) {
                    ProgressView()
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                    TimelineView(.periodic(from: start, by: 1)) { context in
                        Text(verbatim: "\(Int(context.date.timeIntervalSince(start))) s")
                            .font(.caption)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                }
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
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
