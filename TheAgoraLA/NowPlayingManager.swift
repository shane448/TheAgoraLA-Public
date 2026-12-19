import Foundation
@preconcurrency import MediaPlayer
#if canImport(UIKit)
import UIKit
#endif

/// Publishes lock-screen, Control Center, CarPlay and AirPods information, and routes
/// their buttons back to the player. Updated on play, pause, seek and duration changes
/// only: the system advances the elapsed time itself from the playback rate.
@MainActor
final class NowPlayingManager {
    static let shared = NowPlayingManager()
    private init() { configureRemoteCommands() }

    private let infoCenter = MPNowPlayingInfoCenter.default()
    private let commandCenter = MPRemoteCommandCenter.shared()
    private var nowPlayingInfo: [String: Any] = [:]
    private var artworkTask: Task<Void, Never>?
    private var artworkURL: URL?
    private var metadata = (title: "", artist: "The Agora")
    static let defaultArtist = "The Agora"

    // Control hooks set by the app
    var playHandler: (() -> Void)?
    var pauseHandler: (() -> Void)?
    var toggleHandler: (() -> Void)?
    var skipForwardHandler: (() -> Void)?
    var skipBackwardHandler: (() -> Void)?
    var seekHandler: ((Double) -> Void)?

    /// Sets what the lock screen shows without disturbing the elapsed time or rate.
    func setMetadata(title: String, artist: String = NowPlayingManager.defaultArtist, artworkURL: URL?) {
        metadata = (title, artist)
        applyMetadata(title: title, artist: artist)
        loadArtwork(from: artworkURL)
    }

    /// Shows a waiting check-in on the lock screen, so a listener whose podcast just
    /// paused can see why without unlocking.
    func showCheckIn(question: String) {
        applyMetadata(title: "Check-in: \(question)", artist: "Open Agora to answer")
    }

    /// Puts the episode's own title back after a check-in.
    func restoreEpisodeMetadata() {
        applyMetadata(title: metadata.title, artist: metadata.artist)
    }

    func update(elapsed: Double, isPlaying: Bool, duration: Double?) {
        if let duration, duration.isFinite, duration > 0 {
            nowPlayingInfo[MPMediaItemPropertyPlaybackDuration] = duration
        }
        nowPlayingInfo[MPNowPlayingInfoPropertyElapsedPlaybackTime] = elapsed.isFinite ? max(elapsed, 0) : 0
        nowPlayingInfo[MPNowPlayingInfoPropertyPlaybackRate] = isPlaying ? 1.0 : 0.0
        nowPlayingInfo[MPNowPlayingInfoPropertyDefaultPlaybackRate] = 1.0
        infoCenter.nowPlayingInfo = nowPlayingInfo
        infoCenter.playbackState = isPlaying ? .playing : .paused
    }

    private func applyMetadata(title: String, artist: String) {
        nowPlayingInfo[MPMediaItemPropertyTitle] = title
        nowPlayingInfo[MPMediaItemPropertyArtist] = artist
        nowPlayingInfo[MPNowPlayingInfoPropertyMediaType] = NSNumber(value: MPNowPlayingInfoMediaType.audio.rawValue)
        infoCenter.nowPlayingInfo = nowPlayingInfo
    }

    private func loadArtwork(from url: URL?) {
        guard url != artworkURL else { return }
        artworkURL = url
        artworkTask?.cancel()
        nowPlayingInfo[MPMediaItemPropertyArtwork] = nil
        infoCenter.nowPlayingInfo = nowPlayingInfo
        guard let url, url.scheme == "https" || url.scheme == "http" else { return }
        artworkTask = Task { [weak self] in
            guard let (data, response) = try? await URLSession.shared.data(from: url),
                  (response as? HTTPURLResponse).map({ (200...299).contains($0.statusCode) }) ?? true,
                  data.count <= 8 * 1_024 * 1_024,
                  !Task.isCancelled,
                  let artwork = Self.makeArtwork(from: data) else { return }
            guard let self, self.artworkURL == url else { return }
            self.nowPlayingInfo[MPMediaItemPropertyArtwork] = artwork
            self.infoCenter.nowPlayingInfo = self.nowPlayingInfo
        }
    }

    /// The artwork's image handler is called on a background queue, so it is built
    /// outside the main actor and only captures the decoded image.
    nonisolated private static func makeArtwork(from data: Data) -> MPMediaItemArtwork? {
        #if canImport(UIKit)
        guard let image = UIImage(data: data) else { return nil }
        return MPMediaItemArtwork(boundsSize: image.size) { _ in image }
        #else
        return nil
        #endif
    }

    private func configureRemoteCommands() {
        commandCenter.playCommand.isEnabled = true
        commandCenter.pauseCommand.isEnabled = true
        commandCenter.togglePlayPauseCommand.isEnabled = true
        commandCenter.skipForwardCommand.isEnabled = true
        commandCenter.skipBackwardCommand.isEnabled = true
        commandCenter.changePlaybackPositionCommand.isEnabled = true
        commandCenter.skipForwardCommand.preferredIntervals = [15]
        commandCenter.skipBackwardCommand.preferredIntervals = [15]

        commandCenter.playCommand.addTarget { _ in
            Task { @MainActor in NowPlayingManager.shared.playHandler?() }
            return .success
        }
        commandCenter.pauseCommand.addTarget { _ in
            Task { @MainActor in NowPlayingManager.shared.pauseHandler?() }
            return .success
        }
        commandCenter.togglePlayPauseCommand.addTarget { _ in
            Task { @MainActor in NowPlayingManager.shared.handleToggle() }
            return .success
        }
        commandCenter.skipForwardCommand.addTarget { _ in
            Task { @MainActor in NowPlayingManager.shared.skipForwardHandler?() }
            return .success
        }
        commandCenter.skipBackwardCommand.addTarget { _ in
            Task { @MainActor in NowPlayingManager.shared.skipBackwardHandler?() }
            return .success
        }
        commandCenter.changePlaybackPositionCommand.addTarget { event in
            guard let event = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            let position = event.positionTime
            Task { @MainActor in NowPlayingManager.shared.seekHandler?(position) }
            return .success
        }
    }

    private func handleToggle() {
        if let toggleHandler {
            toggleHandler()
        } else if let rate = nowPlayingInfo[MPNowPlayingInfoPropertyPlaybackRate] as? Double, rate > 0 {
            pauseHandler?()
        } else {
            playHandler?()
        }
    }
}
