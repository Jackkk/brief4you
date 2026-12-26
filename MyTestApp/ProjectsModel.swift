import Foundation
import Observation

/// The user's projects, the one being viewed, and the work in progress on them.
@MainActor
@Observable
final class ProjectsModel {
    private(set) var projects: [Project] = []
    private(set) var hasLoaded = false
    private(set) var isLoading = false
    private(set) var isBusy = false
    private(set) var generatingIDs: Set<String> = []
    /// The project whose page is open, or nil for the list.
    var openProjectID: String?
    var error: String?
    /// Problem with the last "Generate summary" (e.g. no analysed video), shown in the summary card.
    var summaryErrors: [String: String] = [:]

    var openProject: Project? {
        openProjectID.flatMap { id in projects.first { $0.id == id } }
    }

    var choices: [ProjectChoice] { projects.map(\.choice) }

    func name(of id: String) -> String? {
        projects.first { $0.id == id }?.name
    }

    func load(_ app: AppModel, silent: Bool = false) async {
        if !silent { isLoading = true }
        defer { if !silent { isLoading = false } }
        do {
            projects = try await LinksAPI.projects()
            hasLoaded = true
            error = nil
            if let openProjectID, !projects.contains(where: { $0.id == openProjectID }) {
                self.openProjectID = nil
            }
        } catch {
            let message = app.handle(error)
            if !silent { self.error = message }
        }
    }

    /// Returns the new project, or nil if it failed (the error is shown).
    func create(name: String, _ app: AppModel) async -> Project? {
        await perform(app) {
            let project = try await LinksAPI.createProject(name: name)
            self.store(project)
            return project
        }
    }

    func rename(_ project: Project, to name: String, _ app: AppModel) async -> Bool {
        await perform(app) {
            self.store(try await LinksAPI.renameProject(id: project.id, name: name))
            return true
        } ?? false
    }

    /// Deletes the project; its videos stay in the library.
    func delete(_ project: Project, _ app: AppModel) async {
        let deleted: Bool? = await perform(app) {
            try await LinksAPI.deleteProject(id: project.id)
            return true
        }
        guard deleted == true else { return }
        projects.removeAll { $0.id == project.id }
        if openProjectID == project.id { openProjectID = nil }
        await app.library.load(app)
    }

    func addLinks(_ linkIDs: Set<String>, to project: Project, _ app: AppModel) async {
        guard !linkIDs.isEmpty else { return }
        let added: Bool? = await perform(app) {
            self.store(try await LinksAPI.addLinks(Array(linkIDs), toProject: project.id))
            return true
        }
        if added == true { await app.library.load(app) }
    }

    func remove(_ link: SavedLink, from project: Project, _ app: AppModel) async {
        let removed: Bool? = await perform(app) {
            try await LinksAPI.removeLink(link.id, fromProject: project.id)
            return true
        }
        guard removed == true else { return }
        await app.library.load(app)
        await refresh(project.id, app)
    }

    /// Sets exactly which projects the link belongs to (from the library's "Projects" sheet).
    func setProjects(_ ids: Set<String>, for link: SavedLink, _ app: AppModel) async -> Bool {
        let updated: SavedLink? = await perform(app) {
            try await LinksAPI.setProjects(linkID: link.id, projectIDs: Array(ids))
        }
        guard let updated else { return false }
        app.library.replace(updated)
        await load(app)
        return true
    }

    /// Writes the combined summary now. A Gemini failure comes back inside the project
    /// (`summary_status` "error", previous summary kept); a 400 means nothing to summarise.
    func generateSummary(_ project: Project, _ app: AppModel) async {
        generatingIDs.insert(project.id)
        summaryErrors[project.id] = nil
        defer { generatingIDs.remove(project.id) }
        do {
            store(try await LinksAPI.generateSummary(projectID: project.id))
        } catch {
            summaryErrors[project.id] = app.handle(error)
            await refresh(project.id, app)
        }
    }

    func refresh(_ id: String, _ app: AppModel) async {
        do {
            store(try await LinksAPI.project(id: id))
        } catch LinksAPI.APIError.notFound {
            projects.removeAll { $0.id == id }
            if openProjectID == id { openProjectID = nil }
        } catch {
            self.error = app.handle(error)
        }
    }

    private func store(_ project: Project) {
        if let index = projects.firstIndex(where: { $0.id == project.id }) {
            projects[index] = project
        } else {
            projects.append(project)
        }
        projects.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private func perform<T>(_ app: AppModel, _ action: () async throws -> T) async -> T? {
        isBusy = true
        error = nil
        defer { isBusy = false }
        do {
            return try await action()
        } catch {
            self.error = app.handle(error)
            return nil
        }
    }
}
