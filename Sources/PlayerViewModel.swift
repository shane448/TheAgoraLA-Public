import Foundation
import Combine
import AVFoundation
#if canImport(UIKit)
import UIKit
#endif

struct NarrationVoiceOption: Identifiable, Hashable {
    static let automaticID = "automatic"

    let id: String
    let name: String
    let detail: String
}

enum FeedbackDetailLevel: Int, CaseIterable {
    case quick = 0
    case balanced = 1
    case full = 2
}

/// The microphone meter changes many times a second, so it lives in its own small
/// object. Only the meter view observes it; the rest of the player doesn't redraw.
@MainActor
final class MicrophoneLevelMonitor: ObservableObject {
    @Published private(set) var level: Double = 0
    @Published private(set) var hasDetectedVoice = false

    func update(level newLevel: Double, hasDetectedVoice detected: Bool) {
        if abs(newLevel - level) >= 0.03 || (newLevel == 0 && level != 0) {
            level = newLevel
        }
        if detected != hasDetectedVoice {
            hasDetectedVoice = detected
        }
    }
}

@MainActor
final class PlayerViewModel: NSObject, ObservableObject {
    enum DrivingPromptState: Equatable {
        case idle
        case announcingPrompt
        case listening
        case submitting
        case speakingFeedback
        case retryingListening
    }

    @Published var episode: Episode = MockEpisodeProvider.sample
    @Published var activePrompt: Prompt?
    @Published var showPrompt = false
    @Published var answerText = ""
    @Published var feedbackText = ""
    @Published var lastScore: Int = 0
    @Published var lastGrade: PromptGrade = .f
    @Published var lastAwardedPoints: Int = 0
    @Published var isEvaluating = false
    @Published private(set) var hasScoredActivePrompt = false
    @Published var interactiveModeEnabled = true
    @Published var promptResults: [PromptResult] = []
    @Published var isPlaying: Bool = false
    /// Read-only views of the player's clock. They are deliberately not published here:
    /// views that need to follow the position observe `audioManager` directly.
    var currentTime: Double { audioManager.currentTime }
    var duration: Double { audioManager.duration }
    /// A problem starting voice input in typing mode, shown under the Speak button.
    @Published private(set) var voiceInputMessage = ""
    @Published private(set) var voiceInputNeedsSettings = false
    @Published var drivingModeEnabled = HandsFreePreference.isEnabled()
    @Published private(set) var drivingPromptState: DrivingPromptState = .idle
    @Published private(set) var drivingStatusText: String = ""
    @Published private(set) var handsFreeNeedsSettings = false
    @Published private(set) var narrationVoiceOptions: [NarrationVoiceOption]
    @Published var selectedNarrationVoiceID: String {
        didSet {
            restoredNarrationVoiceID = nil
            UserDefaults.standard.set(selectedNarrationVoiceID, forKey: Self.narrationVoiceKey)
            prefetchUpcomingPromptNarration()
        }
    }
    @Published var feedbackDetailLevel: FeedbackDetailLevel {
        didSet {
            UserDefaults.standard.set(feedbackDetailLevel.rawValue, forKey: Self.feedbackDetailLevelKey)
        }
    }
    @Published var answerAnalysisDepth: AnswerAnalysisDepth {
        didSet {
            UserDefaults.standard.set(answerAnalysisDepth.rawValue, forKey: Self.answerAnalysisDepthKey)
        }
    }
    @Published private(set) var promptResponses: [UUID: PromptResponse] = [:]
    @Published private(set) var encounteredPromptIDs: [UUID] = []

    let audioManager = AudioPlayerManager()
    let speechManager: any SpeechRecognizing
    let microphoneLevel = MicrophoneLevelMonitor()
    private let aiService: any AnswerEvaluating
    private let narrator: any PromptNarrating
    private let downloads: EpisodeDownloads
    private let now: () -> Date
    private var narrationID: UUID?
    private var narrationTask: Task<Void, Never>?
    private var narrationPrefetchTask: Task<Void, Never>?
    private var narrationPrefetchSignature: String?
    private var cancellables = Set<AnyCancellable>()

    private var promptedIDs = Set<UUID>()
    private var earnedPointsByPrompt: [UUID: Int] = [:]
    private var promptSessionGeneration = UUID()
    private var promptTriggerTimes: [UUID: Double] = [:]
    private var promptTriggerDuration = 0.0
    private var promptTimingSignature: Int?
    private var cachedTimingWords: (signature: Int, words: [String])?
    /// The position the last check-in scan saw. Check-ins fire only when playback
    /// crosses their time continuously from here, so a listener is only asked about a
    /// passage they actually heard (the CLAUDE.md timing guardrail).
    private var lastPromptScanTime = 0.0
    private var dictationPrefix: String?
    private var lastSpeechSnapshot = SpeechSnapshot()
    private var isShowingCheckInOnLockScreen = false
    private var bestSystemVoiceID: String?
    /// The saved narrator choice, until the installed voices confirm it still exists.
    private var restoredNarrationVoiceID: String?
    private let nowPlaying = NowPlayingManager.shared
    private weak var pointsStore: PointsStore?
    private var silenceWatchTask: Task<Void, Never>?
    private var transcriptUpdateDate = Date()
    private var listeningStartDate = Date()
    private var emptyListeningRetryCount = 0
    private var microphoneStartRetryCount = 0
    private var handsFreePausedForInterruption = false
    private var shouldResumeFeedbackAfterInterruption = false
    private var audioInterruptionActive = false
    private var pendingPlaybackRestore: (episodeID: UUID, position: Double)?
    private var lastPersistedEpisodeID: UUID?
    private var lastPersistedPosition = 0.0
    private var lastPlaybackPositionWrite = Date.distantPast
    private var isChangingEpisode = false
    private var isApplyingPlaybackRestore = false
    private var evaluationID: UUID?
    private static let narrationVoiceKey = "TheAgoraLA.NarrationVoice"
    // ".v2" avoids reinterpreting an old saved rawValue under the 3-case scheme (old 1 meant full, new 1 means balanced).
    private static let feedbackDetailLevelKey = "TheAgoraLA.FeedbackDetailLevel.v2"
    private static let answerAnalysisDepthKey = "TheAgoraLA.AnswerAnalysisDepth"
    private static let playbackPositionKeyPrefix = "TheAgoraLA.PlaybackPosition."
    /// Periodic ticks arrive every quarter second. A larger jump that didn't come
    /// through `seek(to:)` (a stalled clock, a restored position) is treated as a skip.
    private static let maximumContinuousPromptGap = 4.0

    private struct SpeechSnapshot: Equatable {
        var isRecording = false
        var hasDetectedVoice = false
        var inputName = ""
    }

