import AVFoundation
import Combine

extension Notification.Name {
    static let audioDurationUpdated = Notification.Name("AudioDurationUpdated")
}

@MainActor
final class AudioPlayerManager: ObservableObject {
    /// How often the playback position is published. Fine enough for the slider and
    /// check-in timing, coarse enough to keep redraws and battery use low.
    static let timeUpdateInterval = 0.25

    @Published private(set) var isPlaying = false
    @Published private(set) var currentTime: Double = 0
    @Published private(set) var duration: Double = 0
    @Published private(set) var isBuffering: Bool = false
    @Published private(set) var playbackError: String?
    @Published private(set) var loadedURL: URL?

    /// Sends the landing position after a seek finishes, so Now Playing can resync once.
    let seekCompleted = PassthroughSubject<Double, Never>()

    private var player: AVPlayer?
    private var timeObserver: Any?
    private var itemObservers = Set<AnyCancellable>()
    private var sessionObservers = Set<AnyCancellable>()
    private var wasPlayingBeforeInterruption = false
    /// When the system (not the listener) last paused playback, such as a stall or a call.
    private var systemPausedAt: Date?
    private var loadGeneration = 0
    private var seekGeneration = 0
    private var isSeeking = false
    /// A seek requested before the item can seek; applied as soon as it is ready.
    private var pendingSeek: Double?
    private(set) var playbackIsHeld = false

    init() {
        observeAudioSession()
    }

    // MARK: - Loading

