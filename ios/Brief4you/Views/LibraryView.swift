import SwiftUI
import UIKit

/// The "Links" tab: web-style sticky toolbar (+ Add source, search button, filter chips, icon view switcher)
/// above the list of saved links with their AI analysis.
struct LibraryView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let library: LibraryModel

    @State private var isAddingSource = false
    @State private var rssNotice: String?
    @State private var hasClipboardURL = false
    @State private var bannerShimmer: CGFloat = -1.2
    @State private var bannerGlow = false
    @AppStorage("brief4you.dismissedClipboardChangeCount") private var dismissedClipboardChangeCount: Int = -1

    var body: some View {
        if let error = library.error {
            ErrorBanner(message: error) { library.error = nil }
        }

        if hasClipboardURL && !library.isAdding {
            clipboardBanner
                .transition(.move(edge: .top).combined(with: .opacity))
        }

        if library.isAdding {
            ArtisanProgressView(
                steps: ArtisanStep.analysis(isPDF: false, isYouTube: true),
                size: 40
            )
        }

        if let notice = library.notice ?? rssNotice {
            NoticeView(text: notice)
                .onTapGesture {
                    withAnimation(.easeOut(duration: 0.2)) {
                        library.notice = nil
                        rssNotice = nil
                    }
                }
                .task(id: notice) {
                    try? await Task.sleep(nanoseconds: 4_000_000_000)
                    if Task.isCancelled { return }
                    withAnimation(.easeOut(duration: 0.2)) {
                        if library.notice == notice { library.notice = nil }
                        if rssNotice == notice { rssNotice = nil }
                    }
                }
        }

        if !library.hasLoaded {
            addSourceButton
            if library.isLoading {
                HStack(spacing: 8) {
                    ProgressView()
                    Text(L("Loading… (the free server can take up to a minute to wake up)"))
                }
                .font(.subheadline)
                .foregroundStyle(Theme.muted)
            }
        } else if library.links.isEmpty && model.rss.feeds.isEmpty {
            VStack(spacing: 12) {
                addSourceButton
                Text(L("No links yet. Share a video from your phone, or add a link, RSS feed, or PDF above."))
                    .foregroundStyle(Theme.muted)
                    .multilineTextAlignment(.center)
            }
            .padding(.top, 12)
        } else {
            LinkCollection(
                links: library.links,
                library: library,
                showFeedsFilter: true,
                toolbarStart: { addSourceButton }
            )
        }

        Color.clear.frame(height: 0)
            .task {
                checkClipboardForURL()
                if !library.hasLoaded {
                    async let display: Void = library.loadDisplay(model)
                    await library.load(model)
                    await display
                }
                if !model.projects.hasLoaded { await model.projects.load(model) }
                if !model.podcasts.hasLoaded { await model.podcasts.load(model, silent: true) }
                await model.rss.load(model)
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active {
                    checkClipboardForURL()
                }
            }
            .sheet(isPresented: $isAddingSource) {
                AddSourceSheet { feed in
                    rssNotice = L("Subscribed to “\(feed.title)” ✓ (only new posts will be collected)")
                }
            }
    }

    /// Zero-prompt clipboard URL detection (uses `detectPatterns`, never triggers iOS's "Allow Paste" popup).
    private func checkClipboardForURL() {
        let changeCount = UIPasteboard.general.changeCount
        if dismissedClipboardChangeCount == changeCount {
            hasClipboardURL = false
            return
        }
        guard UIPasteboard.general.hasURLs else {
            hasClipboardURL = false
            return
        }
        Task { @MainActor in
            let detected = await Self.detectClipboardWebURL()
            if dismissedClipboardChangeCount != UIPasteboard.general.changeCount {
                let wasVisible = hasClipboardURL
                if reduceMotion {
                    hasClipboardURL = detected
                } else {
                    withAnimation(.spring(response: 0.42, dampingFraction: 0.78)) {
                        hasClipboardURL = detected
                    }
                }
                if detected && !wasVisible {
                    UIImpactFeedbackGenerator(style: .soft).impactOccurred()
                }
            }
        }
    }

    private nonisolated static func detectClipboardWebURL() async -> Bool {
        (try? await UIPasteboard.general.detectedPatterns(for: [\.probableWebURL]).contains(\.probableWebURL)) ?? false
    }

    private var clipboardBanner: some View {
        let isFrench = AppLanguage.current == .french
        return HStack(spacing: 10) {
            Image(systemName: "link.badge.plus")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Theme.accent)
            Text(verbatim: isFrench ? "Lien copié" : "Link copied")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Theme.accentInk)
            Spacer(minLength: 4)
            Button {
                let changeCount = UIPasteboard.general.changeCount
                dismissedClipboardChangeCount = changeCount
                withAnimation(.easeOut(duration: 0.18)) {
                    hasClipboardURL = false
                }
                let rawURL = UIPasteboard.general.url?.absoluteString
                    ?? UIPasteboard.general.string?.trimmingCharacters(in: .whitespacesAndNewlines)
                guard let rawURL,
                      let url = URL(string: rawURL),
                      let scheme = url.scheme?.lowercased(),
                      scheme == "http" || scheme == "https" else { return }
                Task {
                    _ = await library.add(url: url.absoluteString, title: "", model)
                }
            } label: {
                Text(verbatim: isFrench ? "Analyser" : "Analyze")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 6)
                    .background(Theme.accent, in: Capsule())
            }
            .buttonStyle(.plain)
            Button {
                dismissedClipboardChangeCount = UIPasteboard.general.changeCount
                withAnimation(.easeOut(duration: 0.18)) {
                    hasClipboardURL = false
                }
            } label: {
                Image(systemName: "xmark")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(Theme.muted)
                    .padding(6)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(L("Dismiss"))
        }
        .padding(.leading, 12)
        .padding(.trailing, 8)
        .padding(.vertical, 8)
        .background(Theme.violetBackground, in: RoundedRectangle(cornerRadius: 14))
        .overlay {
            if !reduceMotion {
                GeometryReader { geo in
                    LinearGradient(
                        colors: [.clear, .white.opacity(0.45), Theme.violetBorder.opacity(0.55), .clear],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                    .frame(width: geo.size.width * 0.45)
                    .offset(x: geo.size.width * bannerShimmer)
                    .allowsHitTesting(false)
                }
                .clipShape(RoundedRectangle(cornerRadius: 14))
            }
        }
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .stroke(bannerGlow ? Theme.accent.opacity(0.7) : Theme.violetBorder, lineWidth: bannerGlow ? 1.5 : 1)
        )
        .shadow(color: Theme.accent.opacity(bannerGlow ? 0.16 : 0.04), radius: bannerGlow ? 10 : 3, y: 2)
        .onAppear {
            guard !reduceMotion else { return }
            bannerShimmer = -0.6
            withAnimation(.easeInOut(duration: 0.85).delay(0.18)) {
                bannerShimmer = 1.25
            }
            withAnimation(.easeInOut(duration: 0.55)) {
                bannerGlow = true
            }
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 1_100_000_000)
                withAnimation(.easeOut(duration: 0.6)) {
                    bannerGlow = false
                }
            }
        }
        .accessibilityIdentifier("clipboardLinkBanner")
    }

    private var addSourceButton: some View {
        Button {
            isAddingSource = true
        } label: {
            Label(L("Add source"), systemImage: "plus")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 14)
                .frame(height: 36)
                .background(Theme.accent, in: Capsule())
        }
        .buttonStyle(.plain)
        .fixedSize(horizontal: true, vertical: false)
        .accessibilityIdentifier("addSourceButton")
    }
}

