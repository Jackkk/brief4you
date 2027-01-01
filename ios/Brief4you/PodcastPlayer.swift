import AVFoundation
import MediaPlayer
import Observation
import WidgetKit

/// Plays one podcast at a time from its file on the iPhone. Keeps playing when the screen is
/// locked, and shows on the lock screen with play/pause and ±15 s buttons.
@MainActor
@Observable
final class PodcastPlayer {
    struct Track: Equatable {
        let id: String
        let title: String
        let subtitle: String
        let fileURL: URL
    }

    static let playbackRates: [Float] = [0.8, 0.9, 1.0, 1.2, 1.5, 2.0]
    private static let playbackRateKey = "brief4you_playback_speed"

    static func rateLabel(_ rate: Float) -> String {
        if abs(rate - rate.rounded()) < 0.01 { return "\(Int(rate.rounded()))×" }
        let formatted = Double(rate).formatted(.number.precision(.fractionLength(1)).locale(AppLanguage.current.locale))
        return "\(formatted)×"
    }

    private(set) var track: Track?
    private(set) var isPlaying = false
    private(set) var currentTime: TimeInterval = 0
    private(set) var duration: TimeInterval = 0
    private(set) var playbackRate: Float = {
        let saved = UserDefaults.standard.float(forKey: "brief4you_playback_speed")
        return [Float(0.8), 0.9, 1.0, 1.2, 1.5, 2.0].contains(saved) ? saved : 1.0
    }()
    var error: String?

    @ObservationIgnored private var player: AVAudioPlayer?
    @ObservationIgnored private var ticker: Task<Void, Never>?
    @ObservationIgnored private var remoteCommandsReady = false
    @ObservationIgnored private var finishObserver: FinishObserver?

    /// Starts the podcast, or resumes it if it is already loaded.
    func play(_ newTrack: Track) {
        if track == newTrack, let player {
            resume(player)
            return
        }
        stop()
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
            try AVAudioSession.sharedInstance().setActive(true)
            let player = try AVAudioPlayer(contentsOf: newTrack.fileURL)
            let observer = FinishObserver { [weak self] in
                Task { @MainActor in self?.finished() }
            }
            player.delegate = observer
            player.enableRate = true
            player.rate = playbackRate
            player.prepareToPlay()
            finishObserver = observer
            self.player = player
            track = newTrack
            duration = player.duration
            currentTime = 0
            error = nil
            setUpRemoteCommands()
            resume(player)
        } catch {
            self.error = L("Couldn't play this podcast: the file on this iPhone can't be read. Delete it here and download it again.")
            stop()
        }
    }

    func pause() {
        player?.pause()
        isPlaying = false
        ticker?.cancel()
        updateNowPlaying()
        WidgetSnapshot.setPlaying(false, podcastID: track?.id)
        WidgetCenter.shared.reloadAllTimelines()
    }

    func togglePlayPause() {
        guard let player else { return }
        if player.isPlaying { pause() } else { resume(player) }
    }

    func skip(by seconds: TimeInterval) {
        seek(to: currentTime + seconds)
    }

    func setPlaybackRate(_ rate: Float) {
        playbackRate = rate
        UserDefaults.standard.set(rate, forKey: Self.playbackRateKey)
        if let player {
            player.enableRate = true
            player.rate = rate
        }
        updateNowPlaying()
    }

    func seek(to time: TimeInterval) {
        guard let player else { return }
        player.currentTime = min(max(time, 0), max(player.duration - 0.5, 0))
        currentTime = player.currentTime
        updateNowPlaying()
    }

    /// Stops and closes the player (e.g. when the podcast's file is deleted).
    func stop() {
        ticker?.cancel()
        player?.stop()
        player = nil
        finishObserver = nil
        track = nil
        isPlaying = false
        currentTime = 0
        duration = 0
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        WidgetSnapshot.setPlaying(false)
        WidgetCenter.shared.reloadAllTimelines()
    }

    private func resume(_ player: AVAudioPlayer) {
        if player.currentTime >= player.duration - 0.5 { player.currentTime = 0 }
        player.enableRate = true
        player.rate = playbackRate
        player.play()
        isPlaying = true
        startTicker()
        updateNowPlaying()
        WidgetSnapshot.setPlaying(true, podcastID: track?.id)
        WidgetCenter.shared.reloadAllTimelines()
    }

    private func finished() {
        isPlaying = false
        ticker?.cancel()
        currentTime = duration
        updateNowPlaying()
        WidgetSnapshot.setPlaying(false, podcastID: track?.id)
        WidgetCenter.shared.reloadAllTimelines()
    }

    private func startTicker() {
        ticker?.cancel()
        ticker = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(500))
                guard let self, let player = self.player else { return }
                self.currentTime = player.currentTime
            }
        }
    }

    private func updateNowPlaying() {
        guard let track else { return }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = [
            MPMediaItemPropertyTitle: track.title,
            MPMediaItemPropertyArtist: track.subtitle,
            MPMediaItemPropertyPlaybackDuration: duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: currentTime,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? Double(playbackRate) : 0.0,
        ]
    }

    private func setUpRemoteCommands() {
        guard !remoteCommandsReady else { return }
        remoteCommandsReady = true
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.addTarget { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let player = self.player else { return .noActionableNowPlayingItem }
                self.resume(player)
                return .success
            }
        }
        center.pauseCommand.addTarget { [weak self] _ in
            MainActor.assumeIsolated {
                self?.pause()
                return .success
            }
        }
        center.togglePlayPauseCommand.addTarget { [weak self] _ in
            MainActor.assumeIsolated {
                self?.togglePlayPause()
                return .success
            }
        }
        center.skipForwardCommand.preferredIntervals = [15]
        center.skipForwardCommand.addTarget { [weak self] _ in
            MainActor.assumeIsolated {
                self?.skip(by: 15)
                return .success
            }
        }
        center.skipBackwardCommand.preferredIntervals = [15]
        center.skipBackwardCommand.addTarget { [weak self] _ in
            MainActor.assumeIsolated {
                self?.skip(by: -15)
                return .success
            }
        }
        center.changePlaybackPositionCommand.addTarget { [weak self] event in
            MainActor.assumeIsolated {
                guard let event = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
                self?.seek(to: event.positionTime)
                return .success
            }
        }
    }
}

/// AVAudioPlayer reports the end of the file to a delegate object.
private final class FinishObserver: NSObject, AVAudioPlayerDelegate {
    private let onFinish: @Sendable () -> Void

    init(onFinish: @escaping @Sendable () -> Void) {
        self.onFinish = onFinish
    }

    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        onFinish()
    }
}