    func load(url: URL, initialPosition: Double = 0) {
        loadGeneration += 1
        let generation = loadGeneration

        pause()
        removeTimeObserver()
        player?.replaceCurrentItem(with: nil)
        player = nil
        itemObservers.removeAll()
        wasPlayingBeforeInterruption = false
        systemPausedAt = nil
        playbackIsHeld = false
        seekGeneration += 1
        isSeeking = false
        pendingSeek = nil

        isPlaying = false
        currentTime = initialPosition
        duration = 0
        playbackError = nil
        loadedURL = nil

        let item = AVPlayerItem(url: url)
        isBuffering = true

        item.publisher(for: \.status)
            .receive(on: DispatchQueue.main)
            .sink { [weak self, weak item] status in
                guard let self, let item, self.loadGeneration == generation else { return }
                switch status {
                case .readyToPlay:
                    self.isBuffering = self.player?.timeControlStatus == .waitingToPlayAtSpecifiedRate
                    self.playbackError = nil
                    self.updateDuration(item.duration.seconds)
                    if let pending = self.pendingSeek {
                        self.pendingSeek = nil
                        self.seek(to: pending)
                    }
                case .failed:
                    self.isBuffering = false
                    self.isPlaying = false
                    self.playbackError = Self.listenerMessage(for: item.error)
                default:
                    break
                }
            }
            .store(in: &itemObservers)

        // Streams can report their length after they become ready.
        item.publisher(for: \.duration)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] time in
                guard let self, self.loadGeneration == generation else { return }
                self.updateDuration(time.seconds)
            }
            .store(in: &itemObservers)

        let newPlayer = AVPlayer(playerItem: item)
        newPlayer.automaticallyWaitsToMinimizeStalling = true

        // Keep isPlaying truthful when the system pauses audio (route changes, stalls),
        // so the Play button never needs a second tap to recover. Buffering is shown only
        // while the player is actually waiting to play, never while it is paused.
        newPlayer.publisher(for: \.timeControlStatus)
            .receive(on: DispatchQueue.main)
            .sink { [weak self, weak newPlayer] status in
                guard let self, let newPlayer, self.loadGeneration == generation, self.player === newPlayer else { return }
                switch status {
                case .playing:
                    self.isBuffering = false
                    self.playbackError = nil
                case .waitingToPlayAtSpecifiedRate:
                    self.isBuffering = newPlayer.reasonForWaitingToPlay != .noItemToPlay
                case .paused:
                    if newPlayer.currentItem?.status != .unknown {
                        self.isBuffering = false
                    }
                    // A new player's first "paused" report arrives after this turn of the
                    // main thread. If playback started meanwhile, that report is stale, and
                    // believing it would stop check-ins from being asked.
                    if self.isPlaying, newPlayer.timeControlStatus == .paused {
                        self.systemPausedAt = Date()
                        self.isPlaying = false
                    }
                @unknown default:
                    break
                }
            }
            .store(in: &itemObservers)

        player = newPlayer
        loadedURL = url

        NotificationCenter.default.publisher(for: .AVPlayerItemFailedToPlayToEndTime, object: item)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] note in
                guard let self, self.loadGeneration == generation else { return }
                let error = note.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error
                self.playbackError = Self.listenerMessage(for: error)
                self.isPlaying = false
                self.isBuffering = false
            }
            .store(in: &itemObservers)

        NotificationCenter.default.publisher(for: .AVPlayerItemDidPlayToEndTime, object: item)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self, self.loadGeneration == generation else { return }
                self.isPlaying = false
                self.systemPausedAt = nil
                self.isBuffering = false
                if self.duration.isFinite, self.duration > 0 {
                    self.currentTime = self.duration
                }
            }
            .store(in: &itemObservers)

        observeTime()
    }

    /// Rebuilds a stream that failed (a dropped connection, a tunnel) at the listener's
    /// place, preserving the playback state and any check-in hold.
    func reloadAfterError() {
        guard let url = loadedURL else { return }
        replaceSource(url: url)
    }

    /// Swap a stream for its complete download without losing position, playback or
    /// the check-in hold. Publish only the restored clock, never a transient zero.
    func replaceSource(url: URL) {
        let resumeAt = currentTime
        let knownDuration = duration
        let held = playbackIsHeld
        let resumePlaying = isPlaying
        load(url: url, initialPosition: resumeAt)
        playbackIsHeld = held
        // It's the same audio, so the slider keeps its length instead of jumping.
        duration = knownDuration
        seek(to: resumeAt)
        if resumePlaying, !held { play() }
    }

    // MARK: - Transport

    func play() {
        guard !playbackIsHeld else { return }
        if loadedURL != nil, player?.currentItem?.status == .failed || playbackError != nil {
            // A failed item never plays again; reload it at the same position.
            reloadAfterError()
        }
        guard let player else { return }
        configureAudioSession()
        if duration.isFinite, duration > 0, currentTime >= duration - 0.5 {
            seek(to: 0)
        }
        player.play()
        systemPausedAt = nil
        isPlaying = true
    }

    func pause() {
        player?.pause()
        systemPausedAt = nil
        isPlaying = false
    }

    func setPlaybackHeld(_ held: Bool) {
        playbackIsHeld = held
        if held {
            wasPlayingBeforeInterruption = false
            pause()
        }
    }

    func seek(to seconds: Double) {
        guard seconds.isFinite else { return }
        let nonnegativeSeconds = max(seconds, 0)
        let boundedSeconds = duration.isFinite && duration > 0
            ? min(nonnegativeSeconds, duration)
            : nonnegativeSeconds
        currentTime = boundedSeconds

        guard let player, player.currentItem?.status == .readyToPlay else {
            pendingSeek = boundedSeconds
            return
        }
        pendingSeek = nil
        seekGeneration += 1
        let generation = seekGeneration
        isSeeking = true
        let time = CMTime(seconds: boundedSeconds, preferredTimescale: 600)
        // Until the seek lands, periodic ticks still report the old position; ignoring
        // them keeps the slider from jumping back after the listener lets go.
        player.seek(to: time) { [weak self] finished in
            Task { @MainActor [weak self] in
                guard let self, self.seekGeneration == generation else { return }
                self.isSeeking = false
                if finished, let landed = self.player?.currentTime().seconds, landed.isFinite {
                    self.currentTime = landed
                }
                self.seekCompleted.send(self.currentTime)
            }
        }
    }

    // MARK: - Observation

    private func observeTime() {
        guard let player else { return }
        let interval = CMTime(seconds: Self.timeUpdateInterval, preferredTimescale: 600)
        timeObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            let seconds = time.seconds
            MainActor.assumeIsolated {
                self?.handleTick(seconds)
            }
        }
    }

    private func handleTick(_ seconds: Double) {
        guard !isSeeking, seconds.isFinite else { return }
        if currentTime != seconds {
            currentTime = seconds
        }
        if let itemDuration = player?.currentItem?.duration.seconds {
            updateDuration(itemDuration)
        }
    }

    private func updateDuration(_ seconds: Double) {
        guard seconds.isFinite, seconds > 0, seconds != duration else { return }
        duration = seconds
        NotificationCenter.default.post(
            name: .audioDurationUpdated,
            object: nil,
            userInfo: ["duration": seconds]
        )
    }

    private func removeTimeObserver() {
        if let timeObserver, let player {
            player.removeTimeObserver(timeObserver)
        }
        timeObserver = nil
    }

    private func observeAudioSession() {
        #if os(iOS)
        NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] note in self?.handleInterruption(note) }
            .store(in: &sessionObservers)
        NotificationCenter.default.publisher(for: AVAudioSession.routeChangeNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] note in self?.handleRouteChange(note) }
            .store(in: &sessionObservers)
        #endif
    }

    #if os(iOS)
    private func handleInterruption(_ note: Notification) {
        guard player != nil,
              let info = note.userInfo,
              let typeValue = info[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: typeValue) else { return }
        switch type {
        case .began:
            wasPlayingBeforeInterruption = (isPlaying || wasJustPausedBySystem) && !playbackIsHeld
            pause()
        case .ended:
            if let optionsValue = info[AVAudioSessionInterruptionOptionKey] as? UInt {
                let options = AVAudioSession.InterruptionOptions(rawValue: optionsValue)
                if options.contains(.shouldResume), wasPlayingBeforeInterruption, !playbackIsHeld {
                    play()
                }
            }
            wasPlayingBeforeInterruption = false
        @unknown default:
            break
        }
    }

    private func handleRouteChange(_ note: Notification) {
        guard let value = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
              AVAudioSession.RouteChangeReason(rawValue: value) == .oldDeviceUnavailable else { return }
        // Headphones or the car disconnected: stay paused, and never resume later
        // (for example after a phone call) out of the iPhone speaker.
        wasPlayingBeforeInterruption = false
        if isPlaying || systemPausedAt != nil {
            pause()
        }
    }
    #endif

    /// The system's own pause counts as "was playing" only for a moment, so an old
    /// stall or headphone removal can't make a later interruption resume playback.
    private var wasJustPausedBySystem: Bool {
        guard let systemPausedAt else { return false }
        return Date().timeIntervalSince(systemPausedAt) < 1.5
    }

    private func configureAudioSession() {
        #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        do {
            // Spoken-audio mode lets navigation prompts pause the podcast instead of
            // talking over it, and matches the mode used for read-aloud check-ins.
            if session.category != .playback || session.mode != .spokenAudio {
                try session.setCategory(.playback, mode: .spokenAudio, options: [])
            }
            try session.setActive(true, options: [])
        } catch {
            // Playback still starts; the silent switch may mute it.
        }
        #endif
    }

    private static func listenerMessage(for error: Error?) -> String {
        let nsError = error as NSError?
        let underlying = nsError?.userInfo[NSUnderlyingErrorKey] as? NSError
        if nsError?.domain == NSURLErrorDomain || underlying?.domain == NSURLErrorDomain {
            return "The audio connection was lost. Check your internet connection, then tap Retry."
        }
        return "This episode's audio couldn't be played. Tap Retry to try again."
    }
}
