import SwiftUI

/// Loads a video's chapters: asks what the server has (free), makes them the first time (POST),
/// and waits while another request is making them.
@MainActor
@Observable
final class ChaptersLoader {
    enum State: Equatable {
        case loading
        /// Making them for the first time (can take up to ~30 s).
        case making
        case loaded(VideoChapters)
        /// The server has no chapters yet (older server).
        case notSupported
        case failed(String, canRetry: Bool)
    }

    let linkID: String
    private(set) var state: State = .loading
    /// Chapters already loaded during this launch, so reopening a video is instant.
    private static var cache: [String: VideoChapters] = [:]

    init(linkID: String) {
        self.linkID = linkID
        if let cached = Self.cache[linkID] { state = .loaded(cached) }
    }

    var chapters: VideoChapters? {
        if case .loaded(let chapters) = state { chapters } else { nil }
    }

    func load(_ app: AppModel) async {
        if case .loaded = state { return }
        state = .loading
        await run(app) {
            let saved = try await LinksAPI.chapters(linkID: self.linkID)
            switch saved.status {
            case .none:
                return try await self.make()
            case .error where saved.retryable:
                return try await self.make()
            case .pending:
                self.state = .making
                return try await self.waitWhilePending()
            default:
                return saved
            }
        }
    }

    /// The Retry button: asks the server to try again.
    func retry(_ app: AppModel) async {
        await run(app) { try await self.make() }
    }

    private func make() async throws -> VideoChapters {
        state = .making
        let result = try await LinksAPI.makeChapters(linkID: linkID)
        return result.status == .pending ? try await waitWhilePending() : result
    }

    /// Asks again every 3 seconds, for up to 3 minutes (after that the server starts over).
    private func waitWhilePending() async throws -> VideoChapters {
        for _ in 0..<60 {
            try await Task.sleep(for: .seconds(3))
            let current = try await LinksAPI.chapters(linkID: linkID)
            if current.status != .pending { return current }
        }
        return VideoChapters(status: .error, message: L("Making the chapters is taking too long. Try again."), retryable: true)
    }

    private func run(_ app: AppModel, _ work: @escaping () async throws -> VideoChapters) async {
        do {
            let result = try await work()
            if result.status == .error {
                state = .failed(result.message ?? L("The chapters couldn't be made."), canRetry: result.retryable)
            } else {
                if result.status == .done || result.status == .unavailable { Self.cache[linkID] = result }
                state = .loaded(result)
            }
        } catch is CancellationError {
            return
        } catch let error as LinksAPI.ChaptersError {
            switch error {
            case .notSupported: state = .notSupported
            case .refused(let message): state = .failed(message, canRetry: false)
            case .failed(let message): state = .failed(message, canRetry: true)
            }
        } catch {
            state = .failed(app.handle(error), canRetry: true)
        }
    }

    static func clearCache() {
        cache = [:]
    }
}

