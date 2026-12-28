import SwiftUI
import UIKit

/// The "Links" tab: add a link, then the list of saved links with their AI analysis.
struct LibraryView: View {
    @Environment(AppModel.self) private var model
    let library: LibraryModel

    @State private var url = ""
    @State private var title = ""
    @State private var followAsRss = false
    @State private var isAddingRss = false
    @State private var rssNotice: String?
    @State private var isImportingPDF = false
    @FocusState private var focusedField: Field?

    private enum Field { case url, title }

    var body: some View {
        if let error = library.error {
            ErrorBanner(message: error) { library.error = nil }
        }

        addForm

        if library.isAdding {
            HStack(spacing: 8) {
                ProgressView()
                Text(L("Saving and analysing the video (transcript + Gemini)… this takes about 10 seconds."))
            }
            .font(.subheadline)
            .foregroundStyle(Theme.muted)
        }

        if let notice = library.notice ?? rssNotice {
            NoticeView(text: notice)
        }

        if !library.hasLoaded {
            if library.isLoading {
                HStack(spacing: 8) {
                    ProgressView()
                    Text(L("Loading… (the free server can take up to a minute to wake up)"))
                }
                .font(.subheadline)
                .foregroundStyle(Theme.muted)
            }
        } else {
            if library.links.isEmpty && model.rss.feeds.isEmpty {
                Text(L("No links yet. Share a video from your phone, or add a link, RSS feed, or PDF above."))
                    .foregroundStyle(Theme.muted)
            } else if !library.links.isEmpty {
                LinkCollection(links: library.links, library: library)
            }
            RssFeedSectionView()
                .padding(.top, 4)
        }
    }

    private var isAutoRssURL: Bool {
        let trimmed = url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        if trimmed.isYouTubeChannelURL { return true }
        let lower = trimmed.lowercased()
        return lower.hasSuffix(".xml") || lower.hasSuffix(".rss") || lower.hasSuffix(".atom") || lower.hasSuffix("/feed") || lower.hasSuffix("/rss")
    }

    private var addForm: some View {
        let asRss = isAutoRssURL || followAsRss
        let busy = library.isAdding || isAddingRss
        return VStack(alignment: .leading, spacing: 8) {
            TextField(L("https://… (video, webpage, or RSS / @channel)"), text: $url)
                .keyboardType(.URL)
                .textContentType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.next)
                .focused($focusedField, equals: .url)
                .onSubmit { focusedField = .title }
                .webField()
                .accessibilityIdentifier("urlField")
            if !url.trimmingCharacters(in: .whitespaces).isEmpty && !url.isYouTubeURL {
                Toggle(L("Follow as RSS feed (auto-discover)"), isOn: Binding(
                    get: { asRss },
                    set: { followAsRss = $0 }
                ))
                .font(.caption)
                .disabled(isAutoRssURL)
            }
            TextField(L("Title (optional)"), text: $title)
                .submitLabel(.done)
                .focused($focusedField, equals: .title)
                .onSubmit(add)
                .webField()
            Button(
                busy
                    ? L("Saving…")
                    : (asRss ? L("Subscribe to RSS feed") : L("Add link")),
                action: add
            )
            .buttonStyle(.primary)
            .disabled(busy || url.trimmingCharacters(in: .whitespaces).isEmpty)
            .accessibilityIdentifier("addLinkButton")
            Button {
                isImportingPDF = true
            } label: {
                Label(L("Add a PDF"), systemImage: "doc.badge.plus")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.web(.secondary, small: false))
            .accessibilityIdentifier("addPDFButton")
        }
        .card()
        .padding(.bottom, 4)
        .task {
            if !library.hasLoaded {
                async let display: Void = library.loadDisplay(model)
                await library.load(model)
                await display
            }
            if !model.projects.hasLoaded { await model.projects.load(model) }
            await model.rss.load(model)
        }
        .sheet(isPresented: $isImportingPDF) {
            PDFImportSheet()
        }
    }

    private func add() {
        let trimmed = url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !library.isAdding, !isAddingRss else { return }
        focusedField = nil
        rssNotice = nil
        if isAutoRssURL || followAsRss {
            isAddingRss = true
            let customTitle = title.trimmingCharacters(in: .whitespaces)
            Task {
                defer { isAddingRss = false }
                do {
                    let feed = try await LinksAPI.createRssFeed(
                        url: trimmed,
                        title: customTitle.isEmpty ? nil : customTitle
                    )
                    url = ""
                    title = ""
                    followAsRss = false
                    rssNotice = L("Subscribed to “\(feed.title)” ✓ (only new posts will be collected)")
                    await model.rss.load(model)
                } catch {
                    library.error = LinksAPI.message(for: error)
                }
            }
            return
        }
        Task {
            if await library.add(url: trimmed, title: title.trimmingCharacters(in: .whitespaces), model) {
                url = ""
                title = ""
            }
        }
    }
}

/// The links of the library or of a project, as a plain list, a list with small previews, or a gallery.
/// The person picks the view; the administrator sets the default and the sizes.
struct LinkCollection: View {
    let links: [SavedLink]
    let library: LibraryModel
    var project: Project?

    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var width: CGFloat = 0

    private var settings: DisplaySettings { library.display }

    var body: some View {
        Section {
            switch library.layout {
            case .list, .thumbnails:
                list
            case .gallery:
                gallery
            }
        } header: {
            stickyLayoutHeader
        }
    }

    private var stickyLayoutHeader: some View {
        layoutPicker
            .padding(.vertical, 6)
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

    private var layoutPicker: some View {
        Picker(L("View"), selection: Binding(get: { library.layout }, set: { library.setLayout($0) })) {
            Text(L("List")).tag(LibraryLayout.list)
            Text(L("Thumbnails")).tag(LibraryLayout.thumbnails)
            Text(L("Gallery")).tag(LibraryLayout.gallery)
        }
        .pickerStyle(.segmented)
        .accessibilityIdentifier("layoutPicker")
    }

    private var list: some View {
        ForEach(links) { link in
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
            ForEach(links) { link in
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
                    onAnalyze: { Task { await library.analyze(link, model) } }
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
                    onAnalyze: { Task { await library.analyze(link, model) } }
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
