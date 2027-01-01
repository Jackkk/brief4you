import SwiftUI
import UIKit

/// The "Podcast" tab: pick a project, tick videos and documents, choose voices and length, create the podcast
/// with Google or Fish Audio; below, the user's podcasts with a play button.
struct PodcastView: View {
    @Environment(AppModel.self) private var model
    let podcasts: PodcastModel
    let projects: ProjectsModel
    let library: LibraryModel

    var body: some View {
        if let error = podcasts.error {
            ErrorBanner(message: error) { podcasts.error = nil }
        }

        if podcasts.isQueueOpen {
            PodcastProjectView(project: nil, podcasts: podcasts, library: library)
        } else if let id = podcasts.openProjectID, let project = projects.projects.first(where: { $0.id == id }) {
            PodcastProjectView(project: project, podcasts: podcasts, library: library)
        } else {
            topicPodcastButton
            projectPicker
            PodcastScheduleCardView(projects: projects.projects) {
                await podcasts.load(model)
            }
            PodcastList(title: L("Your podcasts"), items: podcasts.podcasts, podcasts: podcasts, showsProject: true)
            RssFeedCard()
        }

        Color.clear.frame(height: 0)
            .alert(
                L("Retry and maybe pay twice?"),
                isPresented: Binding(get: { podcasts.retryToConfirm != nil }, set: { if !$0 { podcasts.retryToConfirm = nil } }),
                presenting: podcasts.retryToConfirm
            ) { podcast in
                Button(L("Retry anyway")) {
                    Task { await podcasts.retry(podcast, acceptRecharge: true, model) }
                }
                Button(L("Cancel"), role: .cancel) {}
            } message: { podcast in
                Text(L("\(podcast.provider.name) didn't answer in time, so it may already have billed that step. Retrying sends it again and may be billed a second time. Work already saved is reused."))
            }
            .task {
                await podcasts.load(model)
                if !projects.hasLoaded { await projects.load(model) }
                if !library.hasLoaded { await library.load(model) }
            }
    }

    @ViewBuilder
    private var topicPodcastButton: some View {
        Button {
            podcasts.startTopicWithVoice = false
            podcasts.showTopicSheet = true
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "mic.badge.plus")
                    .font(.title3)
                    .foregroundStyle(Theme.violet)
                VStack(alignment: .leading, spacing: 2) {
                    Text(L("Podcast on anything"))
                        .fontWeight(.semibold)
                        .foregroundStyle(Theme.text)
                    Text(L("Type or speak a topic to create an episode on the fly."))
                        .font(.caption)
                        .foregroundStyle(Theme.muted)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Theme.muted)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .listBox()
        .accessibilityIdentifier("topicPodcastButton")
    }

    @ViewBuilder
    private var projectPicker: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(L("Create a podcast"))
                .font(.headline)
            Text(L("Choose a project, tick the videos and documents to talk about, then pick the voices and the length."))
                .font(.subheadline)
                .foregroundStyle(Theme.muted)
        }

        if let queue = podcasts.queue, !queue.items.isEmpty {
            Button {
                podcasts.isQueueOpen = true
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "waveform.badge.plus")
                        .font(.title3)
                        .foregroundStyle(Theme.accent)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(L("Podcasts to be created"))
                            .fontWeight(.semibold)
                            .foregroundStyle(Theme.accent)
                        let readyCount = queue.items.filter { $0.link.canFeedPodcast }.count
                        let total = queue.items.count
                        Text(readyCount == total
                             ? (total == 1 ? L("1 item ready") : L("\(total) items ready"))
                             : L("\(readyCount) of \(total) ready"))
                            .font(.caption)
                            .foregroundStyle(Theme.muted)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Theme.muted)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .listBox()
            .accessibilityIdentifier("podcastQueueCard")
        }

        if !projects.hasLoaded {
            if projects.isLoading {
                HStack(spacing: 8) {
                    ProgressView()
                    Text(L("Loading…"))
                }
                .font(.subheadline)
                .foregroundStyle(Theme.muted)
            }
        } else if projects.projects.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text(L("A podcast is made from the videos and documents of a project. Create a project first."))
                    .foregroundStyle(Theme.muted)
                Button(L("Go to Projects")) { model.page = .projects }
                    .buttonStyle(.web(.secondary, small: true))
            }
        } else {
            VStack(spacing: 0) {
                ForEach(Array(projects.projects.enumerated()), id: \.element.id) { index, project in
                    if index > 0 {
                        Divider().overlay(Theme.border)
                    }
                    projectRow(project)
                }
            }
            .listBox()
        }
    }

    private func projectRow(_ project: Project) -> some View {
        Button {
            podcasts.openProjectID = project.id
        } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(project.name)
                        .fontWeight(.semibold)
                        .foregroundStyle(Theme.accent)
                        .multilineTextAlignment(.leading)
                    Text(podcastCount(project))
                        .font(.caption)
                        .foregroundStyle(Theme.muted)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Theme.muted)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("podcastProject-\(project.name)")
    }

    /// "4 videos · 3 analysed · 2 podcasts".
    private func podcastCount(_ project: Project) -> String {
        let count = podcasts.podcasts(of: project.id).count
        let made = count == 0 ? nil : (count == 1 ? L("1 podcast") : L("\(count) podcasts"))
        return ([ProjectText.counts(project, links: library.links)] + [made].compactMap { $0 }).joined(separator: " · ")
    }
}