/// A saved YouTube video in the official YouTube player, with its chapters below: tap one to jump to it.
struct VideoPlayerScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    let link: SavedLink

    @State private var player: YouTubePlayerController
    @State private var chapters: ChaptersLoader

    init(link: SavedLink) {
        self.link = link
        _player = State(initialValue: YouTubePlayerController(videoID: link.videoID ?? ""))
        _chapters = State(initialValue: ChaptersLoader(linkID: link.id))
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                playerArea
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        header
                        chaptersCard
                    }
                    .padding(16)
                    .frame(maxWidth: 860)
                    .frame(maxWidth: .infinity)
                }
            }
            .background(Theme.background)
            .navigationTitle(L("Video"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("Done")) { dismiss() }
                        .accessibilityIdentifier("closePlayer")
                }
            }
        }
        .environment(\.locale, model.language.locale)
        .task {
            // The video takes over the sound: pause the podcast.
            if model.player.isPlaying { model.player.pause() }
            await chapters.load(model)
        }
    }

    // MARK: - Player

    private var playerArea: some View {
        ZStack {
            Color.black
            if link.embeddable == false {
                unavailableInApp(L("The owner of this video doesn't allow it to be played in other apps."))
            } else {
                YouTubePlayerView(controller: player)
                    .opacity(player.state == .ready ? 1 : 0.01)
                switch player.state {
                case .loading:
                    ProgressView()
                        .tint(.white)
                        .accessibilityLabel(L("Loading the video…"))
                case .ready:
                    EmptyView()
                case .failed(let message):
                    unavailableInApp(message, canRetry: true)
                }
            }
        }
        .aspectRatio(16 / 9, contentMode: .fit)
        .frame(maxWidth: .infinity)
        .background(Color.black)
    }

    private func unavailableInApp(_ message: String, canRetry: Bool = false) -> some View {
        VStack(spacing: 12) {
            Text(message)
                .font(.subheadline)
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
                .accessibilityIdentifier("playerError")
            HStack(spacing: 8) {
                if canRetry {
                    Button(L("Retry")) { player.reload() }
                        .buttonStyle(.web(.secondary, small: true))
                }
                openInYouTubeButton(at: Int(player.currentTime))
            }
        }
        .padding(20)
    }

    private func openInYouTubeButton(at seconds: Int = 0) -> some View {
        Button {
            if let url = link.youTubeURL(at: seconds) { openURL(url) }
        } label: {
            Label(L("Open in YouTube"), systemImage: "arrow.up.right.square")
        }
        .buttonStyle(.web(.secondary, small: true))
        .accessibilityIdentifier("openInYouTube")
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(link.displayName)
                .font(.headline)
                .foregroundStyle(Theme.text)
                .accessibilityAddTraits(.isHeader)
            HStack(spacing: 8) {
                if let duration = link.durationSeconds ?? chapters.chapters?.duration {
                    Text(TimeText.clock(duration))
                        .font(.footnote.monospacedDigit())
                        .foregroundStyle(Theme.muted)
                        .accessibilityLabel(L("Length: \(TimeText.spoken(duration))"))
                }
                Spacer()
                openInYouTubeButton(at: Int(player.currentTime))
            }
        }
    }

    // MARK: - Chapters

    private var chaptersCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(L("Chapters"))
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                if let source = chapters.chapters?.source, chapters.chapters?.status == .done {
                    sourceBadge(source)
                }
            }
            switch chapters.state {
            case .loading:
                waiting(L("Loading the chapters…"))
            case .making:
                waiting(L("Preparing the chapters… The first time takes up to 30 seconds."))
            case .notSupported:
                note(L("Chapters aren't available on this server yet."))
            case .failed(let message, let canRetry):
                VStack(alignment: .leading, spacing: 8) {
                    Text(message)
                        .font(.subheadline)
                        .foregroundStyle(Theme.danger)
                        .accessibilityIdentifier("chaptersError")
                    if canRetry {
                        Button(L("Retry")) { Task { await chapters.retry(model) } }
                            .buttonStyle(.web(.secondary, small: true))
                            .accessibilityIdentifier("retryChapters")
                    }
                }
            case .loaded(let result):
                if result.status == .done, !result.chapters.isEmpty {
                    chapterList(result)
                } else {
                    note(result.message ?? L("This video has no chapters."))
                }
            }
        }
        .card()
    }

    private func sourceBadge(_ source: VideoChapters.Source) -> some View {
        Label(source == .creator ? L("From the creator") : L("AI chapters"),
              systemImage: source == .creator ? "person.fill" : "sparkles")
            .font(.caption.weight(.medium))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .foregroundStyle(source == .creator ? Theme.text : Theme.accent)
            .background(source == .creator ? Theme.badgeBackground : Theme.noticeBackground, in: Capsule())
            .accessibilityIdentifier("chapterSource")
    }

    private func chapterList(_ result: VideoChapters) -> some View {
        let current = player.state == .ready && player.currentTime > 0 ? result.current(at: player.currentTime) : nil
        return VStack(alignment: .leading, spacing: 0) {
            if result.source == .ai {
                Text(L("Made by AI from the transcript: titles and times may be approximate."))
                    .font(.caption)
                    .foregroundStyle(Theme.muted)
                    .padding(.bottom, 8)
            }
            ForEach(result.chapters) { chapter in
                let isCurrent = current == chapter
                Button {
                    if case .failed = player.state, let url = link.youTubeURL(at: chapter.start) {
                        openURL(url)
                    } else if link.embeddable == false, let url = link.youTubeURL(at: chapter.start) {
                        openURL(url)
                    } else {
                        player.seek(to: chapter.start)
                    }
                } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Text(TimeText.clock(chapter.start))
                            .font(.subheadline.monospacedDigit().weight(.semibold))
                            .foregroundStyle(Theme.accent)
                            .frame(minWidth: 52, alignment: .leading)
                        Text(chapter.title)
                            .font(.subheadline)
                            .foregroundStyle(Theme.text)
                            .multilineTextAlignment(.leading)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        if isCurrent {
                            Image(systemName: "speaker.wave.2.fill")
                                .font(.caption)
                                .foregroundStyle(Theme.accent)
                                .accessibilityHidden(true)
                        }
                    }
                    .padding(.vertical, 10)
                    .padding(.horizontal, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(isCurrent ? Theme.noticeBackground : .clear, in: RoundedRectangle(cornerRadius: 6))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(TimeText.spoken(chapter.start)), \(chapter.title)")
                .accessibilityValue(isCurrent ? L("Playing") : "")
                .accessibilityHint(L("Plays the video from this chapter"))
                .accessibilityIdentifier("chapter-\(chapter.start)")
                if chapter != result.chapters.last {
                    Divider().overlay(Theme.border)
                }
            }
        }
    }

    private func waiting(_ text: String) -> some View {
        HStack(spacing: 8) {
            ProgressView()
            Text(text)
        }
        .font(.subheadline)
        .foregroundStyle(Theme.muted)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("chaptersLoading")
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.subheadline)
            .foregroundStyle(Theme.muted)
            .accessibilityIdentifier("chaptersNote")
    }
}
