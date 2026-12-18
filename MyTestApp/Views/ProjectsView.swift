import SwiftUI

/// The "Projects" tab: the list of projects, or the page of the open project.
struct ProjectsView: View {
    @Environment(AppModel.self) private var model
    let projects: ProjectsModel
    let library: LibraryModel

    var body: some View {
        if let error = projects.error {
            ErrorBanner(message: error) { projects.error = nil }
        }

        if let project = projects.openProject {
            ProjectDetailView(project: project, projects: projects, library: library)
        } else {
            ProjectListView(projects: projects)
        }

        Color.clear.frame(height: 0)
            .task {
                await projects.load(model)
                if !library.hasLoaded { await library.load(model) }
            }
    }
}

// MARK: - List

private struct ProjectListView: View {
    @Environment(AppModel.self) private var model
    let projects: ProjectsModel

    @State private var name = ""
    @FocusState private var isNameFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField(L("New project name"), text: $name)
                .submitLabel(.done)
                .focused($isNameFocused)
                .onSubmit(create)
                .webField()
                .accessibilityIdentifier("newProjectField")
            Button(L("Create project"), action: create)
                .buttonStyle(.primary)
                .disabled(projects.isBusy || trimmedName.isEmpty)
                .accessibilityIdentifier("createProjectButton")
        }
        .card()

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
            Text(L("No projects yet. Create one to group videos and get a combined summary of them."))
                .foregroundStyle(Theme.muted)
        } else {
            VStack(spacing: 0) {
                ForEach(Array(projects.projects.enumerated()), id: \.element.id) { index, project in
                    if index > 0 {
                        Divider().overlay(Theme.border)
                    }
                    row(project)
                }
            }
            .background(.white, in: RoundedRectangle(cornerRadius: 8))
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.border))
        }
    }

    private var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func row(_ project: Project) -> some View {
        Button {
            projects.openProjectID = project.id
        } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(project.name)
                        .fontWeight(.semibold)
                        .foregroundStyle(Theme.accent)
                        .multilineTextAlignment(.leading)
                    HStack(spacing: 8) {
                        Text(ProjectText.counts(project, links: model.library.links))
                            .font(.caption)
                            .foregroundStyle(Theme.muted)
                        SummaryBadge(project: project)
                    }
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
        .accessibilityIdentifier("projectRow-\(project.name)")
    }

    private func create() {
        let newName = trimmedName
        guard !newName.isEmpty, !projects.isBusy else { return }
        isNameFocused = false
        Task {
            if await projects.create(name: newName, model) != nil {
                name = ""
            }
        }
    }
}

// MARK: - Detail

private struct ProjectDetailView: View {
    @Environment(AppModel.self) private var model
    let project: Project
    let projects: ProjectsModel
    let library: LibraryModel

    @State private var isRenaming = false
    @State private var newName = ""
    @State private var confirmDelete = false
    @State private var isAddingVideos = false
    @State private var isImportingPDF = false
    @FocusState private var isNameFocused: Bool

    private var links: [SavedLink] {
        library.links.filter { $0.projectIDs.contains(project.id) }
    }

    var body: some View {
        Button {
            projects.openProjectID = nil
        } label: {
            Label(L("All projects"), systemImage: "chevron.left")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(Theme.accent)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("backToProjects")

        header

        ProjectSummaryCard(
            content: project.summary?.content,
            lastRefreshed: project.summary?.generatedAt,
            sourceCount: project.summary?.linkCount,
            inputTruncated: project.summary?.inputTruncated ?? false,
            isStale: project.summaryOutdated,
            isGenerating: projects.generatingIDs.contains(project.id),
            canGenerate: project.analysedLinkCount > 0,
            errorMessage: projects.summaryErrors[project.id]
                ?? (project.summaryStatus == .error ? L("The last update failed: \(project.summaryError ?? L("unknown error"))") : nil),
            onGenerate: { Task { await projects.generateSummary(project, model) } }
        )

        if let error = library.error {
            ErrorBanner(message: error) { library.error = nil }
        }

        VStack(alignment: .leading, spacing: 8) {
            Text(L("Videos and documents"))
                .font(.headline)
            HStack(spacing: 8) {
                Button(L("Add from library")) { isAddingVideos = true }
                    .buttonStyle(.web(.secondary, small: true))
                    .disabled(library.links.isEmpty)
                    .accessibilityIdentifier("addVideosButton")
                Button {
                    isImportingPDF = true
                } label: {
                    Label(L("Add a PDF"), systemImage: "doc.badge.plus")
                }
                .buttonStyle(.web(.secondary, small: true))
                .accessibilityIdentifier("addPDFButton")
            }
        }
        .padding(.top, 4)

        if links.isEmpty {
            Text(library.hasLoaded
                 ? L("Nothing in this project yet. Add videos or PDFs from your library, import a PDF, or share a video.")
                 : L("Loading…"))
                .foregroundStyle(Theme.muted)
        } else {
            VStack(spacing: 0) {
                ForEach(Array(links.enumerated()), id: \.element.id) { index, link in
                    if index > 0 {
                        Divider().overlay(Theme.border)
                    }
                    LinkRow(link: link, library: library, project: project)
                }
            }
            .background(.white, in: RoundedRectangle(cornerRadius: 8))
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.border))
        }