// MARK: - A project's page (or the "Podcasts to be created" queue when project == nil)

private struct PodcastProjectView: View {
    @Environment(AppModel.self) private var model
    let project: Project?
    let podcasts: PodcastModel
    let library: LibraryModel

    private var selectionKey: String {
        project?.id ?? PodcastModel.queueSelectionKey
    }

    private var videos: [SavedLink] {
        if let project {
            return library.links.filter { $0.projectIDs.contains(project.id) }
        }
        let queued = podcasts.queue?.items ?? []
        let byID = Dictionary(uniqueKeysWithValues: library.links.map { ($0.id, $0) })
        return queued.map { byID[$0.linkID] ?? $0.link }
    }

    private var hasDocuments: Bool { videos.contains(where: \.isPDF) }

    /// Only videos with an AI analysis, and PDFs with a summary or readable text, can be talked about.
    private var usable: [SavedLink] {
        videos.filter(Self.isUsable)
    }

    private var selection: Binding<Set<String>> {
        Binding(
            get: { podcasts.selection(for: selectionKey) },
            set: { podcasts.setSelection($0, for: selectionKey) }
        )
    }

    var body: some View {
        Button {
            if project == nil {
                podcasts.isQueueOpen = false
            } else {
                podcasts.openProjectID = nil
            }
        } label: {
            Label(L("All podcasts"), systemImage: "chevron.left")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(Theme.accent)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("backToPodcasts")

        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 4) {
                Text(project?.name ?? L("Podcasts to be created"))
                    .font(.title3.bold())
                    .accessibilityIdentifier("podcastProjectTitle")
                if let project {
                    Text(ProjectText.counts(project, links: library.links))
                        .font(.subheadline)
                        .foregroundStyle(Theme.muted)
                } else {
                    Text(SourceText.items(videos))
                        .font(.subheadline)
                        .foregroundStyle(Theme.muted)
                }
            }
            Spacer()
            if project == nil, !videos.isEmpty {
                Button(L("Clear")) {
                    Task { await podcasts.clearQueue(model) }
                }
                .buttonStyle(.web(.secondary, small: true))
                .accessibilityIdentifier("clearPodcastQueueButton")
            }
        }

        videoSection
        optionsCard

        if let project {
            PodcastList(
                title: L("Podcasts of this project"),
                items: podcasts.podcasts(of: project.id),
                podcasts: podcasts,
                showsProject: false
            )
        } else {
            PodcastList(
                title: L("Your podcasts"),
                items: podcasts.podcasts,
                podcasts: podcasts,
                showsProject: true
            )
        }