/// Filter tabs matching the web app's Library / Project toolbar.
enum LibraryFilter: String, CaseIterable, Identifiable {
    case all, youtube, pdf, web, feeds, queue

    var id: String { rawValue }
}

/// The links of the library or of a project, with the web-style sticky toolbar:
/// left action button (+ Add source), search toggle, icon view switcher, and scrollable filter chips.
struct LinkCollection<ToolbarStart: View>: View {
    @Environment(AppModel.self) private var model
    let links: [SavedLink]
    let library: LibraryModel
    var project: Project? = nil
    var showFeedsFilter: Bool = false
    @ViewBuilder var toolbarStart: () -> ToolbarStart

    @State private var width: CGFloat = 0
    @State private var showSearch = false
    @State private var query = ""
    @State private var filter: LibraryFilter = .all
    @FocusState private var searchFocused: Bool

    private var settings: DisplaySettings { library.display }

    private var queueIDs: Set<String> {
        Set(model.podcasts.queue?.linkIDs ?? [])
    }

    private var filteredLinks: [SavedLink] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let projectNames = Dictionary(uniqueKeysWithValues: model.projects.projects.map { ($0.id, $0.name.lowercased()) })
        return links.filter { link in
            switch filter {
            case .all: break
            case .youtube: if !link.isVideo { return false }
            case .pdf: if !link.isPDF { return false }
            case .web: if link.isVideo || link.isPDF { return false }
            case .feeds: return false
            case .queue: if !queueIDs.contains(link.id) { return false }
            }
            guard !trimmed.isEmpty else { return true }
            if link.displayName.lowercased().contains(trimmed) { return true }
            if (link.url ?? "").lowercased().contains(trimmed) { return true }
            if link.projectIDs.contains(where: { (projectNames[$0] ?? "").contains(trimmed) }) { return true }
            return false
        }
    }

    var body: some View {
        Section {
            if filter == .feeds {
                RssFeedSectionView(projectID: project?.id, showQuickAdd: project != nil)
                    .padding(.top, 4)
            } else if filteredLinks.isEmpty {
                emptyFilteredState
            } else {
                switch library.layout {
                case .list, .thumbnails:
                    list
                case .gallery:
                    gallery
                }
            }
        } header: {
            stickyToolbar
        }
    }

    private var emptyFilteredState: some View {
        VStack(spacing: 8) {
            Text(
                filter == .queue
                    ? L("No items queued for your next podcast yet.")
                    : L("No matching sources.")
            )
            .font(.subheadline)
            .foregroundStyle(Theme.muted)
            .multilineTextAlignment(.center)
            if filter != .all || !query.isEmpty {
                Button(L("Clear filters")) {
                    filter = .all
                    query = ""
                    showSearch = false
                }
                .buttonStyle(.web(.secondary, small: true))
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 24)
    }

    private var stickyToolbar: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                toolbarStart()
                Spacer(minLength: 4)
                searchButton
                viewIconSwitcher
            }

            if showSearch || !query.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.subheadline)
                        .foregroundStyle(Theme.muted)
                    TextField(L("Search title, PDF, project…"), text: $query)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.search)
                        .focused($searchFocused)
                        .accessibilityIdentifier("librarySearchField")
                    if !query.isEmpty {
                        Button {
                            query = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(Theme.muted)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(L("Clear"))
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(.white, in: Capsule())
                .overlay(Capsule().stroke(Theme.border))
            }

            filterStrip
        }
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity)
        .background(
            Theme.background
                .padding(.horizontal, -16)
                .overlay(alignment: .bottom) {
                    Divider()
                        .overlay(Theme.border.opacity(0.6))
                        .padding(.horizontal, -16)
                }
        )
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }

    private var searchButton: some View {
        let active = showSearch || !query.isEmpty
        return Button {
            withAnimation(.easeInOut(duration: 0.18)) {
                showSearch.toggle()
                if showSearch {
                    searchFocused = true
                } else {
                    searchFocused = false
                }
            }
        } label: {
            Image(systemName: "magnifyingglass")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(active ? Theme.accent : Theme.text)
                .frame(width: 36, height: 36)
                .background(active ? Theme.accentSoft : .white, in: Circle())
                .overlay(Circle().stroke(active ? Theme.accent.opacity(0.45) : Theme.border))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(L("Search library"))
        .accessibilityIdentifier("librarySearchButton")
    }

    private var viewIconSwitcher: some View {
        HStack(spacing: 2) {
            viewIconButton(.list, icon: "list.bullet", label: L("List"))
            viewIconButton(.thumbnails, icon: "rectangle.grid.1x2", label: L("Thumbnails"))
            viewIconButton(.gallery, icon: "square.grid.2x2", label: L("Gallery"))
        }
        .padding(3)
        .background(.white, in: Capsule())
        .overlay(Capsule().stroke(Theme.border))
        .accessibilityIdentifier("layoutPicker")
    }

    private func viewIconButton(_ layout: LibraryLayout, icon: String, label: String) -> some View {
        let selected = library.layout == layout
        return Button {
            library.setLayout(layout)
        } label: {
            Image(systemName: icon)
                .font(.system(size: 13.5, weight: selected ? .bold : .medium))
                .foregroundStyle(selected ? .white : Theme.muted)
                .frame(width: 30, height: 28)
                .background(selected ? Theme.accent : .clear, in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("layout-\(layout.rawValue)")
    }

    private var filterStrip: some View {
        FlowLayout(spacing: 6) {
            filterChip(.all, label: L("All"))
            filterChip(.youtube, label: "YouTube")
            filterChip(.pdf, label: "PDF")
            filterChip(.web, label: "Web")
            if showFeedsFilter {
                let feedCount = project.map { p in model.rss.feeds.filter { $0.projectIDs.contains(p.id) }.count } ?? model.rss.feeds.count
                filterChip(.feeds, label: L("Feeds"), count: feedCount)
            }
            filterChip(
                .queue,
                label: L("In podcast to create"),
                icon: "headphones",
                count: queueIDs.count
            )
            if project == nil {
                TimeReclaimedBadge(links: links, podcasts: model.podcasts.podcasts)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 1)
    }

    private func filterChip(
        _ value: LibraryFilter,
        label: String,
        icon: String? = nil,
        count: Int? = nil
    ) -> some View {
        let isActive = filter == value
        return Button {
            if value == .queue && filter == .queue {
                filter = .all
            } else {
                filter = value
            }
        } label: {
            HStack(spacing: 5) {
                if let icon {
                    Image(systemName: icon)
                        .font(.caption2.weight(.semibold))
                }
                Text(label)
                    .font(.caption.weight(.semibold))
                if let count, count > 0 {
                    Text("\(count)")
                        .font(.caption2.weight(.bold).monospacedDigit())
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(isActive ? Color.white.opacity(0.24) : Theme.accentSoft, in: Capsule())
                }
            }
            .foregroundStyle(isActive ? .white : Theme.text)
            .padding(.horizontal, 11)
            .padding(.vertical, 6)
            .background(isActive ? Theme.accent : .white, in: Capsule())
            .overlay(Capsule().stroke(isActive ? Theme.accent : Theme.border))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isActive ? .isSelected : [])
        .accessibilityIdentifier("filter-\(value.rawValue)")
    }

    private var list: some View {
        ForEach(filteredLinks) { link in
            LinkRow(link: link, library: library, project: project,
                    style: library.layout == .thumbnails ? .thumbnails(thumbnailWidth) : .list)
                .background(.white, in: RoundedRectangle(cornerRadius: 11))
                .clipShape(RoundedRectangle(cornerRadius: 11))
                .overlay(RoundedRectangle(cornerRadius: 11).stroke(Theme.border, lineWidth: 1))
                .shadow(color: Color.black.opacity(0.03), radius: 4, x: 0, y: 1)
        }
    }

    /// As many columns as fit (each at least the administrator's card width), at least one.
    private var gallery: some View {
        let spacing: CGFloat = 12
        let minimum = CGFloat(settings.galleryCardMinWidth)
        let count = width > 0 ? max(1, Int((width + spacing) / (minimum + spacing))) : 1
        let columns = Array(repeating: GridItem(.flexible(), spacing: spacing, alignment: .top), count: count)
        return LazyVGrid(columns: columns, alignment: .leading, spacing: spacing) {
            ForEach(filteredLinks) { link in
                LinkRow(link: link, library: library, project: project, style: .gallery)
                    .background(.white, in: RoundedRectangle(cornerRadius: 14))
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                    .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.border, lineWidth: 1))
                    .shadow(color: Color.black.opacity(0.04), radius: 6, x: 0, y: 2)
            }
        }
        .accessibilityIdentifier("gallery")
    }

    /// The administrator's width, kept compact on a narrow iPhone row so the title stays readable.
    private var thumbnailWidth: CGFloat {
        let wanted = CGFloat(settings.listThumbnailWidth)
        guard width > 0 else { return min(wanted, 112) }
        return min(wanted, max(60, (width - 28) * 0.34))
    }
}

extension LinkCollection where ToolbarStart == EmptyView {
    init(links: [SavedLink], library: LibraryModel, project: Project? = nil, showFeedsFilter: Bool = false) {
        self.init(links: links, library: library, project: project, showFeedsFilter: showFeedsFilter) {
            EmptyView()
        }
    }
}

/// One saved link: its preview or play button, title, address, date, projects, Delete, and the
/// analysis below. Inside a project page, "Remove" takes it out of that project instead.
struct LinkRow: View {
    enum Style: Equatable {
        /// No pictures: a small play button next to the title.
        case list
        /// A small preview on the left, with the play button on it.
        case thumbnails(CGFloat)
        /// A card with a large preview on top.
        case gallery
    }

    @Environment(AppModel.self) private var model
    let link: SavedLink
    let library: LibraryModel
    var project: Project?
    var style: Style = .list

    @State private var confirmDelete = false
    @State private var highlight = false
    @State private var isEditingProjects = false
    @State private var copiedLink = false

    private var isCompact: Bool { style != .gallery }

    private var isExpandedBinding: Binding<Bool> {
        Binding(
            get: { library.expandedIDs.contains(link.id) },
            set: { open in
                if open { library.expandedIDs.insert(link.id) } else { library.expandedIDs.remove(link.id) }
            }
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: isCompact ? 6 : 10) {
            if style == .gallery {
                MediaThumbnail(link: link, size: .large) { library.open(link) }
            }
            // Full width for the document title (no action buttons crowding the right edge).
            HStack(alignment: .top, spacing: isCompact ? 10 : 12) {
                if case .thumbnails(let width) = style {
                    MediaThumbnail(link: link, size: .small) { library.open(link) }
                        .frame(width: width)
                }
                if style == .list {
                    sourceTypeIcon
                }
                details
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            if isCompact {
                // Compact single-line toolbar: Add to project (left), AI Summary (middle), Copy link & Delete (right).
                HStack(alignment: .center, spacing: 6) {
                    if project == nil {
                        editProjectsButton
                    }
                    Spacer(minLength: 4)
                    AnalysisInlineControl(
                        link: link,
                        isAnalyzing: library.analyzingIDs.contains(link.id),
                        isExpanded: isExpandedBinding,
                        onAnalyze: { Task { await library.analyze(link, model) } }
                    )
                    Spacer(minLength: 4)
                    HStack(spacing: 5) {
                        copyLinkButton
                        actionButton
                    }
                }

                AnalysisCompactFooter(
                    link: link,
                    isAnalyzing: library.analyzingIDs.contains(link.id),
                    canForceAnalysis: model.isAdmin || link.isPDF,
                    isExpanded: library.expandedIDs.contains(link.id),
                    onAnalyze: { Task { await library.analyze(link, model) } },
                    targetLanguage: project?.language,
                    preferredLanguages: model.me?.preferredLanguages ?? []
                )
            } else {
                // Gallery card: project tags on the left, compact icon actions on the right, analysis block below.
                HStack(alignment: .center, spacing: 8) {
                    if project == nil {
                        projectTags
                            .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        Spacer()
                    }
                    HStack(spacing: 6) {
                        copyLinkButton
                        actionButton
                    }
                }

                AnalysisBlock(
                    link: link,
                    isAnalyzing: library.analyzingIDs.contains(link.id),
                    // The owner of a PDF can ask for a new summary at any time (pdf-api-contract §4).
                    canForceAnalysis: model.isAdmin || link.isPDF,
                    isExpanded: isExpandedBinding,
                    onAnalyze: { Task { await library.analyze(link, model) } },
                    targetLanguage: project?.language,
                    preferredLanguages: model.me?.preferredLanguages ?? []
                )
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, isCompact ? 8 : 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(highlight ? Theme.highlight : .white)
        .confirmationDialog(link.isPDF ? L("Delete this PDF?") : L("Delete this link?"),
                            isPresented: $confirmDelete, titleVisibility: .visible) {
            Button(L("Delete"), role: .destructive) {
                Task { await library.delete(link, model) }
            }
            Button(L("Cancel"), role: .cancel) {}
        } message: {
            if link.isPDF {
                Text(L("\(link.displayName) will also be deleted from your private storage."))
            } else {
                Text(link.url ?? "")
            }
        }
        .sheet(isPresented: $isEditingProjects) {
            LinkProjectsSheet(link: link)
        }
        .onAppear(perform: flashIfNew)
        .onChange(of: library.highlightedID) { _, _ in flashIfNew() }
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: isCompact ? 3 : 4) {
            titleView
            if isCompact {
                compactMetaRow
                if let document = link.document, link.isPDF, let reading = DocumentText.reading(document) {
                    Text(reading)
                        .font(.caption2)
                        .foregroundStyle(Theme.muted)
                }
            } else {
                if let document = link.document, link.isPDF {
                    documentInfo(document)
                }
                if let date = link.createdAt {
                    Text(L("Added \(date.appFormatted)"))
                        .font(.caption)
                        .foregroundStyle(Theme.muted)
                }
            }
        }
    }

    @ViewBuilder
    private var compactMetaRow: some View {
        FlowLayout(spacing: 5) {
            if let document = link.document, link.isPDF {
                Badge(text: L("PDF"))
                let sizeText = DocumentText.size(document)
                if !sizeText.isEmpty {
                    Text(sizeText)
                        .font(.caption2)
                        .foregroundStyle(Theme.muted)
                }
            }
            if let date = link.createdAt {
                Text(L("Added \(date.appFormatted)"))
                    .font(.caption2)
                    .foregroundStyle(Theme.muted)
            }
            if project == nil {
                ForEach(link.projectIDs, id: \.self) { id in
                    if let name = model.projects.name(of: id) {
                        ProjectTag(name: name, compact: true)
                    }
                }
            }
        }
    }

    /// Source-type icon in List mode (matches the web app: YouTube, PDF, or web article).
    @ViewBuilder
    private var sourceTypeIcon: some View {
        let config: (symbol: String, color: Color, bg: Color, label: String) = {
            if link.isVideo {
                return ("play.rectangle.fill", Color(hex: 0xE11D48), Color(hex: 0xFFF1F2), L("YouTube video"))
            } else if link.isPDF {
                return ("doc.text.fill", Theme.violet, Theme.violetBackground, L("PDF"))
            } else {
                return ("globe", Theme.accent, Theme.accentSoft, L("Web article"))
            }
        }()
        Button {
            if link.isVideo || link.isPDF {
                library.open(link)
            } else if let address = link.url, let url = URL(string: address) {
                UIApplication.shared.open(url)
            }
        } label: {
            Image(systemName: config.symbol)
                .font((isCompact ? Font.footnote : Font.subheadline).weight(.semibold))
                .foregroundStyle(config.color)
                .frame(width: isCompact ? 30 : 34, height: isCompact ? 30 : 34)
                .background(config.bg, in: RoundedRectangle(cornerRadius: 7))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(config.label)
    }

    /// Compact icon button that copies the link URL to the clipboard instead of displaying raw URLs.
    @ViewBuilder
    private var copyLinkButton: some View {
        if let url = link.url ?? link.document?.sourceURL, !url.isEmpty {
            Button {
                UIPasteboard.general.string = url
                copiedLink = true
                Task {
                    try? await Task.sleep(for: .seconds(1.8))
                    copiedLink = false
                }
            } label: {
                let buttonSize: CGFloat = isCompact ? 28 : 32
                Image(systemName: copiedLink ? "checkmark" : "link")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(copiedLink ? Theme.success : Theme.muted)
                    .frame(width: buttonSize, height: buttonSize)
                    .background(Theme.background, in: RoundedRectangle(cornerRadius: 7))
                    .overlay(RoundedRectangle(cornerRadius: 7).stroke(copiedLink ? Theme.success.opacity(0.4) : Theme.border))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(copiedLink ? L("Copied") : L("Copy link"))
        }
    }

    @ViewBuilder
    private var actionButton: some View {
        let buttonSize: CGFloat = isCompact ? 28 : 32
        if let project {
            Button {
                Task { await model.projects.remove(link, from: project, model) }
            } label: {
                Image(systemName: "folder.badge.minus")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Theme.muted)
                    .frame(width: buttonSize, height: buttonSize)
                    .background(Theme.background, in: RoundedRectangle(cornerRadius: 7))
                    .overlay(RoundedRectangle(cornerRadius: 7).stroke(Theme.border))
            }
            .buttonStyle(.plain)
            .disabled(model.projects.isBusy)
            .accessibilityLabel(L("Remove"))
            .accessibilityIdentifier("removeFromProject")
        } else {
            Button {
                confirmDelete = true
            } label: {
                Image(systemName: "trash")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Theme.danger)
                    .frame(width: buttonSize, height: buttonSize)
                    .background(Theme.dangerBackground.opacity(0.6), in: RoundedRectangle(cornerRadius: 7))
                    .overlay(RoundedRectangle(cornerRadius: 7).stroke(Theme.danger.opacity(0.25)))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(L("Delete"))
        }
    }

    private var editProjectsButton: some View {
        Button {
            isEditingProjects = true
        } label: {
            Image(systemName: "folder.badge.plus")
                .font(.caption.weight(.semibold))
                .foregroundStyle(Theme.accent)
                .frame(width: 28, height: isCompact ? 28 : 26)
                .background(Theme.accentSoft, in: RoundedRectangle(cornerRadius: 7))
                .overlay(RoundedRectangle(cornerRadius: 7).stroke(Theme.accent.opacity(0.2)))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(link.projectIDs.isEmpty ? L("Add to a project") : L("Edit projects"))
        .accessibilityIdentifier("editProjects")
    }

    /// The link's projects as small tags, and a compact folder icon button to change them.
    private var projectTags: some View {
        FlowLayout(spacing: 6) {
            ForEach(link.projectIDs, id: \.self) { id in
                if let name = model.projects.name(of: id) {
                    ProjectTag(name: name)
                }
            }
            editProjectsButton
        }
    }

    @ViewBuilder
    private var titleView: some View {
        let text = Text(link.displayName)
            .font(isCompact ? .subheadline.weight(.semibold) : .body.weight(.semibold))
            .foregroundStyle(Theme.accent)
        if link.isPDF || link.isVideo {
            // Videos open in the app's player, PDFs in its viewer (downloaded with the sign-in token).
            Button {
                library.open(link)
            } label: {
                text.multilineTextAlignment(.leading)
            }
            .buttonStyle(.plain)
            .accessibilityHint(link.isPDF ? L("Opens the PDF") : L("Plays the video"))
            .accessibilityIdentifier(link.isPDF ? "openDocument" : "openVideo")
        } else if let address = link.url, let url = URL(string: address) {
            Link(destination: url) { text.multilineTextAlignment(.leading) }
        } else {
            text
        }
    }

    /// "PDF · 12 pages · 1.4 MB" and what could be read (raw source URLs stay hidden behind the copy-link icon).
    private func documentInfo(_ document: SavedLink.Document) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Badge(text: L("PDF"))
                Text(DocumentText.size(document))
                    .font(.footnote)
                    .foregroundStyle(Theme.muted)
            }
            .padding(.vertical, 2)
            if let reading = DocumentText.reading(document) {
                Text(reading)
                    .font(.caption)
                    .foregroundStyle(Theme.muted)
            }
        }
    }

    /// Yellow background fading out, like the web app, for the link just added.
    private func flashIfNew() {
        guard library.highlightedID == link.id else { return }
        highlight = true
        Task {
            try? await Task.sleep(for: .milliseconds(300))
            withAnimation(.easeOut(duration: 2.5)) { highlight = false }
        }
    }
}

/// How a PDF is described in the lists.
enum DocumentText {
    /// "12 pages · 1.4 MB"
    static func size(_ document: SavedLink.Document) -> String {
        var parts: [String] = []
        if let pages = document.pageCount {
            parts.append(pages == 1 ? L("1 page") : L("\(pages) pages"))
        }
        if let bytes = document.sizeBytes {
            parts.append(ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file))
        }
        return parts.joined(separator: " · ")
    }

    /// Scanned pages, or text kept only from the first pages; nil for an ordinary PDF.
    static func reading(_ document: SavedLink.Document) -> String? {
        var lines: [String] = []
        switch document.textLayer {
        case "none": lines.append(L("Scanned PDF (page images, no text layer)."))
        case "partial":
            let pages = document.pagesWithoutText ?? 0
            lines.append(pages == 1
                ? L("1 page is a scanned image.")
                : L("\(pages) pages are scanned images."))
        default: break
        }
        if document.textTruncated {
            if let read = document.pagesRead, let total = document.pageCount, read < total {
                lines.append(L("Text kept from the first \(read) of \(total) pages."))
            } else {
                lines.append(L("Very long text: only its beginning was kept."))
            }
        }
        return lines.isEmpty ? nil : lines.joined(separator: "\n")
    }
}

/// A project's name on a link (light blue tag).
struct ProjectTag: View {
    let name: String
    var compact = false

    var body: some View {
        Label(name, systemImage: "folder")
            .font(compact ? .caption2 : .caption)
            .labelStyle(.titleAndIcon)
            .lineLimit(1)
            .padding(.horizontal, compact ? 6 : 8)
            .padding(.vertical, compact ? 2 : 3)
            .foregroundStyle(Theme.accent)
            .background(Theme.noticeBackground, in: Capsule())
    }
}

/// Ticks the projects a link belongs to; can also create a new project.
private struct LinkProjectsSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let link: SavedLink

    @State private var selection: Set<String>
    @State private var newName = ""

    init(link: SavedLink) {
        self.link = link
        _selection = State(initialValue: Set(link.projectIDs))
    }

    private var projects: ProjectsModel { model.projects }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text(link.displayName)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Theme.text)
                    if let error = projects.error {
                        ErrorBanner(message: error) { projects.error = nil }
                    }
                    if !projects.choices.isEmpty {
                        ProjectChecklist(projects: projects.choices, selection: $selection, isDisabled: projects.isBusy)
                    }
                    NewProjectField(name: $newName, isBusy: projects.isBusy) { name in
                        if let project = await projects.create(name: name, model) {
                            selection.insert(project.id)
                            newName = ""
                        }
                    }
                }
                .padding(16)
            }
            .background(Theme.background)
            .navigationTitle(L("Projects"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L("Cancel")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("Save")) {
                        Task {
                            if await projects.setProjects(selection, for: link, model) { dismiss() }
                        }
                    }
                    .disabled(projects.isBusy || selection == Set(link.projectIDs))
                    .accessibilityIdentifier("saveProjects")
                }
            }
        }
        .environment(\.locale, model.language.locale)
    }
}