        Color.clear.frame(height: 0)
            .task(id: project.id) { await projects.refresh(project.id, model) }
            .sheet(isPresented: $isAddingVideos) {
                AddVideosSheet(project: project, projects: projects, library: library)
            }
            .sheet(isPresented: $isImportingPDF) {
                PDFImportSheet(project: project)
            }
    }

    @ViewBuilder
    private var header: some View {
        if isRenaming {
            VStack(alignment: .leading, spacing: 8) {
                TextField(L("Project name"), text: $newName)
                    .submitLabel(.done)
                    .focused($isNameFocused)
                    .onSubmit(rename)
                    .webField()
                    .accessibilityIdentifier("renameProjectField")
                HStack(spacing: 8) {
                    Button(L("Save"), action: rename)
                        .buttonStyle(.web(.primary, small: true))
                        .disabled(projects.isBusy || trimmedNewName.isEmpty)
                    Button(L("Cancel")) { isRenaming = false }
                        .buttonStyle(.web(.secondary, small: true))
                }
            }
            .card()
        } else {
            VStack(alignment: .leading, spacing: 8) {
                Text(project.name)
                    .font(.title3.bold())
                    .accessibilityIdentifier("projectTitle")
                Text(ProjectText.counts(project, links: library.links))
                    .font(.subheadline)
                    .foregroundStyle(Theme.muted)
                HStack(spacing: 8) {
                    Button(L("Rename")) {
                        newName = project.name
                        isRenaming = true
                        isNameFocused = true
                    }
                    .buttonStyle(.web(.secondary, small: true))
                    Button(L("Delete project")) { confirmDelete = true }
                        .buttonStyle(.web(.danger, small: true))
                        .accessibilityIdentifier("deleteProjectButton")
                        .confirmationDialog(
                            L("Delete the project “\(project.name)”?"),
                            isPresented: $confirmDelete,
                            titleVisibility: .visible
                        ) {
                            Button(L("Delete project"), role: .destructive) {
                                Task { await projects.delete(project, model) }
                            }
                            Button(L("Cancel"), role: .cancel) {}
                        } message: {
                            Text(L("The videos and documents stay in your library. Only the project and its summary are deleted."))
                        }
                }
            }
        }
    }

    private var trimmedNewName: String {
        newName.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func rename() {
        let name = trimmedNewName
        guard !name.isEmpty else { return }
        guard name != project.name else {
            isRenaming = false
            return
        }
        Task {
            if await projects.rename(project, to: name, model) {
                isRenaming = false
            }
        }
    }
}

/// Picks videos and documents of the library to add to a project.
private struct AddVideosSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let project: Project
    let projects: ProjectsModel
    let library: LibraryModel

    @State private var selection: Set<String> = []

    private var candidates: [ProjectChoice] {
        library.links
            .filter { !$0.projectIDs.contains(project.id) }
            .map { ProjectChoice(id: $0.id, name: $0.isPDF ? L("PDF: \($0.displayName)") : $0.displayName) }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if candidates.isEmpty {
                        Text(L("Everything in your library is already in this project."))
                            .foregroundStyle(Theme.muted)
                    } else {
                        ProjectChecklist(projects: candidates, selection: $selection, identifierPrefix: "video")
                    }
                }
                .padding(16)
            }
            .background(Theme.background)
            .navigationTitle(L("Add from library"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L("Cancel")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("Add")) {
                        Task {
                            await projects.addLinks(selection, to: project, model)
                            dismiss()
                        }
                    }
                    .disabled(selection.isEmpty || projects.isBusy)
                    .accessibilityIdentifier("confirmAddVideos")
                }
            }
        }
        .environment(\.locale, model.language.locale)
    }
}

// MARK: - Shared bits

/// "Up to date", "Needs update", "Not generated" or "Summary failed".
struct SummaryBadge: View {
    let project: Project

    var body: some View {
        if project.summary == nil {
            if project.summaryStatus == .error {
                Badge(text: L("Summary failed"), kind: .danger)
            } else {
                Badge(text: L("No summary"))
            }
        } else if project.summaryOutdated {
            Badge(text: L("Needs update"), kind: .attention)
        } else {
            Badge(text: L("Up to date"), kind: .success)
        }
    }
}

enum ProjectText {
    /// "4 videos · 3 analysed", or "3 videos and 1 document · 3 analysed". The server only gives the
    /// total, so the documents are counted among the library's items in this project.
    static func counts(_ project: Project, links: [SavedLink]) -> String {
        let documents = links.filter { $0.isPDF && $0.projectIDs.contains(project.id) }.count
        let items = SourceText.items(videos: max(0, project.linkCount - documents), documents: min(documents, project.linkCount))
        let analysed = project.analysedLinkCount == 1 ? L("1 analysed") : L("\(project.analysedLinkCount) analysed")
        return items + " · " + analysed
    }
}