        Color.clear.frame(height: 0)
            .task(id: selectionKey) {
                if project == nil, podcasts.selection(for: selectionKey).isEmpty {
                    // Pre-tick all ready items in the podcast queue.
                    podcasts.setSelection(Set(usable.map(\.id)), for: selectionKey)
                } else {
                    // Forget ticks of videos that left the project/queue or lost their analysis.
                    let kept = podcasts.selection(for: selectionKey).intersection(usable.map(\.id))
                    podcasts.setSelection(kept, for: selectionKey)
                }
            }
    }

    @ViewBuilder
    private var videoSection: some View {
        HStack {
            Text(hasDocuments ? L("Videos and documents") : L("Videos"))
                .font(.headline)
            Spacer()
            if !usable.isEmpty {
                let allTicked = selection.wrappedValue.count == usable.count
                Button(allTicked ? L("Untick all") : L("Tick all")) {
                    selection.wrappedValue = allTicked ? [] : Set(usable.map(\.id))
                }
                .buttonStyle(.web(.secondary, small: true))
                .accessibilityIdentifier("tickAllVideos")
            }
        }
        .padding(.top, 4)

        if videos.isEmpty {
            Text(library.hasLoaded
                 ? L("Nothing in this project yet. Add videos or PDFs in the Projects tab, or share a video.")
                 : L("Loading…"))
                .foregroundStyle(Theme.muted)
        } else {
            VideoChecklist(videos: videos, selection: selection, isUsable: Self.isUsable)
        }
    }

    private var optionsCard: some View {
        let tickedLinks = usable.filter { selection.wrappedValue.contains($0.id) }
        let ticked = tickedLinks.count
        let tickedDocuments = tickedLinks.filter(\.isPDF).count
        return VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                Text(L("Voices"))
                    .font(.subheadline.weight(.semibold))
                Picker(L("Voices"), selection: Bindable(podcasts).style) {
                    ForEach(Podcast.Style.allCases, id: \.self) { style in
                        Text(style.label).tag(style)
                    }
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("voicesPicker")
            }

            VStack(alignment: .leading, spacing: 6) {
                Text(L("Length"))
                    .font(.subheadline.weight(.semibold))
                Picker(L("Length"), selection: Bindable(podcasts).minutes) {
                    ForEach(Podcast.lengths, id: \.self) { minutes in
                        Text(L("\(minutes) min")).tag(minutes)
                    }
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("lengthPicker")
            }
            .onChange(of: podcasts.minutes) { podcasts.choicesChanged() }
            .onChange(of: podcasts.style) { podcasts.choicesChanged() }

            VStack(alignment: .leading, spacing: 6) {
                Text(L("Podcast language"))
                    .font(.subheadline.weight(.semibold))
                let selectedLanguage = podcasts.effectiveLanguage(model)
                Menu {
                    ForEach(Podcast.SpokenLanguage.allCases) { lang in
                        Button {
                            podcasts.spokenLanguage = lang
                            podcasts.choicesChanged()
                        } label: {
                            if selectedLanguage == lang {
                                Label(lang.displayLabel, systemImage: "checkmark")
                            } else {
                                Text(lang.displayLabel)
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 8) {
                        Text(selectedLanguage.displayLabel)
                            .font(.subheadline.weight(.medium))
                        Spacer()
                        Text(L("Native voices"))
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(Theme.violet)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(Theme.violetBackground, in: Capsule())
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Theme.muted)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .foregroundStyle(Theme.text)
                    .background(Theme.background, in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.border))
                }
                .accessibilityIdentifier("podcastLanguagePicker")
            }

            if let pending = podcasts.pending {
                confirmation(pending)
            } else {
                VStack(spacing: 8) {
                    ForEach(Podcast.Provider.allCases, id: \.self) { provider in
                        createButton(provider, disabled: ticked == 0 || podcasts.working != nil)
                    }
                }
            }

            if let working = podcasts.working, podcasts.pending == nil {
                Text(L("One podcast at a time: wait until “\(working.title)” is ready."))
                    .font(.caption)
                    .foregroundStyle(Theme.muted)
                    .accessibilityIdentifier("podcastBusyHint")
            }

            if let budget = podcasts.options?.budget?.text, podcasts.pending == nil {
                Text(budget)
                    .font(.caption)
                    .foregroundStyle(Theme.muted)
                    .accessibilityIdentifier("podcastBudget")
            }

            if let error = podcasts.createError {
                Text(error)
                    .font(.subheadline)
                    .foregroundStyle(Theme.danger)
                    .accessibilityIdentifier("createPodcastError")
            } else if podcasts.pending != nil {
                EmptyView()
            } else if ticked == 0 {
                Text(usable.isEmpty
                     ? (hasDocuments
                        ? L("Nothing here can be used yet: videos need an AI analysis, and scanned PDFs need their summary.")
                        : L("None of these videos has an AI analysis yet, so there is nothing to talk about."))
                     : (hasDocuments ? L("Tick at least one video or document.") : L("Tick at least one video.")))
                    .font(.caption)
                    .foregroundStyle(Theme.muted)
            } else {
                Text(SourceText.ticked(videos: ticked - tickedDocuments, documents: tickedDocuments))
                    .font(.caption)
                    .foregroundStyle(Theme.muted)
            }
        }
        .card()
    }

    private func createButton(_ provider: Podcast.Provider, disabled: Bool) -> some View {
        let isCreating = podcasts.creatingWith == provider
        let info = podcasts.options?.info(provider)
        let unavailable = info.map { !$0.available } ?? false
        return VStack(alignment: .leading, spacing: 4) {
            Button {
                Task {
                    await podcasts.estimate(with: provider, projectID: project?.id,
                                            videos: usable.map(\.id).filter(selection.wrappedValue.contains), model)
                }
            } label: {
                HStack(spacing: 8) {
                    if isCreating {
                        ProgressView().tint(.white)
                    }
                    Text(provider == .google ? L("Create podcast with Google") : L("Create podcast with Fish Audio"))
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.primary)
            .disabled(disabled || unavailable || podcasts.creatingWith != nil)
            .accessibilityIdentifier("createPodcast-\(provider.rawValue)")

            if unavailable {
                Text(L("\(provider.name) isn't set up on the server yet."))
                    .font(.caption)
                    .foregroundStyle(Theme.muted)
                    .accessibilityIdentifier("providerUnavailable-\(provider.rawValue)")
            }
        }
    }

    /// The estimate, shown before anything is spent: "Create podcast" or "Cancel".
    private func confirmation(_ pending: PodcastModel.Pending) -> some View {
        let provider = pending.request.provider
        let ids = Set(pending.request.linkIDs)
        let documents = library.links.filter { ids.contains($0.id) && $0.isPDF }.count
        return VStack(alignment: .leading, spacing: 10) {
            Text(provider == .google ? L("Podcast with Google") : L("Podcast with Fish Audio"))
                .font(.subheadline.weight(.semibold))
            Text([SourceText.items(videos: ids.count - documents, documents: documents), L("\(pending.request.minutes) min"),
                  pending.request.style.label, Podcast.SpokenLanguage.from(pending.request.language).label].joined(separator: " · "))
                .font(.caption)
                .foregroundStyle(Theme.muted)
            Text(pending.estimate.costText)
                .font(.subheadline)
                .accessibilityIdentifier("podcastEstimate")
            if let planned = pending.estimate.plannedLengthText {
                Text(planned)
                    .font(.caption)
                    .foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("podcastPlannedLength")
            }
            if let warning = pending.estimate.lengthWarning {
                Label(warning, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(Theme.attention)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("podcastLengthWarning")
            }
            if let budget = pending.estimate.budget?.text {
                Text(budget)
                    .font(.caption)
                    .foregroundStyle(Theme.muted)
            }
            HStack(spacing: 8) {
                Button {
                    Task { await podcasts.confirm(model) }
                } label: {
                    HStack(spacing: 8) {
                        if podcasts.creatingWith != nil {
                            ProgressView().tint(.white)
                        }
                        Text(L("Create podcast"))
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.primary)
                .disabled(podcasts.creatingWith != nil)
                .accessibilityIdentifier("confirmPodcast")
                Button(L("Cancel")) { podcasts.cancelPending() }
                    .buttonStyle(.web(.secondary, small: false))
                    .disabled(podcasts.creatingWith != nil)
                    .accessibilityIdentifier("cancelPodcast")
            }
        }
        .padding(12)
        .background(Theme.noticeBackground, in: RoundedRectangle(cornerRadius: 8))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("podcastConfirmation")
    }

    static func isUsable(_ link: SavedLink) -> Bool { link.canFeedPodcast }
}

/// Tick boxes for the videos and documents of a project. Those that can't be used are shown but can't be ticked.
private struct VideoChecklist: View {
    let videos: [SavedLink]
    @Binding var selection: Set<String>
    let isUsable: (SavedLink) -> Bool

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(videos.enumerated()), id: \.element.id) { index, video in
                if index > 0 {
                    Divider().overlay(Theme.border)
                }
                row(video)
            }
        }
        .listBox()
    }

    private func row(_ video: SavedLink) -> some View {
        let usable = isUsable(video)
        let isOn = usable && selection.contains(video.id)
        let name = video.displayName
        return Button {
            if isOn { selection.remove(video.id) } else { selection.insert(video.id) }
        } label: {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: isOn ? "checkmark.square.fill" : "square")
                    .font(.title3)
                    .foregroundStyle(isOn ? Theme.accent : Theme.muted.opacity(usable ? 1 : 0.5))
                VStack(alignment: .leading, spacing: 2) {
                    if video.isPDF {
                        Label {
                            Text(name)
                        } icon: {
                            Image(systemName: "doc.text")
                                .accessibilityLabel(L("PDF"))
                        }
                        .foregroundStyle(usable ? Theme.text : Theme.muted)
                        .multilineTextAlignment(.leading)
                        .lineLimit(3)
                    } else {
                        Text(name)
                            .foregroundStyle(usable ? Theme.text : Theme.muted)
                            .multilineTextAlignment(.leading)
                            .lineLimit(3)
                    }
                    if let note = note(video, usable: usable) {
                        Text(note)
                            .font(.caption)
                            .foregroundStyle(Theme.muted)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!usable)
        .accessibilityIdentifier("podcastVideo-\(name)")
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private func note(_ link: SavedLink, usable: Bool) -> String? {
        if link.isPDF {
            if usable {
                let summarised = link.analysisStatus == .done || !(link.analysis?.sections.isEmpty ?? true)
                return summarised ? nil : L("No AI summary yet: its text will be used.")
            }
            return link.analysisStatus == .error
                ? L("Summary failed: can't be used")
                : L("Scanned PDF without a summary: summarise it first in the Links tab.")
        }
        guard !usable else { return nil }
        return link.analysisStatus == .error ? L("Analysis failed: can't be used") : L("No AI analysis: can't be used")
    }
}

// MARK: - Podcasts

/// A heading and the podcasts, newest first.
private struct PodcastList: View {
    let title: String
    let items: [Podcast]
    let podcasts: PodcastModel
    let showsProject: Bool

    var body: some View {
        Text(title)
            .font(.headline)
            .padding(.top, 8)

        if !podcasts.hasLoaded {
            if podcasts.isLoading {
                HStack(spacing: 8) {
                    ProgressView()
                    Text(L("Loading…"))
                }
                .font(.subheadline)
                .foregroundStyle(Theme.muted)
            }
        } else if items.isEmpty {
            Text(showsProject
                 ? L("No podcasts yet. Choose a project above to create one.")
                 : L("No podcasts for this project yet."))
                .foregroundStyle(Theme.muted)
        } else {
            VStack(spacing: 0) {
                ForEach(Array(items.enumerated()), id: \.element.id) { index, podcast in
                    if index > 0 {
                        Divider().overlay(Theme.border)
                    }
                    PodcastRow(podcast: podcast, podcasts: podcasts, showsProject: showsProject)
                }
            }
            .listBox()
        }
    }
}

/// One podcast: play button, title, details, progress or error, cost, and a menu.
private struct PodcastRow: View {
    @Environment(AppModel.self) private var model
    let podcast: Podcast
    let podcasts: PodcastModel
    let showsProject: Bool

    @State private var confirmDelete = false
    @State private var showMore = false
    @State private var celebrate = false
    @State private var sourceToSave: Podcast.SourceItem?
    @State private var savedSourceURLs: Set<String> = []

    private var linkSources: [Podcast.SourceItem] {
        podcast.sources.filter { !$0.isTopic && !$0.url.isEmpty }
    }

    private var player: PodcastPlayer { model.player }
    private var isCurrent: Bool { player.track?.id == podcast.id }
    private var downloadProgress: Double? { podcasts.downloads[podcast.id] }
    private var hasActiveNotice: Bool {
        podcast.isWorking || podcast.status == .failed || downloadProgress != nil || podcasts.downloadErrors[podcast.id] != nil
    }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            playButton
                .overlay {
                    SparkBurstView(isActive: $celebrate, tier: .celebration)
                }
                .onChange(of: podcast.status) { oldStatus, newStatus in
                    if oldStatus != .ready && newStatus == .ready && oldStatus != .failed {
                        celebrate = true
                    }
                }
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    if isCurrent {
                        Image(systemName: player.isPlaying ? "waveform" : "speaker.fill")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(Theme.accent)
                    }
                    Text(podcast.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(isCurrent ? Theme.accent : Theme.text)
                        .multilineTextAlignment(.leading)
                        .accessibilityIdentifier("podcastTitle")
                }

                if let prompt = podcast.topicPrompt, !prompt.isEmpty {
                    Text(L("Prompt: “\(prompt)”"))
                        .font(.caption)
                        .italic()
                        .foregroundStyle(Theme.muted)
                        .lineLimit(showMore ? nil : 2)
                }
                if podcast.searchFallback {
                    Text(L("Web search deactivated"))
                        .font(.caption2)
                        .foregroundStyle(Theme.muted)
                }

                HStack(spacing: 6) {
                    Text(dateLine)
                        .font(.caption)
                        .foregroundStyle(Theme.muted)
                        .lineLimit(1)

                    Button {
                        withAnimation(.easeInOut(duration: 0.18)) { showMore.toggle() }
                    } label: {
                        HStack(spacing: 3) {
                            Text(showMore ? L("Less") : L("More"))
                            Image(systemName: showMore ? "chevron.up" : "chevron.down")
                                .font(.system(size: 8, weight: .bold))
                        }
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(showMore ? .white : Theme.violet)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2.5)
                        .background(showMore ? Theme.violet : Theme.violetBackground, in: Capsule())
                        .overlay(Capsule().stroke(Theme.violet.opacity(0.3)))
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("podcastMoreToggle")
                }

                if hasActiveNotice && !showMore {
                    statusLine
                }

                if showMore {
                    VStack(alignment: .leading, spacing: 4) {
                        Divider().overlay(Theme.border.opacity(0.7))
                            .padding(.vertical, 2)
                        Text(PodcastText.details(podcast))
                            .font(.caption)
                            .foregroundStyle(Theme.muted)
                        lengthLine
                        statusLine
                        Text(PodcastText.cost(podcast))
                            .font(.caption)
                            .foregroundStyle(Theme.muted)
                            .accessibilityIdentifier("podcastCost")
                        if let note = PodcastText.costNote(podcast) {
                            Text(note)
                                .font(.caption2)
                                .foregroundStyle(podcast.cost?.uncertain == true ? Theme.danger : Theme.muted)
                        }
                        if !linkSources.isEmpty {
                            Divider().overlay(Theme.border.opacity(0.7))
                                .padding(.vertical, 2)
                            Text(L("Sources (\(linkSources.count))"))
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(Theme.text)
                            VStack(alignment: .leading, spacing: 6) {
                                ForEach(linkSources) { source in
                                    HStack(alignment: .center, spacing: 8) {
                                        Image(systemName: source.isVideo ? "play.rectangle.fill" : (source.type == "pdf" ? "doc.text" : "link"))
                                            .font(.caption)
                                            .foregroundStyle(source.isVideo ? .red : Theme.accent)
                                        if let dest = source.linkURL {
                                            Link(destination: dest) {
                                                Text(source.title.isEmpty ? source.url : source.title)
                                                    .font(.caption)
                                                    .foregroundStyle(Theme.text)
                                                    .lineLimit(2)
                                                    .multilineTextAlignment(.leading)
                                            }
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                        } else {
                                            Text(source.title.isEmpty ? source.url : source.title)
                                                .font(.caption)
                                                .foregroundStyle(Theme.text)
                                                .lineLimit(2)
                                                .frame(maxWidth: .infinity, alignment: .leading)
                                        }
                                        if source.isVideo {
                                            if savedSourceURLs.contains(source.url) {
                                                Image(systemName: "checkmark.circle.fill")
                                                    .font(.caption)
                                                    .foregroundStyle(Theme.success)
                                            } else {
                                                Button {
                                                    sourceToSave = source
                                                } label: {
                                                    Text(L("+ Library"))
                                                        .font(.caption2.weight(.semibold))
                                                        .foregroundStyle(Theme.accent)
                                                        .padding(.horizontal, 7)
                                                        .padding(.vertical, 3)
                                                        .background(Theme.accentSoft, in: Capsule())
                                                }
                                                .buttonStyle(.plain)
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            menu
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(isCurrent ? Theme.accentSoft.opacity(0.55) : .white)
        .overlay(alignment: .leading) {
            if isCurrent {
                Rectangle()
                    .fill(Theme.accent)
                    .frame(width: 3)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("podcastRow-\(podcast.id)")
        .sheet(item: $sourceToSave) { source in
            SavePodcastSourceSheet(
                source: source,
                defaultProjectID: podcast.projectID,
                onSaved: { savedSourceURLs.insert(source.url) }
            )
        }
        .confirmationDialog(L("Delete this podcast?"), isPresented: $confirmDelete, titleVisibility: .visible) {
            Button(L("Delete podcast"), role: .destructive) {
                Task { await podcasts.delete(podcast, player: player, model) }
            }
            Button(L("Cancel"), role: .cancel) {}
        } message: {
            Text(L("It is deleted from the server and from this iPhone."))
        }
    }

    private var dateLine: String {
        var parts: [String] = []
        if showsProject, let name = podcast.projectName, !name.isEmpty { parts.append(name) }
        if let date = podcast.createdAt { parts.append(date.appFormatted) }
        return parts.joined(separator: " · ")
    }

    /// "Shorter than asked: 2:04 of 5 min (41 %)", the reason, and the voices used.
    @ViewBuilder
    private var lengthLine: some View {
        if let result = PodcastText.lengthResult(podcast) {
            let isOff = result.verdict == .short || result.verdict == .long
            VStack(alignment: .leading, spacing: 2) {
                Label(result.text, systemImage: isOff ? "exclamationmark.triangle.fill" : "clock")
                    .font(.caption.weight(isOff ? .medium : .regular))
                    .foregroundStyle(isOff ? Theme.attention : Theme.muted)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(result.text)
                    .accessibilityIdentifier("podcastLength")
                if let explanation = result.explanation {
                    Text(explanation)
                        .font(.caption2)
                        .foregroundStyle(Theme.muted)
                        .accessibilityIdentifier("podcastLengthReason")
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        if let voices = PodcastText.voices(podcast) {
            Text(voices)
                .font(.caption2)
                .foregroundStyle(Theme.muted)
                .accessibilityIdentifier("podcastVoices")
        }
    }

    @ViewBuilder
    private var statusLine: some View {
        switch podcast.status {
        case .queued, .writing, .recording, .assembling:
            let work: ArtisanWork = {
                switch podcast.status {
                case .queued: return .digging
                case .writing: return .writing
                case .recording: return .recording
                case .assembling: return .assembling
                default: return .digging
                }
            }()
            HStack(spacing: 10) {
                VioletArtisanView(work: work, size: 40)
                VStack(alignment: .leading, spacing: 4) {
                    Text(PodcastText.status(podcast))
                        .font(.caption.weight(.medium))
                        .foregroundStyle(Theme.accent)
                    if let progress = podcast.progress {
                        ProgressView(value: progress)
                    } else {
                        ProgressView(value: nil as Double?)
                            .progressViewStyle(.linear)
                    }
                    Text(L("You can leave the app: the podcast is made on the server."))
                        .font(.caption2)
                        .foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .accessibilityIdentifier("podcastWorking")
        case .failed:
            VStack(alignment: .leading, spacing: 6) {
                Text(PodcastText.failure(podcast))
                    .font(.caption)
                    .foregroundStyle(Theme.danger)
                    .accessibilityIdentifier("podcastFailed")
                if podcast.canRetry {
                    Button {
                        Task { await podcasts.retry(podcast, model) }
                    } label: {
                        HStack(spacing: 6) {
                            if podcasts.retrying.contains(podcast.id) { ProgressView() }
                            Text(L("Retry"))
                        }
                    }
                    .buttonStyle(.web(.secondary, small: true))
                    .disabled(podcasts.retrying.contains(podcast.id))
                    .accessibilityIdentifier("retryPodcast")
                }
            }
        case .ready:
            if let progress = downloadProgress {
                VStack(alignment: .leading, spacing: 4) {
                    Text(L("Downloading to this iPhone…"))
                        .font(.caption.weight(.medium))
                        .foregroundStyle(Theme.accent)
                    ProgressView(value: progress)
                }
                .accessibilityIdentifier("podcastDownloading")
            } else if let error = podcasts.downloadErrors[podcast.id] {
                HStack(spacing: 8) {
                    Text(L("Download failed: \(error)"))
                        .font(.caption)
                        .foregroundStyle(Theme.danger)
                    Button(L("Retry")) { podcasts.download(podcast, model) }
                        .buttonStyle(.web(.secondary, small: true))
                }
                .accessibilityIdentifier("podcastDownloadFailed")
            } else if podcasts.isSaved(podcast) {
                Label(L("Saved on this iPhone"), systemImage: "checkmark.circle.fill")
                    .font(.caption)
                    .foregroundStyle(Theme.success)
                    .accessibilityIdentifier("podcastSaved")
            } else {
                Label(L("On the server: plays after downloading"), systemImage: "icloud")
                    .font(.caption)
                    .foregroundStyle(Theme.muted)
            }
        }
    }

    @ViewBuilder
    private var playButton: some View {
        let playing = isCurrent && player.isPlaying
        Button {
            podcasts.play(podcast, player: player, model)
        } label: {
            ZStack {
                Circle()
                    .fill(podcast.status == .ready ? Theme.accent : Theme.badgeBackground)
                if podcast.isWorking || downloadProgress != nil {
                    ProgressView()
                        .tint(podcast.status == .ready ? .white : Theme.muted)
                } else if podcast.status == .failed {
                    Image(systemName: "exclamationmark")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(Theme.danger)
                } else {
                    Image(systemName: playing ? "pause.fill" : "play.fill")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.white)
                        .offset(x: playing ? 0 : 1)
                }
            }
            .frame(width: 36, height: 36)
        }
        .buttonStyle(.plain)
        .disabled(podcast.status != .ready || downloadProgress != nil)
        .accessibilityLabel(playing ? L("Pause") : L("Play"))
        .accessibilityIdentifier("playPodcast")
    }

    private var menu: some View {
        Menu {
            if podcast.status == .ready {
                if let file = PodcastFiles.localURL(for: podcast.id), podcasts.isSaved(podcast) {
                    ShareLink(item: file) {
                        Label(L("Share or save to Files"), systemImage: "square.and.arrow.up")
                    }
                    Button {
                        podcasts.removeLocalCopy(podcast, player: player)
                    } label: {
                        Label(L("Remove from this iPhone"), systemImage: "iphone.slash")
                    }
                } else {
                    Button {
                        podcasts.download(podcast, model)
                    } label: {
                        Label(L("Download to this iPhone"), systemImage: "arrow.down.circle")
                    }
                }
            }
            if podcast.canDelete {
                Button(role: .destructive) {
                    confirmDelete = true
                } label: {
                    Label(podcast.status == .queued ? L("Cancel podcast") : L("Delete podcast"), systemImage: "trash")
                }
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Theme.muted)
                .frame(width: 30, height: 30)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(L("More"))
        .accessibilityIdentifier("podcastMenu")
    }
}

// MARK: - Private RSS Feed

/// Enables, copies, opens in Apple Podcasts, rotates, or revokes the user's private Podcast RSS feed.
private struct RssFeedCard: View {
    @State private var config: RssConfig?
    @State private var isLoading = false
    @State private var isBusy = false
    @State private var error: String?
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "dot.radiowaves.left.and.right")
                    .foregroundStyle(Theme.accent)
                Text(L("Private Podcast Feed"))
                    .font(.headline)
                    .foregroundStyle(Theme.text)
            }
            Text(L("Copy this secret link to listen in your favorite podcast app."))
                .font(.subheadline)
                .foregroundStyle(Theme.muted)

            if isLoading && config == nil {
                ProgressView()
                    .tint(Theme.accent)
            } else if let config, config.enabled, let feedURL = config.feedURL {
                Text(feedURL)
                    .font(.caption.monospaced())
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(2)
                    .textSelection(.enabled)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Theme.background, in: RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.border))

                FlowLayout(spacing: 8) {
                    Button {
                        UIPasteboard.general.string = feedURL
                        copied = true
                        Task {
                            try? await Task.sleep(for: .seconds(2))
                            copied = false
                        }
                    } label: {
                        Label(copied ? L("Copied") : L("Copy URL"), systemImage: copied ? "checkmark" : "doc.on.doc")
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .foregroundStyle(.white)
                            .background(Theme.accent, in: Capsule())
                    }

                    if let podcastURL = URL(string: feedURL.replacingOccurrences(of: "https://", with: "podcast://").replacingOccurrences(of: "http://", with: "podcast://")) {
                        Link(destination: podcastURL) {
                            Label(L("Open in podcast app"), systemImage: "headphones")
                                .font(.subheadline.weight(.semibold))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .foregroundStyle(Theme.accentInk)
                                .background(Theme.violetBackground, in: Capsule())
                                .overlay(Capsule().stroke(Theme.violetBorder))
                        }
                    }

                    Button {
                        Task { await rotate() }
                    } label: {
                        Text(L("Rotate"))
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .foregroundStyle(Theme.text)
                            .background(.white, in: Capsule())
                            .overlay(Capsule().stroke(Theme.border))
                    }
                    .disabled(isBusy)

                    Button {
                        Task { await disable() }
                    } label: {
                        Text(L("Revoke"))
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .foregroundStyle(Theme.danger)
                            .background(.white, in: Capsule())
                            .overlay(Capsule().stroke(Theme.border))
                    }
                    .disabled(isBusy)
                }
            } else {
                Button {
                    Task { await rotate() }
                } label: {
                    HStack(spacing: 6) {
                        if isBusy { ProgressView().tint(.white) }
                        Text(L("Enable private feed"))
                            .font(.subheadline.weight(.semibold))
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .foregroundStyle(.white)
                    .background(Theme.accent, in: Capsule())
                }
                .disabled(isBusy)
            }

            if let error {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(Theme.danger)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.white, in: RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).stroke(Theme.violetBorder, lineWidth: 1))
        .padding(.top, 8)
        .task { await load() }
    }

    private func load() async {
        isLoading = true
        error = nil
        defer { isLoading = false }
        do {
            config = try await LinksAPI.rssConfig()
        } catch {
            self.error = LinksAPI.message(for: error)
        }
    }

    private func rotate() async {
        isBusy = true
        error = nil
        defer { isBusy = false }
        do {
            config = try await LinksAPI.rotateRssConfig()
        } catch {
            self.error = LinksAPI.message(for: error)
        }
    }

    private func disable() async {
        isBusy = true
        error = nil
        defer { isBusy = false }
        do {
            try await LinksAPI.disableRssConfig()
            config = RssConfig(enabled: false, feedURL: nil)
        } catch {
            self.error = LinksAPI.message(for: error)
        }
    }
}

// MARK: - Player

/// The podcast playing now, pinned under every tab as a floating dark midnight-slate audio dock
/// so it stands clearly apart from white list cards.
struct PlayerBar: View {
    let player: PodcastPlayer

    @State private var scrubbing: TimeInterval?

    private let readerMuted = Color(hex: 0x94A3B8)
    private let readerTint = Color(hex: 0x38BDF8)

    var body: some View {
        if let track = player.track {
            VStack(spacing: 6) {
                HStack(spacing: 10) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 9)
                            .fill(
                                LinearGradient(
                                    colors: [Theme.accent, Theme.violet],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                        Image(systemName: player.isPlaying ? "waveform" : "headphones")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(.white)
                    }
                    .frame(width: 34, height: 34)

                    VStack(alignment: .leading, spacing: 1) {
                        Text(track.title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        Text(track.subtitle)
                            .font(.caption2)
                            .foregroundStyle(readerMuted)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    Button { player.skip(by: -15) } label: {
                        Image(systemName: "gobackward.15")
                            .font(.body.weight(.semibold))
                            .foregroundStyle(.white.opacity(0.9))
                            .frame(width: 30, height: 30)
                    }
                    .accessibilityLabel(L("Back 15 seconds"))

                    Button { player.togglePlayPause() } label: {
                        Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(.white)
                            .offset(x: player.isPlaying ? 0 : 1)
                            .frame(width: 36, height: 36)
                            .background(Theme.accent, in: Circle())
                    }
                    .accessibilityLabel(player.isPlaying ? L("Pause") : L("Play"))
                    .accessibilityIdentifier("playerPlayPause")

                    Button { player.skip(by: 15) } label: {
                        Image(systemName: "goforward.15")
                            .font(.body.weight(.semibold))
                            .foregroundStyle(.white.opacity(0.9))
                            .frame(width: 30, height: 30)
                    }
                    .accessibilityLabel(L("Forward 15 seconds"))

                    Menu {
                        ForEach(PodcastPlayer.playbackRates, id: \.self) { rate in
                            Button {
                                player.setPlaybackRate(rate)
                            } label: {
                                if abs(player.playbackRate - rate) < 0.01 {
                                    Label(PodcastPlayer.rateLabel(rate), systemImage: "checkmark")
                                } else {
                                    Text(PodcastPlayer.rateLabel(rate))
                                }
                            }
                        }
                    } label: {
                        Text(PodcastPlayer.rateLabel(player.playbackRate))
                            .font(.caption.weight(.bold).monospacedDigit())
                            .foregroundStyle(.white)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 4)
                            .background(Color.white.opacity(0.14), in: Capsule())
                    }
                    .accessibilityLabel(L("Playback speed"))
                    .accessibilityIdentifier("playerSpeedMenu")

                    Button { player.stop() } label: {
                        Image(systemName: "xmark")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(readerMuted)
                            .frame(width: 26, height: 26)
                            .background(Color.white.opacity(0.1), in: Circle())
                    }
                    .accessibilityLabel(L("Close the player"))
                }
                .buttonStyle(.plain)

                Slider(
                    value: Binding(
                        get: { scrubbing ?? player.currentTime },
                        set: { scrubbing = $0 }
                    ),
                    in: 0...max(player.duration, 1)
                ) { editing in
                    if !editing, let time = scrubbing {
                        player.seek(to: time)
                        scrubbing = nil
                    }
                }
                .tint(readerTint)
                .accessibilityLabel(L("Position"))

                HStack {
                    Text(PodcastText.duration(scrubbing ?? player.currentTime))
                    Spacer()
                    Text("-" + PodcastText.duration(max(player.duration - (scrubbing ?? player.currentTime), 0)))
                }
                .font(.caption2.monospacedDigit())
                .foregroundStyle(readerMuted)

                if let error = player.error {
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(Color(hex: 0xFCA5A5))
                }
            }
            .padding(.horizontal, 14)
            .padding(.top, 11)
            .padding(.bottom, 9)
            .background(
                LinearGradient(
                    colors: [Color(hex: 0x17223B), Color(hex: 0x0F172A)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ),
                in: RoundedRectangle(cornerRadius: 16)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 16)
                    .stroke(Color.white.opacity(0.14), lineWidth: 1)
            )
            .shadow(color: Color.black.opacity(0.24), radius: 14, x: 0, y: 4)
            .padding(.horizontal, 10)
            .padding(.top, 4)
            .padding(.bottom, 6)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("playerBar")
        } else if let error = player.error {
            ErrorBanner(message: error) { player.error = nil }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(Theme.background)
        }
    }
}

extension View {
    /// White rounded box holding rows separated by thin lines (like the web app's lists).
    func listBox() -> some View {
        self
            .background(.white, in: RoundedRectangle(cornerRadius: 8))
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.border))
    }
}

private struct SavePodcastSourceSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    let source: Podcast.SourceItem
    let defaultProjectID: String?
    let onSaved: () -> Void

    @State private var selectedProjects: Set<String> = []
    @State private var isSaving = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text(source.title.isEmpty ? source.url : source.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Theme.text)
                    Text(source.url)
                        .font(.caption)
                        .foregroundStyle(Theme.muted)
                        .lineLimit(2)

                    if !model.projects.projects.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(L("Add to projects"))
                                .font(.subheadline.weight(.semibold))
                            ProjectChecklist(
                                projects: model.projects.projects.map(\.choice),
                                selection: $selectedProjects,
                                locked: [],
                                isDisabled: isSaving
                            )
                        }
                    }

                    if let errorMessage {
                        Text(errorMessage)
                            .font(.footnote)
                            .foregroundStyle(Theme.danger)
                    }

                    Button {
                        save()
                    } label: {
                        if isSaving {
                            ProgressView().tint(.white)
                                .frame(maxWidth: .infinity)
                        } else {
                            Text(L("Save to library"))
                                .frame(maxWidth: .infinity)
                        }
                    }
                    .buttonStyle(.web(.primary, small: false))
                    .disabled(isSaving)
                }
                .padding(16)
            }
            .navigationTitle(L("Add to library"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L("Cancel")) { dismiss() }
                        .disabled(isSaving)
                }
            }
            .onAppear {
                if let pid = defaultProjectID {
                    selectedProjects = [pid]
                }
            }
        }
        .presentationDetents([.medium])
    }

    private func save() {
        isSaving = true
        errorMessage = nil
        let projectIDs = Array(selectedProjects)
        Task {
            defer { isSaving = false }
            do {
                _ = try await LinksAPI.save(source.url, title: source.title, projectIDs: projectIDs)
                await model.library.load(model, silent: true)
                if !projectIDs.isEmpty {
                    await model.projects.load(model, silent: true)
                }
                onSaved()
                dismiss()
            } catch {
                errorMessage = model.handle(error)
            }
        }
    }
}
