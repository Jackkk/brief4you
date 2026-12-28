import Foundation
import Observation

/// The prompts sent to Gemini for every video (admins only).
@MainActor
@Observable
final class PromptsModel {
    private(set) var prompts: [Prompt] = []
    private(set) var hasLoaded = false
    private(set) var isBusy = false
    var error: String?
    /// How Gemini writes podcast scripts (nil until loaded, or if the server has no podcasts yet).
    private(set) var podcastPrompt: PodcastPrompt?
    private(set) var isSavingPodcastPrompt = false
    var podcastPromptError: String?
    /// The voices sent to Google and Fish Audio with podcast scripts.
    let voices = PodcastVoicesModel()
    /// How Gemini writes chapters for videos without creator chapters (nil on an older server).
    private(set) var chapterPrompt: PodcastPrompt?
    private(set) var isSavingChapterPrompt = false
    var chapterPromptError: String?
    /// The library's default view and picture sizes (nil on an older server).
    private(set) var display: DisplaySettings?
    private(set) var isSavingDisplay = false
    var displayError: String?

    func load(_ app: AppModel) async {
        async let podcast = try? LinksAPI.podcastPrompt()
        async let chapters = try? LinksAPI.chapterPrompt()
        async let display = try? LinksAPI.adminDisplaySettings()
        do {
            prompts = try await LinksAPI.prompts().sorted { $0.position < $1.position }
            hasLoaded = true
            error = nil
        } catch {
            self.error = app.handle(error)
        }
        if let loaded = await podcast { podcastPrompt = loaded }
        if let loaded = await chapters { chapterPrompt = loaded }
        if let loaded = await display { self.display = loaded }
        await voices.load(app)
    }

    /// Saves the chapter instruction, or puts the default back when `reset` is true.
    @discardableResult
    func saveChapterPrompt(_ instruction: String?, _ app: AppModel) async -> Bool {
        isSavingChapterPrompt = true
        chapterPromptError = nil
        defer { isSavingChapterPrompt = false }
        do {
            if let instruction {
                chapterPrompt = try await LinksAPI.updateChapterPrompt(instruction)
            } else {
                chapterPrompt = try await LinksAPI.resetChapterPrompt()
            }
            return true
        } catch {
            chapterPromptError = app.handle(error)
            return false
        }
    }

    /// Saves the library display settings (nil puts the defaults back) and applies them at once.
    @discardableResult
    func saveDisplay(_ changes: DisplaySettings.Changes?, _ app: AppModel) async -> Bool {
        isSavingDisplay = true
        displayError = nil
        defer { isSavingDisplay = false }
        do {
            let saved = if let changes {
                try await LinksAPI.saveDisplaySettings(changes)
            } else {
                try await LinksAPI.resetDisplaySettings()
            }
            display = saved
            app.library.use(saved)
            return true
        } catch {
            displayError = app.handle(error)
            return false
        }
    }

    /// Saves the podcast script instruction, or puts the default back when `reset` is true.
    @discardableResult
    func savePodcastPrompt(_ instruction: String?, _ app: AppModel) async -> Bool {
        isSavingPodcastPrompt = true
        podcastPromptError = nil
        defer { isSavingPodcastPrompt = false }
        do {
            if let instruction {
                podcastPrompt = try await LinksAPI.updatePodcastPrompt(instruction)
            } else {
                podcastPrompt = try await LinksAPI.resetPodcastPrompt()
            }
            return true
        } catch {
            podcastPromptError = app.handle(error)
            return false
        }
    }

    /// Runs a change on the server, then reloads the list. Returns false if it failed.
    @discardableResult
    func run(_ app: AppModel, _ action: @escaping @Sendable () async throws -> Void) async -> Bool {
        isBusy = true
        defer { isBusy = false }
        do {
            try await action()
            await load(app)
            return true
        } catch {
            self.error = app.handle(error)
            await load(app)
            return false
        }
    }

    /// Swaps a prompt with its neighbour, then saves the new positions (1, 2, 3, …).
    func move(from index: Int, by delta: Int, _ app: AppModel) async {
        var order = prompts
        guard order.indices.contains(index + delta) else { return }
        order.swapAt(index, index + delta)
        let changes = order.enumerated()
            .map { (prompt: $0.element, position: $0.offset + 1) }
            .filter { $0.prompt.position != $0.position }
        await run(app) {
            for change in changes {
                try await LinksAPI.updatePrompt(id: change.prompt.id, .init(position: change.position))
            }
        }
    }
}
