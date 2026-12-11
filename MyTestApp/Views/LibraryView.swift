import SwiftUI

/// The "Links" tab: add a link, then the list of saved links with their AI analysis.
struct LibraryView: View {
    @Environment(AppModel.self) private var model
    let library: LibraryModel

    @State private var url = ""
    @State private var title = ""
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

        if let notice = library.notice {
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
        } else if library.links.isEmpty {
            Text(L("No links yet. Share a video from your phone or add one above."))
                .foregroundStyle(Theme.muted)
        } else {
            linkList
        }

        Color.clear.frame(height: 0)
            .task {
                if !library.hasLoaded { await library.load(model) }
                if !model.projects.hasLoaded { await model.projects.load(model) }
            }
    }

    private var addForm: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField(L("https://…"), text: $url)
                .keyboardType(.URL)
                .textContentType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.next)
                .focused($focusedField, equals: .url)
                .onSubmit { focusedField = .title }
                .webField()
                .accessibilityIdentifier("urlField")
            TextField(L("Title (optional)"), text: $title)
                .submitLabel(.done)
                .focused($focusedField, equals: .title)
                .onSubmit(add)
                .webField()
            Button(library.isAdding ? L("Saving…") : L("Add link"), action: add)
                .buttonStyle(.primary)
                .disabled(library.isAdding || url.trimmingCharacters(in: .whitespaces).isEmpty)
                .accessibilityIdentifier("addLinkButton")
        }
        .card()
    }

    private var linkList: some View {
        VStack(spacing: 0) {
            ForEach(Array(library.links.enumerated()), id: \.element.id) { index, link in
                if index > 0 {
                    Divider().overlay(Theme.border)
                }
                LinkRow(link: link, library: library)
            }
        }
        .background(.white, in: RoundedRectangle(cornerRadius: 8))
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.border))
    }

    private func add() {
        let trimmed = url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !library.isAdding else { return }
        focusedField = nil
        Task {
            if await library.add(url: trimmed, title: title.trimmingCharacters(in: .whitespaces), model) {
                url = ""
                title = ""
            }
        }
    }
}

/// One saved link: title (opens the video), address, date, its projects, Delete, and the
/// analysis below. Inside a project page, "Remove" takes it out of that project instead.
struct LinkRow: View {
    @Environment(AppModel.self) private var model
    let link: SavedLink
    let library: LibraryModel
    var project: Project?

    @State private var confirmDelete = false
    @State private var highlight = false
    @State private var isEditingProjects = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    titleView
                    if let title = link.title, !title.isEmpty, let url = link.url {
                        Text(url)
                            .font(.footnote)
                            .foregroundStyle(Theme.muted)
                            .lineLimit(2)
                    }
                    if let date = link.createdAt {
                        Text(L("Added \(date.appFormatted)"))
                            .font(.caption)
                            .foregroundStyle(Theme.muted)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                if let project {
                    Button(L("Remove")) {
                        Task { await model.projects.remove(link, from: project, model) }
                    }
                    .buttonStyle(.web(.secondary, small: true))
                    .disabled(model.projects.isBusy)
                    .accessibilityIdentifier("removeFromProject")
                } else {
                    Button(L("Delete")) { confirmDelete = true }
                        .buttonStyle(.web(.danger, small: true))
                }
            }

            if project == nil {
                projectTags
            }

            AnalysisBlock(
                link: link,
                isAnalyzing: library.analyzingIDs.contains(link.id),
                canForceAnalysis: model.isAdmin,
                isExpanded: Binding(
                    get: { library.expandedIDs.contains(link.id) },
                    set: { open in
                        if open { library.expandedIDs.insert(link.id) } else { library.expandedIDs.remove(link.id) }
                    }
                ),
                onAnalyze: { Task { await library.analyze(link, model) } }
            )
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(highlight ? Theme.highlight : .white)
        .confirmationDialog(L("Delete this link?"), isPresented: $confirmDelete, titleVisibility: .visible) {
            Button(L("Delete"), role: .destructive) {
                Task { await library.delete(link, model) }
            }
            Button(L("Cancel"), role: .cancel) {}
        } message: {
            Text(link.url ?? "")
        }
        .sheet(isPresented: $isEditingProjects) {
            LinkProjectsSheet(link: link)
        }
        .onAppear(perform: flashIfNew)
        .onChange(of: library.highlightedID) { _, _ in flashIfNew() }
    }

    /// The link's projects as small tags, and a button to change them.
    private var projectTags: some View {
        FlowLayout(spacing: 6) {
            ForEach(link.projectIDs, id: \.self) { id in
                if let name = model.projects.name(of: id) {
                    ProjectTag(name: name)
                }
            }
            Button {
                isEditingProjects = true
            } label: {
                Label(link.projectIDs.isEmpty ? L("Add to a project") : L("Edit projects"), systemImage: "folder.badge.plus")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(Theme.accent)
                    .padding(.vertical, 3)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("editProjects")
        }
    }

    @ViewBuilder
    private var titleView: some View {
        let text = Text(link.title.flatMap { $0.isEmpty ? nil : $0 } ?? link.url ?? "")
            .fontWeight(.semibold)
            .foregroundStyle(Theme.accent)
        if let address = link.url, let url = URL(string: address) {
            Link(destination: url) { text.multilineTextAlignment(.leading) }
        } else {
            text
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

/// A project's name on a link (light blue tag).
struct ProjectTag: View {
    let name: String

    var body: some View {
        Label(name, systemImage: "folder")
            .font(.caption)
            .labelStyle(.titleAndIcon)
            .lineLimit(1)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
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
                    Text(link.title.flatMap { $0.isEmpty ? nil : $0 } ?? link.url ?? "")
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
