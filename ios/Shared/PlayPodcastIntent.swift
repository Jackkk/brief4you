import AppIntents
import Foundation

/// Connects `PlayPodcastIntent` (compiled into Brief4you, ShareExtension, and Brief4youWidget)
/// to the main app's `AppModel` / `PodcastPlayer` when iOS runs the intent in the background.
nonisolated enum BackgroundPlaybackBridge {
    nonisolated(unsafe) static var playHandler: (@MainActor @Sendable (String?) async -> Void)?
}

/// Interactive WidgetKit `AudioPlaybackIntent`: wakes Brief4you's audio engine in the background
/// WITHOUT bringing the app UI to the foreground. Supports both locally downloaded and remote MP3s.
struct PlayPodcastIntent: AudioPlaybackIntent {
    static var title: LocalizedStringResource { "Play Podcast" }
    static var description: IntentDescription {
        "Plays or pauses the displayed Brief4you podcast directly in the background."
    }

    @Parameter(title: "Podcast ID")
    var podcastID: String?

    init() {
        self.podcastID = nil
    }

    init(podcastID: String?) {
        self.podcastID = podcastID
    }

    func perform() async throws -> some IntentResult {
        if let handler = BackgroundPlaybackBridge.playHandler {
            await handler(podcastID)
        }
        return .result()
    }
}