    init(
        speechManager: (any SpeechRecognizing)? = nil,
        aiService: any AnswerEvaluating = AIService(),
        narrator: (any PromptNarrating)? = nil,
        downloads: EpisodeDownloads? = nil,
        now: @escaping () -> Date = Date.init
    ) {
        let speechManager = speechManager ?? SpeechRecognitionManager()
        self.speechManager = speechManager
        self.aiService = aiService
        self.narrator = narrator ?? PromptNarrator()
        self.downloads = downloads ?? .shared
        self.now = now
        // Listing installed voices can take a moment, so it happens off the launch path.
        narrationVoiceOptions = [Self.automaticVoiceOption]
        let savedVoiceID = UserDefaults.standard.string(forKey: Self.narrationVoiceKey) ?? NarrationVoiceOption.automaticID
        selectedNarrationVoiceID = savedVoiceID
        restoredNarrationVoiceID = savedVoiceID
        if let savedLevel = UserDefaults.standard.object(forKey: Self.feedbackDetailLevelKey) as? Int,
           let level = FeedbackDetailLevel(rawValue: savedLevel) {
            feedbackDetailLevel = level
        } else {
            feedbackDetailLevel = .full
        }
        if let savedDepth = UserDefaults.standard.object(forKey: Self.answerAnalysisDepthKey) as? Int,
           let depth = AnswerAnalysisDepth(rawValue: savedDepth) {
            answerAnalysisDepth = depth
        } else {
            answerAnalysisDepth = .deepest
        }
        super.init()
        loadPromptHistory(for: episode)
        if !episode.audioURL.isFileURL {
            audioManager.load(url: self.downloads.playbackURL(for: episode))
        }
        loadNarrationVoiceOptions()

        self.downloads.$revision.dropFirst()
            .sink { [weak self] _ in self?.refreshDownloadedAudio() }
            .store(in: &cancellables)

        // Only coarse changes are republished by this view model. The position ticks
        // several times a second, so the slider and clock observe audioManager directly
        // instead of redrawing every screen that watches the player.
        audioManager.$isPlaying
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] value in
                guard let self else { return }
                if self.isPlaying != value { self.isPlaying = value }
                if !value {
                    self.persistPlaybackPosition(force: true)
                }
                self.updateNowPlayingPosition()
            }
            .store(in: &cancellables)

        audioManager.$currentTime
            .receive(on: DispatchQueue.main)
            .sink { [weak self] time in
                guard let self else { return }
                self.persistPlaybackPosition()
                self.checkForPrompt(at: time)
            }
            .store(in: &cancellables)

        audioManager.$duration
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] d in
                guard let self else { return }
                self.restorePlaybackPositionIfReady(duration: d)
                self.updateNowPlayingPosition()
            }
            .store(in: &cancellables)

        audioManager.seekCompleted
            .sink { [weak self] _ in self?.updateNowPlayingPosition() }
            .store(in: &cancellables)

        // Lock screen, AirPods, CarPlay and steering-wheel buttons.
        nowPlaying.playHandler = { [weak self] in self?.handleRemotePlay() }
        nowPlaying.pauseHandler = { [weak self] in self?.handleRemotePause() }
        nowPlaying.toggleHandler = { [weak self] in self?.handleRemoteToggle() }
        nowPlaying.skipForwardHandler = { [weak self] in self?.skip(by: 15) }
        nowPlaying.skipBackwardHandler = { [weak self] in self?.skip(by: -15) }
        nowPlaying.seekHandler = { [weak self] position in self?.seek(to: position) }

        speechManager.transcriptPublisher
            .receive(on: DispatchQueue.main)
            .sink { [weak self] text in
                guard let self else { return }
                guard self.showPrompt, text == self.speechManager.transcript else { return }
                if self.drivingModeEnabled {
                    guard self.drivingPromptState == .listening else { return }
                    self.answerText = text
                } else {
                    // Dictation adds to what the listener already typed instead of replacing it.
                    guard let prefix = self.dictationPrefix else { return }
                    self.answerText = Self.joinDictation(prefix: prefix, spoken: text)
                }
                self.transcriptUpdateDate = self.now()
            }
            .store(in: &cancellables)

        speechManager.updates
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.speechStateDidChange() }
            .store(in: &cancellables)

        NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] notification in
                self?.handleAudioSessionInterruption(notification)
            }
            .store(in: &cancellables)

        #if canImport(UIKit)
        NotificationCenter.default.publisher(for: UIApplication.willTerminateNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.persistPlaybackPosition(force: true)
            }
            .store(in: &cancellables)
        #endif
    }

    /// Republishes only the speech changes the check-in card shows as text; the level
    /// meter gets its own object so it can move without redrawing the whole player.
    private func speechStateDidChange() {
        microphoneLevel.update(level: speechManager.inputLevel, hasDetectedVoice: speechManager.hasDetectedVoice)
        let snapshot = SpeechSnapshot(
            isRecording: speechManager.isRecording,
            hasDetectedVoice: speechManager.hasDetectedVoice,
            inputName: speechManager.inputName
        )
        guard snapshot != lastSpeechSnapshot else { return }
        lastSpeechSnapshot = snapshot
        objectWillChange.send()
    }

    /// True while the listener is dictating into the answer box (not hands-free).
    var isDictating: Bool {
        !drivingModeEnabled && speechManager.isRecording
    }

    private static func joinDictation(prefix: String, spoken: String) -> String {
        let spoken = spoken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prefix.isEmpty else { return spoken }
        guard !spoken.isEmpty else { return prefix }
        return prefix + " " + spoken
    }

    func bind(pointsStore: PointsStore) {
        self.pointsStore = pointsStore
    }

    func setInteractiveMode(_ enabled: Bool) {
        interactiveModeEnabled = enabled
        if !enabled, drivingModeEnabled {
            setHandsFreeMode(false)
        }
    }

    func setHandsFreeMode(_ enabled: Bool) {
        HandsFreePreference.setEnabled(enabled)
        guard enabled != drivingModeEnabled else { return }
        drivingModeEnabled = enabled
        prefetchUpcomingPromptNarration()

        guard enabled else {
            handsFreeNeedsSettings = false
            cancelDrivingFlow()
            return
        }

        interactiveModeEnabled = true
        handsFreeNeedsSettings = false
        drivingStatusText = "Preparing microphone access..."
        let authorizationSession = promptSessionGeneration
        Task {
            let authorized = await speechManager.requestAuthorization()
            guard drivingModeEnabled, promptSessionGeneration == authorizationSession else { return }
            guard authorized else {
                drivingModeEnabled = false
                handsFreeNeedsSettings = speechManager.authorizationNeedsSettings
                drivingStatusText = "Allow Microphone and Speech Recognition in Settings to use hands-free mode."
                return
            }

            drivingStatusText = showPrompt ? "Starting hands-free prompt..." : "Ready for the next prompt."
            if let activePrompt, showPrompt {
                beginDrivingFlow(for: activePrompt)
            }
        }
    }

    func updateEpisode(_ updated: Episode) {
        let sourceChanged = episode.id != updated.id || episode.audioURL != updated.audioURL
        if sourceChanged {
            evaluationID = nil
            isEvaluating = false
        }
        let playbackURL = downloads.playbackURL(for: updated)
        let playerNeedsReload = !updated.audioURL.isFileURL && audioManager.loadedURL != playbackURL
        let timingSignature = Self.timingSignature(for: updated)
        let timingChanged = timingSignature != promptTimingSignature
        let metadataChanged = episode.title != updated.title || episode.artworkURL != updated.artworkURL
        if sourceChanged {
            persistPlaybackPosition(force: true)
            saveActiveDraft()
        }
        episode = updated
        if timingChanged {
            // Duration-only library updates keep the cached check-in times.
            promptTimingSignature = timingSignature
            promptTriggerTimes.removeAll()
        }
        if sourceChanged {
            isChangingEpisode = true
            lastPromptScanTime = 0
            preparePlaybackRestore(for: updated)
            cancelDrivingFlow()
            audioManager.setPlaybackHeld(false)
            if updated.audioURL.isFileURL {
                audioManager.pause()
            } else {
                audioManager.load(url: playbackURL)
            }
            isChangingEpisode = false
            isShowingCheckInOnLockScreen = false
            nowPlaying.setMetadata(title: updated.title, artworkURL: updated.artworkURL)
            updateNowPlayingPosition()
            PlayerDurationCache.shared.duration = 0
            loadPromptHistory(for: updated)
            showPrompt = false
            activePrompt = nil
            hasScoredActivePrompt = false
        } else {
            if playerNeedsReload {
                persistPlaybackPosition(force: true)
                isChangingEpisode = true
                preparePlaybackRestore(for: updated)
                audioManager.load(url: playbackURL)
                audioManager.setPlaybackHeld(showPrompt)
                isChangingEpisode = false
                PlayerDurationCache.shared.duration = 0
            }
            if timingChanged {
                let validPromptIDs = Set(updated.prompts.map(\.id))
                encounteredPromptIDs.removeAll { !validPromptIDs.contains($0) }
                promptedIDs.formIntersection(validPromptIDs)
                promptResponses = promptResponses.filter { validPromptIDs.contains($0.key) }
                persistPromptHistory()
            }
            if metadataChanged {
                nowPlaying.setMetadata(title: updated.title, artworkURL: updated.artworkURL)
            }
            if let activePrompt, !updated.prompts.contains(where: { $0.id == activePrompt.id }) {
                cancelDrivingFlow()
                showPrompt = false
                self.activePrompt = nil
                hasScoredActivePrompt = false
                audioManager.setPlaybackHeld(false)
            }
        }
        prefetchUpcomingPromptNarration()
    }

    /// Changes whenever anything that decides check-in timing changes; the duration
    /// the library learns from the player is deliberately left out.
    private static func timingSignature(for episode: Episode) -> Int {
        var hasher = Hasher()
        hasher.combine(episode.id)
        hasher.combine(episode.transcript)
        for prompt in episode.prompts {
            hasher.combine(prompt.id)
            hasher.combine(prompt.timestampSeconds)
            hasher.combine(prompt.leadTimeSeconds)
            hasher.combine(prompt.timingVerified)
            hasher.combine(prompt.question)
            hasher.combine(prompt.expectedAnswer)
        }
        return hasher.finalize()
    }

    @discardableResult
    func resetPromptProgress(for episodeID: UUID) -> Bool {
        guard episode.id == episodeID, !episode.prompts.isEmpty else { return false }

        promptSessionGeneration = UUID()
        isEvaluating = false
        audioManager.setPlaybackHeld(true)
        cancelDrivingFlow()
        // Also invalidate a microphone start that is still awaiting permission.
        speechManager.stopRecording()

        let resetHistory = PromptHistorySnapshot(
            responses: Array(promptResponses.values),
            encounteredPromptIDs: encounteredPromptIDs,
            earnedPointsByPrompt: earnedPointsByPrompt
        ).resettingProgress()
        earnedPointsByPrompt = resetHistory.pointAwardHistory
        promptResponses = [:]
        encounteredPromptIDs = []
        promptedIDs = []
        promptTriggerTimes = [:]
        promptResults = []
        activePrompt = nil
        showPrompt = false
        answerText = ""
        feedbackText = ""
        lastScore = 0
        lastGrade = .f
        lastAwardedPoints = 0
        hasScoredActivePrompt = false
        persistPromptHistory()

        pendingPlaybackRestore = nil
        isApplyingPlaybackRestore = true
        audioManager.seek(to: 0)
        lastPromptScanTime = 0
        isPlaying = false
        isApplyingPlaybackRestore = false
        UserDefaults.standard.set(0, forKey: Self.playbackPositionKey(for: episodeID))
        lastPersistedEpisodeID = episodeID
        lastPersistedPosition = 0
        lastPlaybackPositionWrite = Date()
        nowPlaying.update(elapsed: 0, isPlaying: false, duration: audioManager.duration)
        audioManager.setPlaybackHeld(false)
        if drivingModeEnabled { drivingStatusText = "Ready to replay. Press Play to begin." }
        prefetchUpcomingPromptNarration()
        return true
    }

    func togglePlay() {
        if audioManager.isPlaying {
            audioManager.pause()
        } else {
            play()
        }
    }

    /// A media Play command must not implicitly skip a question or cut off feedback.
    /// Continue remains the explicit way to leave an active check-in.
    func play() {
        if showPrompt, activePrompt != nil { return }
        refreshDownloadedAudio()
        audioManager.setPlaybackHeld(false)
        prefetchUpcomingPromptNarration()
        audioManager.play()
    }

    /// Reloads a stream that failed at the listener's place, then resumes it unless a
    /// check-in is holding playback.
    func retryPlayback() {
        refreshDownloadedAudio()
        audioManager.reloadAfterError()
        if !(showPrompt && activePrompt != nil) {
            play()
        }
    }

    private func refreshDownloadedAudio() {
        guard !episode.audioURL.isFileURL else { return }
        let url = downloads.playbackURL(for: episode)
        guard audioManager.loadedURL != url else { return }
        persistPlaybackPosition(force: true)
        audioManager.replaceSource(url: url)
    }

    // MARK: Remote controls (lock screen, AirPods, CarPlay, steering wheel)

    /// During a hands-free check-in, Play means "go on": ask the question again after a
    /// dead end, or resume once the answer has been graded. Typing check-ins wait for
    /// the screen, as before.
    func handleRemotePlay() {
        guard showPrompt, let activePrompt else {
            play()
            return
        }
        guard drivingModeEnabled, drivingPromptState == .idle else { return }
        if hasScoredActivePrompt {
            continuePlayback()
        } else {
            beginDrivingFlow(for: activePrompt)
        }
    }

    /// Pause stops listening and submits, or stops feedback, during a hands-free check-in.
    func handleRemotePause() {
        guard showPrompt, activePrompt != nil, drivingModeEnabled else {
            audioManager.pause()
            return
        }
        switch drivingPromptState {
        case .listening:
            drivingMicTapped()
        case .speakingFeedback:
            stopFeedbackNarration()
        default:
            break
        }
    }

    func handleRemoteToggle() {
        guard showPrompt, activePrompt != nil else {
            togglePlay()
            return
        }
        guard drivingModeEnabled else { return }
        switch drivingPromptState {
        case .idle:
            handleRemotePlay()
        case .listening, .speakingFeedback:
            handleRemotePause()
        default:
            break
        }
    }

    func skip(by seconds: Double) {
        let duration = max(audioManager.duration, 0)
        let current = max(audioManager.currentTime, 0)
        let target = min(max(current + seconds, 0), duration)
        seek(to: target)
    }

    /// Check-ins that a seek jumps over are saved to "Your Check-Ins" by the next scan
    /// rather than asked immediately: the listener didn't hear those passages.
    func seek(to seconds: Double) {
        guard seconds.isFinite else { return }
        let playableDuration = max(audioManager.duration, 0)
        let target = playableDuration > 0
            ? min(max(seconds, 0), playableDuration)
            : max(seconds, 0)

        lastPromptScanTime = target
        audioManager.seek(to: target)
        persistPlaybackPosition(force: true)
    }

    func checkForPrompt(at time: Double) {
        guard time.isFinite else { return }
        let previous = lastPromptScanTime
        lastPromptScanTime = time
        guard interactiveModeEnabled, !showPrompt else { return }
        let duration = audioManager.duration
        guard time > 0.5, duration.isFinite, duration > 1 else { return }

        let reached = episode.prompts
            .filter { !promptedIDs.contains($0.id) }
            .map { prompt in (prompt: prompt, trigger: triggerTime(for: prompt, duration: duration)) }
            .filter { $0.trigger <= time }
            .sorted { $0.trigger < $1.trigger }
        guard !reached.isEmpty else { return }

        let jumped = time - previous > Self.maximumContinuousPromptGap || time < previous - 0.5
        let heardJustNow = jumped ? [] : reached.filter { $0.trigger > previous }
        // Anything reached without being heard continuously (skipped, restored, or passed
        // while check-ins were off) is queued for later instead of interrupting.
        for passed in reached where !heardJustNow.contains(where: { $0.prompt.id == passed.prompt.id }) {
            markPromptEncountered(passed.prompt)
        }
        guard audioManager.isPlaying, let next = heardJustNow.first else { return }
        activatePrompt(next.prompt, beginDriving: drivingModeEnabled)
    }

    /// When a check-in actually pauses playback: after the supporting passage plus any
    /// safety delay. The player's timeline chips show this time.
    func checkInTime(for prompt: Prompt) -> Double {
        let duration = audioManager.duration
        guard duration.isFinite, duration > 1 else { return max(prompt.timestampSeconds, 0) }
        return triggerTime(for: prompt, duration: duration)
    }

    private func triggerTime(for prompt: Prompt, duration: Double) -> Double {
        if duration != promptTriggerDuration {
            promptTriggerDuration = duration
            promptTriggerTimes.removeAll()
        }
        if let cached = promptTriggerTimes[prompt.id] { return cached }

        let alignedEnd = prompt.timingVerified ? nil : alignedAnswerEnd(for: prompt, duration: duration)
        let answerEnd: Double
        if prompt.timestampSeconds.isFinite, prompt.timestampSeconds > 1 {
            answerEnd = max(min(prompt.timestampSeconds, duration), alignedEnd ?? 0)
        } else {
            answerEnd = alignedEnd ?? duration
        }

        // leadTimeSeconds is retained for saved-data compatibility but now acts as a safe delay.
        let delay = prompt.leadTimeSeconds.isFinite ? max(prompt.leadTimeSeconds, 0) : 0
        let trigger = min(max(answerEnd + delay, 1), duration)
        promptTriggerTimes[prompt.id] = trigger
        return trigger
    }

    /// The transcript's timing words, normalized once per transcript rather than once
    /// per check-in.
    private func transcriptTimingWords() -> [String] {
        guard let transcript = episode.transcript, !transcript.isEmpty else { return [] }
        let signature = transcript.hashValue
        if let cachedTimingWords, cachedTimingWords.signature == signature {
            return cachedTimingWords.words
        }
        let words = normalizedTimingWords(transcript)
        cachedTimingWords = (signature, words)
        return words
    }

    private func alignedAnswerEnd(for prompt: Prompt, duration: Double) -> Double? {
        let transcriptWords = transcriptTimingWords()
        let targetTokens = Set(normalizedTimingWords(prompt.question + " " + prompt.expectedAnswer))
        guard transcriptWords.count >= 20, targetTokens.count >= 3 else { return nil }

        let windowSize = min(110, max(50, transcriptWords.count / 80))
        let step = max(8, windowSize / 5)
        var bestStart = 0
        var bestHits = 0
        var start = 0

        while start < transcriptWords.count {
            let end = min(start + windowSize, transcriptWords.count)
            let hits = Set(transcriptWords[start..<end]).intersection(targetTokens).count
            // On ties, prefer the later passage so a repeated idea is never asked too early.
            if hits > 0, hits >= bestHits {
                bestHits = hits
                bestStart = start
            }
            if end == transcriptWords.count { break }
            start += step
        }

        let minimumHits = min(4, max(2, targetTokens.count / 8))
        guard bestHits >= minimumHits else { return nil }
        let answerWindowEnd = min(bestStart + windowSize, transcriptWords.count)
        let progress = Double(answerWindowEnd) / Double(transcriptWords.count)
        let listeningBuffer = min(12, max(6, duration * 0.0025))
        return min(duration, (progress * duration) + listeningBuffer)
    }

    private func normalizedTimingWords(_ text: String) -> [String] {
        let stopWords: Set<String> = [
            "the", "a", "an", "and", "or", "but", "to", "of", "in", "on", "for", "with", "is", "are",
            "was", "were", "it", "this", "that", "as", "by", "at", "from", "be", "has", "have", "had",
            "do", "does", "did", "not", "we", "you", "they", "he", "she", "what", "why", "how", "when",
            "where", "which", "who", "episode", "podcast", "speaker", "said", "says"
        ]
        return text
            .lowercased()
            .replacingOccurrences(of: "[^a-z0-9 ]", with: " ", options: .regularExpression)
            .split(whereSeparator: { $0.isWhitespace })
            .map(String.init)
            .filter { $0.count >= 3 && !stopWords.contains($0) }
    }

    func presentPrompt(_ prompt: Prompt) {
        saveActiveDraft()
        activatePrompt(prompt, beginDriving: false)
        if drivingModeEnabled {
            drivingStatusText = promptResponses[prompt.id]?.score == nil
                ? "Tap the microphone when you're ready to hear and answer this question."
                : "Your answer is saved. Tap the microphone only if you want to answer again."
        }
    }

    var queuedPrompts: [Prompt] {
        let promptsByID = Dictionary(uniqueKeysWithValues: episode.prompts.map { ($0.id, $0) })
        return encounteredPromptIDs.reversed().compactMap { id in
            guard activePrompt?.id != id || !showPrompt else { return nil }
            return promptsByID[id]
        }
    }

    func response(for prompt: Prompt) -> PromptResponse? {
        promptResponses[prompt.id]
    }

    var activePromptPosition: (number: Int, total: Int)? {
        guard let activePrompt else { return nil }
        let ordered = episode.prompts.sorted { $0.timestampSeconds < $1.timestampSeconds }
        guard let index = ordered.firstIndex(where: { $0.id == activePrompt.id }) else { return nil }
        return (index + 1, ordered.count)
    }

    var canSubmitActiveAnswer: Bool {
        guard let prompt = activePrompt else { return false }
        let answer = answerText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !answer.isEmpty, !isEvaluating else { return false }
        guard let saved = promptResponses[prompt.id], saved.score != nil else { return true }
        return saved.usedOfflineEstimate == true || saved.answer.trimmingCharacters(in: .whitespacesAndNewlines) != answer
    }

    func activeAnswerDidChange() {
        guard let prompt = activePrompt, let saved = promptResponses[prompt.id] else { return }
        guard saved.answer.trimmingCharacters(in: .whitespacesAndNewlines)
            != answerText.trimmingCharacters(in: .whitespacesAndNewlines) else { return }
        if drivingPromptState == .speakingFeedback {
            cancelActiveNarration()
            drivingPromptState = .idle
            drivingStatusText = "Your answer changed. Submit it again when you're ready."
        }
        feedbackText = ""
        hasScoredActivePrompt = false
    }

    func submitAnswer(pointsStore: PointsStore) async {
        guard let prompt = activePrompt else { return }
        guard !answerText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        guard !isEvaluating else { return }
        guard canSubmitActiveAnswer else { return }

        let evaluatedSession = promptSessionGeneration
        isEvaluating = true
        let requestID = UUID()
        evaluationID = requestID
        let evaluatedEpisodeID = episode.id
        let evaluatedAnswer = answerText
        let backgroundTask = BackgroundActivityLease(name: "Finish answer grading")
        if drivingModeEnabled {
            drivingPromptState = .submitting
            drivingStatusText = "Grading your answer..."
        }
        defer {
            backgroundTask.end()
            if evaluationID == requestID, promptSessionGeneration == evaluatedSession {
                isEvaluating = false
                evaluationID = nil
            }
        }

        let result = await aiService.evaluateAnswer(
            question: prompt.question,
            expectedAnswer: prompt.expectedAnswer,
            userAnswer: evaluatedAnswer,
            transcript: episode.transcript,
            progressSeconds: audioManager.currentTime,
            analysisDepth: answerAnalysisDepth
        )
        guard promptSessionGeneration == evaluatedSession else { return }
        guard evaluationID == requestID, episode.id == evaluatedEpisodeID,
              activePrompt?.id == prompt.id, showPrompt else { return }
        guard answerText == evaluatedAnswer else {
            if drivingModeEnabled {
                drivingPromptState = .idle
                drivingStatusText = "Your answer changed. Submit it again when you're ready."
            }
            return
        }

        let previousAward = earnedPointsByPrompt[prompt.id] ?? promptResponses[prompt.id]?.awardedPoints ?? 0
        let totalAward = max(previousAward, result.awardedPoints)
        let newlyEarnedPoints = max(totalAward - previousAward, 0)
        earnedPointsByPrompt[prompt.id] = totalAward
        let sessionAward = (promptResponses[prompt.id]?.awardedPoints ?? 0) + newlyEarnedPoints

        lastScore = result.score
        lastGrade = result.grade
        lastAwardedPoints = sessionAward
        feedbackText = result.feedback
        hasScoredActivePrompt = true
        AgoraHaptics.success()
        if !drivingModeEnabled {
            announceForVoiceOver("Score \(result.score) out of 100. \(result.feedback)")
        }
        promptResponses[prompt.id] = PromptResponse(
            promptID: prompt.id,
            answer: evaluatedAnswer,
            score: result.score,
            grade: result.grade,
            awardedPoints: sessionAward,
            feedback: result.feedback,
            lastUpdated: Date(),
            usedOfflineEstimate: result.usedOfflineEstimate
        )
        let promptResult = PromptResult(
            prompt: prompt,
            answer: evaluatedAnswer,
            score: result.score,
            grade: result.grade,
            awardedPoints: sessionAward,
            feedback: result.feedback
        )
        if let index = promptResults.firstIndex(where: { $0.prompt.id == prompt.id }) {
            promptResults[index] = promptResult
        } else {
            promptResults.append(promptResult)
        }
        persistPromptHistory()

        if newlyEarnedPoints > 0 {
            pointsStore.add(points: newlyEarnedPoints)
        }
        if drivingModeEnabled {
            if audioInterruptionActive {
                shouldResumeFeedbackAfterInterruption = true
                drivingPromptState = .idle
                drivingStatusText = "Feedback is ready. Audio is paused for another audio session."
            } else {
                replayFeedbackNarration()
            }
        }
    }

    func continuePlayback() {
        evaluationID = nil
        isEvaluating = false
        saveActiveDraft()
        cancelDrivingFlow()
        showPrompt = false
        activePrompt = nil
        voiceInputMessage = ""
        voiceInputNeedsSettings = false
        if isShowingCheckInOnLockScreen {
            isShowingCheckInOnLockScreen = false
            nowPlaying.restoreEpisodeMetadata()
        }
        audioManager.setPlaybackHeld(false)
        prefetchUpcomingPromptNarration()
        audioManager.play()
    }

    func toggleRecording() {
        let recordingSession = promptSessionGeneration
        if speechManager.isRecording {
            Task {
                let transcript = await speechManager.finishRecording()
                guard promptSessionGeneration == recordingSession, showPrompt else { return }
                answerText = Self.joinDictation(prefix: dictationPrefix ?? "", spoken: transcript)
                dictationPrefix = nil
            }
        } else {
            voiceInputMessage = ""
            voiceInputNeedsSettings = false
            dictationPrefix = answerText.trimmingCharacters(in: .whitespacesAndNewlines)
            speechManager.setContextualHints(contextualHints(for: activePrompt))
            Task {
                let started = await speechManager.startRecording()
                guard promptSessionGeneration == recordingSession, showPrompt else { return }
                guard !started else { return }
                dictationPrefix = nil
                if speechManager.authorizationNeedsSettings {
                    voiceInputNeedsSettings = true
                    voiceInputMessage = "Allow Microphone and Speech Recognition for Agora in Settings to answer by voice."
                } else {
                    voiceInputMessage = speechManager.lastErrorMessage
                        ?? "The microphone isn't available right now. Type your answer, or try Speak again."
                }
                AgoraHaptics.warning()
            }
        }
    }

    /// Names and distinctive words from the question and its supported answer, so
    /// speech recognition spells them the way the podcast does.
    private func contextualHints(for prompt: Prompt?) -> [String] {
        guard let prompt else { return [] }
        let words = (prompt.question + " " + prompt.expectedAnswer)
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { $0.count >= 4 }
        var seen = Set<String>()
        let distinctive = words.filter { word in
            let isName = word.first?.isUppercase == true
            return (isName || word.count >= 8) && seen.insert(word.lowercased()).inserted
        }
        return Array(distinctive.prefix(100))
    }

    func drivingMicTapped() {
        if drivingPromptState == .listening || speechManager.isRecording {
            Task { await stopListeningAndSubmitIfPossible() }
        } else if drivingPromptState == .idle,
                  showPrompt,
                  let activePrompt {
            beginDrivingFlow(for: activePrompt)
        }
    }

    var canUseDrivingMicrophone: Bool {
        drivingPromptState == .idle || drivingPromptState == .listening
    }

    func stopFeedbackNarration() {
        guard drivingPromptState == .speakingFeedback else { return }
        cancelActiveNarration()
        shouldResumeFeedbackAfterInterruption = false
        drivingPromptState = .idle
        drivingStatusText = "Feedback stopped. Review it below or continue the podcast."
    }

    func replayFeedbackNarration() {
        guard drivingModeEnabled, showPrompt, hasScoredActivePrompt, !feedbackText.isEmpty,
              !audioInterruptionActive else { return }
        shouldResumeFeedbackAfterInterruption = false
        drivingPromptState = .speakingFeedback
        drivingStatusText = "Reading feedback..."
        speak(text: spokenFeedback(for: AIResult(
            score: lastScore, grade: lastGrade, feedback: feedbackText, awardedPoints: lastAwardedPoints
        )))
    }

    func previewNarrationVoice() {
        guard drivingPromptState == .idle else { return }
        speak(text: "Welcome to The Agora. I’ll pause at important moments, listen to your answer, and help you reflect on what you heard.")
    }

    private func beginDrivingFlow(for prompt: Prompt) {
        cancelDrivingFlow()
        emptyListeningRetryCount = 0
        microphoneStartRetryCount = 0
        drivingPromptState = .announcingPrompt
        drivingStatusText = "Reading prompt..."
        speak(text: NaturalNarrationService.promptText(question: prompt.question), persist: true)
    }

    private func startListening() async {
        guard drivingModeEnabled else { return }
        guard showPrompt else { return }
        guard activePrompt != nil else { return }

        drivingPromptState = .listening
        drivingStatusText = "Connecting to microphone..."
        answerText = ""
        speechManager.setContextualHints(contextualHints(for: activePrompt))
        transcriptUpdateDate = now()
        listeningStartDate = now()

        let listeningSession = promptSessionGeneration
        // Give the audio route a moment to move from text-to-speech to microphone input.
        try? await Task.sleep(nanoseconds: 400_000_000)
        guard !Task.isCancelled, promptSessionGeneration == listeningSession, drivingModeEnabled, showPrompt, drivingPromptState == .listening else { return }
        var started = await speechManager.startRecording()
        guard promptSessionGeneration == listeningSession else { return }
        guard !Task.isCancelled, drivingModeEnabled, showPrompt, drivingPromptState == .listening else {
            speechManager.stopRecording()
            return
        }
        if !started, !speechManager.authorizationNeedsSettings, microphoneStartRetryCount == 0 {
            microphoneStartRetryCount += 1
            drivingStatusText = "Reconnecting to the microphone..."
            try? await Task.sleep(nanoseconds: 700_000_000)
            guard !Task.isCancelled, promptSessionGeneration == listeningSession, drivingModeEnabled, showPrompt, drivingPromptState == .listening else { return }
            started = await speechManager.startRecording()
        }
        guard promptSessionGeneration == listeningSession else { return }
        guard !Task.isCancelled, drivingModeEnabled, showPrompt, drivingPromptState == .listening else {
            speechManager.stopRecording()
            return
        }
        guard started else {
            if speechManager.authorizationNeedsSettings {
                drivingPromptState = .idle
                drivingModeEnabled = false
                handsFreeNeedsSettings = true
                drivingStatusText = "Microphone and Speech Recognition access must be enabled in Settings."
            } else {
                drivingPromptState = .idle
                drivingStatusText = "Microphone unavailable. The podcast is paused. Tap the microphone to retry, or turn off hands-free to type an answer."
            }
            return
        }
        microphoneStartRetryCount = 0
        listeningStartDate = now()
        drivingStatusText = "Listening on \(speechManager.inputName)..."
        drivingStatusText += speechManager.maximumAnswerSeconds >= 90
            ? " Pause to submit; up to 90 seconds per answer."
            : " Pause to submit; up to about a minute per answer."
        startSilenceWatch()
    }

    private func startSilenceWatch() {
        silenceWatchTask?.cancel()
        silenceWatchTask = Task { @MainActor in
            while !Task.isCancelled && drivingPromptState == .listening && showPrompt {
                try? await Task.sleep(nanoseconds: 400_000_000)
                guard !Task.isCancelled, drivingModeEnabled, drivingPromptState == .listening, showPrompt else { return }
                let transcript = speechManager.transcript.trimmingCharacters(in: .whitespacesAndNewlines)
                let listenTime = now().timeIntervalSince(listeningStartDate)

                if transcript.isEmpty {
                    if !speechManager.isRecording {
                        silenceWatchTask = nil
                        await handleEmptyListeningAttempt()
                        return
                    }
                    if listenTime >= 15, !speechManager.hasDetectedVoice {
                        silenceWatchTask = nil
                        await handleEmptyListeningAttempt()
                        return
                    }
                    if listenTime >= 25, speechManager.hasDetectedVoice {
                        silenceWatchTask = nil
                        await handleEmptyListeningAttempt()
                        return
                    }
                    continue
                }

                if !speechManager.isRecording {
                    // Release the watcher handle without cancelling the task that performs grading.
                    silenceWatchTask = nil
                    await stopListeningAndSubmitIfPossible()
                    return
                }

                let latestActivity = max(transcriptUpdateDate, speechManager.lastVoiceActivityDate)
                let silence = now().timeIntervalSince(latestActivity)
                if (silence >= 3.5 && listenTime >= 3.5) || listenTime >= speechManager.maximumAnswerSeconds {
                    // Cancelling this task here would also cancel its URLSession grading request.
                    silenceWatchTask = nil
                    await stopListeningAndSubmitIfPossible()
                    return
                }
            }
        }
    }

    private func stopListeningAndSubmitIfPossible() async {
        guard drivingPromptState == .listening else { return }
        let listeningSession = promptSessionGeneration
        drivingPromptState = .submitting
        drivingStatusText = "Finishing your response..."
        silenceWatchTask?.cancel()
        silenceWatchTask = nil
        let transcript = await speechManager.finishRecording()
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard drivingModeEnabled, showPrompt, promptSessionGeneration == listeningSession else { return }
        guard !transcript.isEmpty else {
            await handleEmptyListeningAttempt()
            return
        }

        if let command = handsFreeCommand(from: transcript) {
            answerText = ""
            switch command {
            case .repeatQuestion:
                guard let prompt = activePrompt else { return }
                drivingPromptState = .announcingPrompt
                drivingStatusText = "Repeating the question..."
                speak(text: NaturalNarrationService.promptText(question: prompt.question), persist: true)
            case .startOver:
                drivingPromptState = .retryingListening
                drivingStatusText = "Starting your answer over..."
                speak(text: "Okay. Start your answer again after I finish speaking.")
            case .skipQuestion:
                drivingPromptState = .speakingFeedback
                drivingStatusText = "Skipping this question..."
                speak(text: "No problem. I'll save this question for later and continue the podcast.")
            }
            return
        }

        answerText = transcript
        guard let pointsStore else {
            drivingPromptState = .idle
            drivingStatusText = "Unable to grade right now."
            return
        }
        await submitAnswer(pointsStore: pointsStore)
    }

    private func handleEmptyListeningAttempt() async {
        if speechManager.isRecording {
            speechManager.stopRecording()
        }
        silenceWatchTask?.cancel()
        silenceWatchTask = nil

        if emptyListeningRetryCount == 0, drivingModeEnabled, showPrompt {
            emptyListeningRetryCount += 1
            drivingPromptState = .retryingListening
            drivingStatusText = "No answer heard. Trying once more..."
            speak(text: "I didn't hear an answer. Please try again now.")
        } else {
            drivingPromptState = .idle
            drivingStatusText = "No answer heard. The podcast is paused. Tap the microphone when you're ready, or turn off hands-free to type an answer."
        }
    }

    private enum HandsFreeCommand {
        case repeatQuestion
        case startOver
        case skipQuestion
    }

    private func handsFreeCommand(from transcript: String) -> HandsFreeCommand? {
        let normalized = transcript
            .lowercased()
            .replacingOccurrences(of: "[^a-z0-9 ]", with: " ", options: .regularExpression)
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)

        // Commands are short. Anything longer is always graded as an answer, even if it
        // happens to contain a word like "skip" or "repeat".
        let wordCount = normalized.split(separator: " ").count
        guard wordCount > 0, wordCount <= 8 else { return nil }

        // Strip polite lead-ins and trailing "please" so "Can you repeat the question
        // please" and "Please skip this one" are understood.
        var core = normalized
        let leadIns = [
            "please ", "can you ", "could you ", "would you ", "will you ", "can we ", "can i ",
            "could i ", "let s ", "lets ", "let me ", "i want to ", "i d like to ", "id like to ",
            "just ", "okay ", "ok ", "um ", "uh ", "sorry "
        ]
        var stripped = true
        while stripped {
            stripped = false
            for leadIn in leadIns where core.hasPrefix(leadIn) {
                core.removeFirst(leadIn.count)
                stripped = true
            }
        }
        for trailer in [" please", " for me"] where core.hasSuffix(trailer) {
            core.removeLast(trailer.count)
        }

        if ["what was the question", "what s the question", "what is the question", "whats the question"].contains(core) {
            return .repeatQuestion
        }
        let repeatWords = core.split(separator: " ").map(String.init)
        if let verb = repeatWords.first, ["repeat", "say", "read", "ask"].contains(verb),
           repeatWords.dropFirst().allSatisfy({ ["the", "that", "this", "question", "again", "it"].contains($0) }),
           verb == "repeat" || repeatWords.contains("again") || repeatWords.contains("question") {
            return .repeatQuestion
        }

        if ["start over", "start my answer over", "start again", "erase my answer", "try again", "redo my answer"]
            .contains(core) {
            return .startOver
        }

        let skipWords = core.split(separator: " ").map(String.init)
        if let verb = skipWords.first, ["skip", "next"].contains(verb),
           skipWords.dropFirst().allSatisfy({ ["this", "the", "that", "question", "one", "it"].contains($0) }) {
            return .skipQuestion
        }
        if ["continue the podcast", "move on", "keep going", "resume the podcast"].contains(core) {
            return .skipQuestion
        }
        return nil
    }

    func appDidEnterBackground() {
        persistPlaybackPosition(force: true)
    }

    func appDidBecomeActive() {
        Task { await CloudAnalysisClient.retryAcknowledgements() }
        refreshDownloadedAudio()
        restorePlaybackPositionIfReady(duration: audioManager.duration)
        // A permission failure temporarily exposes typing, but must not overwrite the
        // listener's saved hands-free choice. Returning from Settings restores it.
        if handsFreeNeedsSettings, HandsFreePreference.isEnabled(), !speechManager.authorizationNeedsSettings {
            setHandsFreeMode(true)
        }
        guard handsFreePausedForInterruption, !audioInterruptionActive else { return }
        handsFreePausedForInterruption = false
        guard drivingModeEnabled, showPrompt, let activePrompt else { return }
        beginDrivingFlow(for: activePrompt)
    }

    private func handleAudioSessionInterruption(_ notification: Notification) {
        guard drivingModeEnabled, showPrompt else { return }
        guard let info = notification.userInfo,
              let rawType = info[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: rawType) else { return }

        switch type {
        case .began:
            audioInterruptionActive = true
            switch drivingPromptState {
            case .announcingPrompt, .listening, .retryingListening:
                promptSessionGeneration = UUID()
                handsFreePausedForInterruption = true
                silenceWatchTask?.cancel()
                silenceWatchTask = nil
                speechManager.stopRecording()
                cancelActiveNarration()
                drivingPromptState = .idle
                drivingStatusText = "Hands-free paused for another audio session."
            case .submitting:
                shouldResumeFeedbackAfterInterruption = true
                drivingStatusText = "Finishing your answer. Feedback will wait for the audio interruption to end."
            case .speakingFeedback:
                shouldResumeFeedbackAfterInterruption = true
                cancelActiveNarration()
                drivingPromptState = .idle
                drivingStatusText = "Feedback paused for another audio session."
            default:
                break
            }
        case .ended:
            audioInterruptionActive = false
            let options = (info[AVAudioSessionInterruptionOptionKey] as? UInt).map(AVAudioSession.InterruptionOptions.init(rawValue:)) ?? []
            guard options.contains(.shouldResume) else {
                handsFreePausedForInterruption = false
                shouldResumeFeedbackAfterInterruption = false
                return
            }
            if shouldResumeFeedbackAfterInterruption, hasScoredActivePrompt {
                replayFeedbackNarration()
            } else {
                appDidBecomeActive()
            }
        @unknown default:
            break
        }
    }

    private func cancelDrivingFlow() {
        promptSessionGeneration = UUID()
        evaluationID = nil
        isEvaluating = false
        dictationPrefix = nil
        silenceWatchTask?.cancel()
        silenceWatchTask = nil
        speechManager.stopRecording()
        drivingPromptState = .idle
        drivingStatusText = ""
        handsFreePausedForInterruption = false
        shouldResumeFeedbackAfterInterruption = false
        audioInterruptionActive = false
        cancelActiveNarration()
    }

    private func activatePrompt(_ prompt: Prompt, beginDriving: Bool) {
        cancelDrivingFlow()
        audioManager.setPlaybackHeld(true)
        markPromptEncountered(prompt)
        activePrompt = prompt
        showPrompt = true

        if let response = promptResponses[prompt.id] {
            answerText = response.answer
            feedbackText = response.feedback
            lastScore = response.score ?? 0
            lastGrade = response.grade ?? .f
            lastAwardedPoints = response.awardedPoints
            hasScoredActivePrompt = response.score != nil
        } else {
            answerText = ""
            feedbackText = ""
            lastScore = 0
            lastGrade = .f
            lastAwardedPoints = 0
            hasScoredActivePrompt = false
        }

        if beginDriving {
            beginDrivingFlow(for: prompt)
        } else {
            drivingPromptState = .idle
            drivingStatusText = ""
        }

        AgoraHaptics.impact()
        if !drivingModeEnabled {
            announceForVoiceOver("Agora check-in. \(prompt.question)")
        }
        #if canImport(UIKit)
        // With the phone locked and hands-free off, explain the pause where the listener
        // can see and hear it, instead of the podcast just stopping.
        if !drivingModeEnabled, UIApplication.shared.applicationState == .background {
            isShowingCheckInOnLockScreen = true
            nowPlaying.showCheckIn(question: prompt.question)
            speak(text: "Agora check-in ready. Open the app to answer.", preferNatural: false)
        }
        #endif
    }

    private func announceForVoiceOver(_ message: String) {
        #if canImport(UIKit)
        guard UIAccessibility.isVoiceOverRunning else { return }
        UIAccessibility.post(notification: .announcement, argument: message)
        #endif
    }

    private func updateNowPlayingPosition() {
        nowPlaying.update(
            elapsed: audioManager.currentTime,
            isPlaying: audioManager.isPlaying,
            duration: audioManager.duration
        )
    }

    private func markPromptEncountered(_ prompt: Prompt) {
        let isNew = promptedIDs.insert(prompt.id).inserted
        if !encounteredPromptIDs.contains(prompt.id) {
            encounteredPromptIDs.append(prompt.id)
        }
        persistPromptHistory()
        // The next upcoming questions changed, so prepare their narration.
        if isNew { prefetchUpcomingPromptNarration() }
    }

    private func saveActiveDraft() {
        guard let prompt = activePrompt else { return }
        let trimmedAnswer = answerText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedAnswer.isEmpty || promptResponses[prompt.id] != nil else { return }

        var response = promptResponses[prompt.id] ?? PromptResponse(
            promptID: prompt.id,
            answer: answerText,
            score: nil,
            grade: nil,
            awardedPoints: 0,
            feedback: "",
            lastUpdated: Date()
        )
        if response.answer.trimmingCharacters(in: .whitespacesAndNewlines) != trimmedAnswer {
            response.score = nil
            response.grade = nil
            response.feedback = ""
        }
        response.answer = answerText
        response.lastUpdated = Date()
        promptResponses[prompt.id] = response
        persistPromptHistory()
    }

    private func loadPromptHistory(for episode: Episode) {
        guard let data = UserDefaults.standard.data(forKey: historyKey(for: episode.id)),
              let snapshot = try? JSONDecoder().decode(PromptHistorySnapshot.self, from: data) else {
            promptResponses = [:]
            earnedPointsByPrompt = [:]
            encounteredPromptIDs = []
            promptedIDs = []
            return
        }
        let validPromptIDs = Set(episode.prompts.map(\.id))
        earnedPointsByPrompt = snapshot.pointAwardHistory.filter { validPromptIDs.contains($0.key) }
        promptResponses = Dictionary(
            uniqueKeysWithValues: snapshot.responses
                .filter { validPromptIDs.contains($0.promptID) }
                .map { ($0.promptID, $0) }
        )
        encounteredPromptIDs = snapshot.encounteredPromptIDs.filter(validPromptIDs.contains)
        promptedIDs = Set(encounteredPromptIDs)
    }

    private func persistPromptHistory() {
        let snapshot = PromptHistorySnapshot(
            responses: Array(promptResponses.values),
            encounteredPromptIDs: encounteredPromptIDs,
            earnedPointsByPrompt: earnedPointsByPrompt
        )
        guard let data = try? JSONEncoder().encode(snapshot) else { return }
        UserDefaults.standard.set(data, forKey: historyKey(for: episode.id))
    }

    /// Clears the saved answers and position of a deleted episode. Call it once the
    /// player has moved to another episode, because leaving one saves its position.
    func forgetProgress(for episodeID: UUID) {
        guard episode.id != episodeID else { return }
        UserDefaults.standard.removeObject(forKey: historyKey(for: episodeID))
        UserDefaults.standard.removeObject(forKey: Self.playbackPositionKey(for: episodeID))
    }

    private func historyKey(for episodeID: UUID) -> String {
        "TheAgoraLA.PromptHistory.\(episodeID.uuidString)"
    }

    private func preparePlaybackRestore(for episode: Episode) {
        guard !episode.audioURL.isFileURL else {
            pendingPlaybackRestore = nil
            return
        }
        let position = Self.savedPlaybackPosition(for: episode.id)
        lastPersistedEpisodeID = episode.id
        lastPersistedPosition = position
        lastPlaybackPositionWrite = Date()
        pendingPlaybackRestore = position > 0.5 ? (episode.id, position) : nil
    }

    private func restorePlaybackPositionIfReady(duration: Double) {
        guard duration.isFinite, duration > 1,
              let pending = pendingPlaybackRestore,
              pending.episodeID == episode.id,
              audioManager.loadedURL == downloads.playbackURL(for: episode) else { return }

        let target = min(max(pending.position, 0), duration)
        pendingPlaybackRestore = nil
        isApplyingPlaybackRestore = true
        audioManager.seek(to: target)
        // Check-ins before the restored position are queued by the next scan, not asked.
        lastPromptScanTime = target
        nowPlaying.update(elapsed: target, isPlaying: false, duration: duration)
        isApplyingPlaybackRestore = false
    }

    private func persistPlaybackPosition(force: Bool = false) {
        guard !isChangingEpisode,
              !isApplyingPlaybackRestore,
              pendingPlaybackRestore == nil,
              !episode.audioURL.isFileURL,
              audioManager.loadedURL == downloads.playbackURL(for: episode) else { return }

        let rawPosition = audioManager.currentTime
        guard rawPosition.isFinite, rawPosition >= 0 else { return }
        let position = audioManager.duration.isFinite && audioManager.duration > 0
            ? min(rawPosition, audioManager.duration)
            : rawPosition
        let now = Date()
        let episodeChanged = lastPersistedEpisodeID != episode.id
        let movedBackward = !episodeChanged && position < lastPersistedPosition - 5
        let movedEnough = episodeChanged || abs(position - lastPersistedPosition) >= 2
        let enoughTimePassed = now.timeIntervalSince(lastPlaybackPositionWrite) >= 2
        guard force || movedBackward || (movedEnough && enoughTimePassed) else { return }

        UserDefaults.standard.set(position, forKey: Self.playbackPositionKey(for: episode.id))
        lastPersistedEpisodeID = episode.id
        lastPersistedPosition = position
        lastPlaybackPositionWrite = now
    }

    private static func savedPlaybackPosition(for episodeID: UUID) -> Double {
        let position = UserDefaults.standard.double(forKey: playbackPositionKey(for: episodeID))
        return position.isFinite && position >= 0 ? position : 0
    }

    private static func playbackPositionKey(for episodeID: UUID) -> String {
        playbackPositionKeyPrefix + episodeID.uuidString
    }

    private func prefetchUpcomingPromptNarration() {
        guard drivingModeEnabled, selectedNarrationVoiceID == NarrationVoiceOption.automaticID else {
            narrationPrefetchTask?.cancel()
            narrationPrefetchTask = nil
            narrationPrefetchSignature = nil
            return
        }
        let questions = episode.prompts.sorted { $0.timestampSeconds < $1.timestampSeconds }
            .filter { !promptedIDs.contains($0.id) }.prefix(2)
            .map { NaturalNarrationService.promptText(question: $0.question) }
        guard !questions.isEmpty else {
            narrationPrefetchTask?.cancel()
            narrationPrefetchTask = nil
            narrationPrefetchSignature = nil
            return
        }
        let signature = ([episode.id.uuidString] + questions).joined(separator: "\n")
        guard signature != narrationPrefetchSignature,
              let apiKey = AIAccountStore.apiKey(), !apiKey.isEmpty else { return }
        // Respect an explicit AI-processing opt-out, including when the key is still saved.
        guard AIProcessingConsent.isAllowed() else { return }
        narrationPrefetchSignature = signature
        narrationPrefetchTask?.cancel()
        narrationPrefetchTask = Task {
            // Debounce prompt edits so typing does not generate a paid clip per keystroke.
            try? await Task.sleep(nanoseconds: 600_000_000)
            for text in questions {
                guard !Task.isCancelled, AIAccountStore.apiKey() == apiKey,
                      AIProcessingConsent.isAllowed() else { return }
                _ = try? await NaturalNarrationService.shared.audio(for: text, apiKey: apiKey, persist: true)
            }
        }
    }

    private func speak(text: String, persist: Bool = false, preferNatural: Bool? = nil) {
        cancelActiveNarration()
        let id = UUID()
        narrationID = id
        let session = promptSessionGeneration
        let state = drivingPromptState
        narrator.speak(
            text: text, persist: persist,
            preferNatural: preferNatural ?? (selectedNarrationVoiceID == NarrationVoiceOption.automaticID),
            voice: selectedNarrationVoice(),
            status: { [weak self] message in
                guard let self, self.narrationID == id else { return }
                self.drivingStatusText = message
            },
            completion: { [weak self] result in
                guard let self, self.narrationID == id,
                      self.promptSessionGeneration == session,
                      self.drivingPromptState == state else { return }
                self.narrationID = nil
                switch result {
                case .success:
                    self.narrationTask = Task { [weak self] in
                        await self?.advanceAfterSpeech(from: state, session: session)
                    }
                case .failure(let error):
                    self.drivingPromptState = .idle
                    self.drivingStatusText = "Narration unavailable. \(error.localizedDescription) Review the text, then continue when you're ready."
                }
            }
        )
    }

    private func cancelActiveNarration() {
        narrationID = nil
        narrationTask?.cancel()
        narrationTask = nil
        narrator.stop()
    }

    private func advanceAfterSpeech(from completedState: DrivingPromptState, session: UUID) async {
        guard !Task.isCancelled, promptSessionGeneration == session,
              drivingModeEnabled, showPrompt, drivingPromptState == completedState else { return }
        switch completedState {
        case .announcingPrompt, .retryingListening:
            await startListening()
        case .speakingFeedback:
            // Only an explicit successful completion can release the playback hold.
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard !Task.isCancelled, promptSessionGeneration == session,
                  drivingModeEnabled, showPrompt, drivingPromptState == completedState else { return }
            continuePlayback()
        default:
            break
        }
    }

    private func spokenFeedback(for result: AIResult) -> String {
        let scoreDescription = "You scored \(result.score) out of 100."
        return "\(scoreDescription) \(result.feedback)"
    }

    private func selectedNarrationVoice() -> AVSpeechSynthesisVoice? {
        if selectedNarrationVoiceID != NarrationVoiceOption.automaticID,
           let selected = AVSpeechSynthesisVoice(identifier: selectedNarrationVoiceID) {
            return selected
        }
        if let bestSystemVoiceID, let best = AVSpeechSynthesisVoice(identifier: bestSystemVoiceID) {
            return best
        }
        return AVSpeechSynthesisVoice(language: "en-US")
    }

    private static let automaticVoiceOption = NarrationVoiceOption(
        id: NarrationVoiceOption.automaticID,
        name: "Natural AI Voice",
        detail: "Upcoming questions are prepared ahead and replayed with the same natural AI voice. If it can't be prepared, your best installed voice reads instead."
    )

    private func loadNarrationVoiceOptions() {
        Task { [weak self] in
            let ranked = await Task.detached(priority: .utility) {
                PlayerViewModel.rankedNarrationVoiceOptions()
            }.value
            guard let self else { return }
            self.bestSystemVoiceID = ranked.first?.id
            self.narrationVoiceOptions = [Self.automaticVoiceOption] + ranked.prefix(8)
            // A saved voice that has since been deleted falls back to the natural voice.
            if let restored = self.restoredNarrationVoiceID,
               restored == self.selectedNarrationVoiceID,
               restored != NarrationVoiceOption.automaticID,
               !ranked.isEmpty,
               !ranked.contains(where: { $0.id == restored }) {
                self.selectedNarrationVoiceID = NarrationVoiceOption.automaticID
            }
            self.restoredNarrationVoiceID = nil
        }
    }

    nonisolated private static func rankedNarrationVoiceOptions() -> [NarrationVoiceOption] {
        rankedEnglishVoices(AVSpeechSynthesisVoice.speechVoices()).map { voice in
            NarrationVoiceOption(
                id: voice.identifier,
                name: voice.name,
                detail: "\(qualityName(voice.quality)) · \(voice.language)"
            )
        }
    }

    nonisolated private static func rankedEnglishVoices(
        _ voices: [AVSpeechSynthesisVoice]
    ) -> [AVSpeechSynthesisVoice] {
        voices
            .filter {
                $0.language.lowercased().hasPrefix("en")
                    && isNarrationAppropriate($0)
            }
            .sorted { lhs, rhs in
                let leftScore = qualityRank(lhs.quality) * 100
                    + naturalVoiceRank(lhs.name)
                    + (lhs.language.lowercased() == "en-us" ? 5 : 0)
                let rightScore = qualityRank(rhs.quality) * 100
                    + naturalVoiceRank(rhs.name)
                    + (rhs.language.lowercased() == "en-us" ? 5 : 0)
                if leftScore != rightScore { return leftScore > rightScore }
                return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
            }
    }

    nonisolated private static func isNarrationAppropriate(_ voice: AVSpeechSynthesisVoice) -> Bool {
        if #available(iOS 17.0, *), voice.voiceTraits.contains(.isNoveltyVoice) {
            return false
        }
        let noveltyNames: Set<String> = [
            "albert", "bad news", "bahh", "bells", "boing", "bubbles", "cellos",
            "fred", "good news", "jester", "organ", "superstar", "trinoids",
            "whisper", "wobble", "zarvox"
        ]
        return !noveltyNames.contains(voice.name.lowercased())
    }

    nonisolated private static func naturalVoiceRank(_ name: String) -> Int {
        let preferredNames = [
            "samantha", "ava", "allison", "susan", "alex", "tom", "aaron",
            "nicky", "jamie", "evan", "nathan", "daniel", "karen", "moira", "tessa"
        ]
        let normalizedName = name.lowercased()
        guard let index = preferredNames.firstIndex(where: { normalizedName.contains($0) }) else {
            return 0
        }
        return preferredNames.count - index + 10
    }

    nonisolated private static func qualityRank(_ quality: AVSpeechSynthesisVoiceQuality) -> Int {
        switch quality {
        case .premium: return 3
        case .enhanced: return 2
        case .default: return 1
        @unknown default: return 0
        }
    }

    nonisolated private static func qualityName(_ quality: AVSpeechSynthesisVoiceQuality) -> String {
        switch quality {
        case .premium: return "Premium"
        case .enhanced: return "Enhanced"
        case .default: return "Standard"
        @unknown default: return "System"
        }
    }
}
