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

    func load(_ app: AppModel) async {
        async let podcast = try? LinksAPI.podcastPrompt()
        do {
            prompts = try await LinksAPI.prompts().sorted { $0.position < $1.position }
            hasLoaded = true
            error = nil
        } catch {
            self.error = app.handle(error)
        }
        if let loaded = await podcast { podcastPrompt = loaded }
        await voices.load(app)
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
