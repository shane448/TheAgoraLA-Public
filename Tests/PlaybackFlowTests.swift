import AVFoundation
import Combine
import SwiftUI
import XCTest
@testable import TheAgoraLA

@MainActor
private final class StubSpeech: SpeechRecognizing {
    @Published var transcript = ""
    var transcriptPublisher: AnyPublisher<String, Never> { $transcript.eraseToAnyPublisher() }
    let changes = PassthroughSubject<Void, Never>()
    var updates: AnyPublisher<Void, Never> { changes.eraseToAnyPublisher() }
    var isRecording = false
    var inputName = "Test microphone"
    var inputLevel = 0.0
    var hasDetectedVoice = false
    var lastVoiceActivityDate = Date.distantPast
    var authorizationNeedsSettings = false
    var canStart = true
    var starts = 0
    var finalTranscript: String?
    var delayFinalization = false
    var finalization: CheckedContinuation<String, Never>?
    func requestAuthorization() async -> Bool { !authorizationNeedsSettings }
    func startRecording() async -> Bool {
        starts += 1
        transcript = ""
        isRecording = canStart
        return canStart
    }
    func finishRecording() async -> String {
        isRecording = false
        if delayFinalization {
            return await withCheckedContinuation { finalization = $0 }
        }
        return finalTranscript ?? transcript
    }
    func stopRecording() { isRecording = false }
}

@MainActor
private final class StubNarrator: PromptNarrating {
    struct Reading {
        let text: String
        let persist: Bool
        let completion: (Result<Void, Error>) -> Void
    }
    var readings: [Reading] = []
    func speak(text: String, persist: Bool, preferNatural: Bool, voice: AVSpeechSynthesisVoice?,
               status: @escaping (String) -> Void, completion: @escaping (Result<Void, Error>) -> Void) {
        readings.append(Reading(text: text, persist: persist, completion: completion))
    }
    func stop() {}
    func finish(_ index: Int? = nil, successfully: Bool = true) {
        let selected = index ?? readings.count - 1
        guard readings.indices.contains(selected) else { XCTFail("Expected a pending narration"); return }
        readings[selected].completion(successfully ? .success(()) : .failure(NaturalNarrationError.invalidAudio))
    }
}

@MainActor
private final class StubGrader: AnswerEvaluating {
    var answers: [String] = []
    var cancelled: [Bool] = []
    var delayed = false
    var continuation: CheckedContinuation<AIResult, Never>?
    var result = AIResult(score: 90, grade: .a, feedback: "You captured the main idea. Add the reason: evidence changed the speaker's view.", awardedPoints: 10)
    func evaluateAnswer(question: String, expectedAnswer: String, userAnswer: String,
                        transcript: String?, progressSeconds: Double?, analysisDepth: AnswerAnalysisDepth) async -> AIResult {
        answers.append(userAnswer)
        cancelled.append(Task.isCancelled)
        if delayed { return await withCheckedContinuation { continuation = $0 } }
        return result
    }
}

@MainActor
final class PlaybackFlowTests: XCTestCase {
    private struct Harness {
        let vm: PlayerViewModel
        let speech: StubSpeech
        let narrator: StubNarrator
        let grader: StubGrader
        let points: PointsStore
        let clock: TestClock
        let prompt: Prompt
    }
    private final class TestClock { var date = Date() }
    private var models: [PlayerViewModel] = []
    private var temporaryFiles: [URL] = []

    override func tearDown() {
        for vm in models {
            vm.continuePlayback()
            vm.audioManager.pause()
            UserDefaults.standard.removeObject(forKey: "TheAgoraLA.PromptHistory.\(vm.episode.id.uuidString)")
        }
        models.removeAll()
        for url in temporaryFiles { try? FileManager.default.removeItem(at: url) }
        temporaryFiles.removeAll()
        super.tearDown()
    }

    private func eventually(_ predicate: () -> Bool, file: StaticString = #filePath, line: UInt = #line) async {
        let deadline = Date().addingTimeInterval(5)
        while !predicate(), Date() < deadline { try? await Task.sleep(nanoseconds: 20_000_000) }
        XCTAssertTrue(predicate(), file: file, line: line)
    }

    private func makeHarness(handsFree: Bool = true, reachFirstPrompt: Bool = true) async throws -> Harness {
        let speech = StubSpeech(), narrator = StubNarrator(), grader = StubGrader(), clock = TestClock()
        let vm = PlayerViewModel(speechManager: speech, aiService: grader, narrator: narrator, now: { clock.date })
        models.append(vm)
        vm.drivingModeEnabled = handsFree
        vm.selectedNarrationVoiceID = "test-local-voice" // Disables paid prefetch; narrator is injected.
        vm.feedbackDetailLevel = .full
        let prompt = Prompt(id: UUID(), timestampSeconds: 2, question: "Why did the speaker change their mind?",
                            expectedAnswer: "New evidence changed the speaker's view.", timingVerified: true)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("agora-flow-\(UUID()).wav")
        temporaryFiles.append(url)
        // A real local AVPlayer item makes prompt scheduling and playback holds part of the test.
        let format = AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1)!
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 160_000)!
        buffer.frameLength = buffer.frameCapacity
        buffer.floatChannelData![0].initialize(repeating: 0, count: Int(buffer.frameLength))
        do {
            let file = try AVAudioFile(forWriting: url, settings: format.settings)
            try file.write(from: buffer)
        }
        vm.updateEpisode(Episode(id: UUID(), title: "Regression episode", audioURL: url, prompts: [prompt]))
        vm.audioManager.load(url: url)
        await eventually { vm.audioManager.duration > 1 }
        let points = PointsStore()
        vm.bind(pointsStore: points)
        vm.audioManager.play()
        if reachFirstPrompt {
            vm.checkForPrompt(at: 3)
            XCTAssertTrue(vm.showPrompt)
            XCTAssertTrue(vm.audioManager.playbackIsHeld)
            XCTAssertFalse(vm.audioManager.isPlaying)
        }
        return Harness(vm: vm, speech: speech, narrator: narrator, grader: grader, points: points, clock: clock, prompt: prompt)
    }

    private func beginAnswer(_ h: Harness) async {
        XCTAssertEqual(h.vm.drivingPromptState, .announcingPrompt)
        h.narrator.finish()
        await eventually { h.speech.isRecording }
        XCTAssertEqual(h.vm.drivingPromptState, .listening)
        XCTAssertTrue(h.vm.audioManager.playbackIsHeld)
    }

    private func submitBySilence(_ h: Harness, answer: String = "The speaker considered new evidence") async {
        h.speech.transcript = answer
        await eventually { h.vm.answerText == answer }
        h.clock.date = h.clock.date.addingTimeInterval(4)
        await eventually { !h.grader.answers.isEmpty }
    }

    func testFullQuestionAnswerFeedbackResumeForEveryDetailLevel() async throws {
        for detail in FeedbackDetailLevel.allCases {
            let h = try await makeHarness()
            h.vm.feedbackDetailLevel = detail
            let pointsBefore = h.points.totalPoints
            await beginAnswer(h)
            h.speech.finalTranscript = "New evidence changed the speaker's view completely"
            await submitBySilence(h)
            await eventually { h.vm.drivingPromptState == .speakingFeedback }
            XCTAssertEqual(h.grader.answers, [h.speech.finalTranscript!])
            XCTAssertEqual(h.grader.cancelled, [false])
            XCTAssertTrue(h.vm.hasScoredActivePrompt)
            XCTAssertEqual(h.vm.feedbackText, h.grader.result.feedback)
            XCTAssertEqual(h.vm.response(for: h.prompt)?.answer, h.speech.finalTranscript)
            XCTAssertEqual(h.points.totalPoints - pointsBefore, 10)
            XCTAssertTrue(h.narrator.readings.last!.text.contains(h.grader.result.feedback))
            XCTAssertFalse(h.narrator.readings.last!.persist)
            h.vm.play() // Lock-screen Play must not skip feedback.
            XCTAssertTrue(h.vm.audioManager.playbackIsHeld)
            h.narrator.finish()
            await eventually { !h.vm.showPrompt }
            XCTAssertFalse(h.vm.audioManager.playbackIsHeld)
            XCTAssertTrue(h.vm.audioManager.isPlaying)
            // A duplicate completion cannot reopen/advance anything or award twice.
            h.narrator.finish()
            XCTAssertEqual(h.points.totalPoints - pointsBefore, 10)
            h.vm.audioManager.pause()
        }
    }

    func testPlayCannotDismissFirstQuestionWhileAnnouncingOrListening() async throws {
        let h = try await makeHarness()
        h.vm.play()
        XCTAssertEqual(h.vm.drivingPromptState, .announcingPrompt)
        XCTAssertTrue(h.vm.showPrompt)
        await beginAnswer(h)
        h.vm.togglePlay()
        XCTAssertTrue(h.speech.isRecording)
        XCTAssertTrue(h.vm.audioManager.playbackIsHeld)
        XCTAssertTrue(h.grader.answers.isEmpty)
    }

    func testMicrophoneFailureKeepsQuestionPausedForRetry() async throws {
        let h = try await makeHarness()
        h.speech.canStart = false
        h.narrator.finish()
        await eventually { h.speech.starts == 2 && h.vm.drivingPromptState == .idle }
        XCTAssertTrue(h.vm.showPrompt)
        XCTAssertTrue(h.vm.audioManager.playbackIsHeld)
        XCTAssertEqual(h.narrator.readings.count, 1)
        h.speech.canStart = true
        h.vm.drivingMicTapped()
        await beginAnswer(h)
    }

    func testDeniedPermissionKeepsQuestionAndAllowsTypedSubmission() async throws {
        let h = try await makeHarness()
        h.speech.canStart = false
        h.speech.authorizationNeedsSettings = true
        h.narrator.finish()
        await eventually { h.vm.handsFreeNeedsSettings }
        XCTAssertFalse(h.vm.drivingModeEnabled)
        XCTAssertTrue(h.vm.audioManager.playbackIsHeld)
        h.vm.answerText = "Evidence changed the speaker's view"
        await h.vm.submitAnswer(pointsStore: h.points)
        XCTAssertTrue(h.vm.hasScoredActivePrompt)
        XCTAssertTrue(h.vm.showPrompt)
    }

    func testHandsFreeRecoversAfterReturningFromPermissionSettings() async throws {
        HandsFreePreference.setEnabled(true)
        let h = try await makeHarness()
        h.speech.canStart = false
        h.speech.authorizationNeedsSettings = true
        h.narrator.finish()
        await eventually { h.vm.handsFreeNeedsSettings }
        XCTAssertTrue(HandsFreePreference.isEnabled(), "A permission failure must not persist an off choice")
        XCTAssertFalse(h.vm.drivingModeEnabled) // Typing remains available meanwhile.
        XCTAssertTrue(h.vm.audioManager.playbackIsHeld)

        h.speech.canStart = true
        h.speech.authorizationNeedsSettings = false
        h.vm.appDidBecomeActive()
        await eventually { h.vm.drivingPromptState == .announcingPrompt }
        XCTAssertTrue(h.vm.drivingModeEnabled)
        XCTAssertFalse(h.vm.handsFreeNeedsSettings)
        await beginAnswer(h)
        await submitBySilence(h)
        await eventually { h.vm.drivingPromptState == .speakingFeedback }
        h.narrator.finish()
        await eventually { !h.vm.showPrompt }
        XCTAssertTrue(h.vm.audioManager.isPlaying)
    }

    func testExplicitlyTurningHandsFreeOffPreventsPermissionRecoveryFromEnablingIt() async throws {
        HandsFreePreference.setEnabled(true)
        let h = try await makeHarness()
        h.speech.canStart = false
        h.speech.authorizationNeedsSettings = true
        h.narrator.finish()
        await eventually { h.vm.handsFreeNeedsSettings }
        h.vm.setHandsFreeMode(false)
        h.speech.authorizationNeedsSettings = false
        h.vm.appDidBecomeActive()
        try? await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertFalse(h.vm.drivingModeEnabled)
        XCTAssertTrue(h.vm.audioManager.playbackIsHeld)
        XCTAssertEqual(h.narrator.readings.count, 1)
        HandsFreePreference.setEnabled(true)
    }

    func testTwoEmptyListeningAttemptsNeverResumePodcast() async throws {
        let h = try await makeHarness()
        await beginAnswer(h)
        h.clock.date = h.clock.date.addingTimeInterval(16)
        await eventually { h.vm.drivingPromptState == .retryingListening }
        h.narrator.finish()
        await eventually { h.speech.isRecording }
        h.clock.date = h.clock.date.addingTimeInterval(16)
        await eventually { h.vm.drivingPromptState == .idle }
        XCTAssertTrue(h.vm.showPrompt)
        XCTAssertTrue(h.vm.audioManager.playbackIsHeld)
        XCTAssertTrue(h.grader.answers.isEmpty)
    }

    func testRecognitionEndsEarlyWithNoWordsKeepsQuestionPaused() async throws {
        let h = try await makeHarness()
        await beginAnswer(h)
        h.speech.isRecording = false
        await eventually { h.vm.drivingPromptState == .retryingListening }
        h.narrator.finish()
        await eventually { h.speech.isRecording }
        h.speech.isRecording = false
        await eventually { h.vm.drivingPromptState == .idle }
        XCTAssertTrue(h.vm.audioManager.playbackIsHeld)
    }

    func testNarrationFailureDoesNotMasqueradeAsCompletion() async throws {
        let h = try await makeHarness()
        h.narrator.finish(successfully: false)
        XCTAssertEqual(h.vm.drivingPromptState, .idle)
        XCTAssertEqual(h.speech.starts, 0)
        XCTAssertTrue(h.vm.audioManager.playbackIsHeld)
        h.vm.drivingMicTapped()
        await beginAnswer(h)
        await submitBySilence(h)
        await eventually { h.vm.drivingPromptState == .speakingFeedback }
        h.narrator.finish(successfully: false)
        XCTAssertEqual(h.vm.drivingPromptState, .idle)
        XCTAssertTrue(h.vm.audioManager.playbackIsHeld)
        XCTAssertFalse(h.vm.feedbackText.isEmpty)
    }

    func testStopFeedbackAndLateCompletionStayPaused() async throws {
        let h = try await makeHarness()
        await beginAnswer(h)
        await submitBySilence(h)
        await eventually { h.vm.drivingPromptState == .speakingFeedback }
        h.vm.stopFeedbackNarration()
        h.narrator.finish()
        try? await Task.sleep(nanoseconds: 400_000_000)
        XCTAssertTrue(h.vm.showPrompt)
        XCTAssertTrue(h.vm.audioManager.playbackIsHeld)
        h.vm.continuePlayback()
        XCTAssertTrue(h.vm.audioManager.isPlaying)
    }

    func testStaleGradingCannotScoreReopenedSamePrompt() async throws {
        let h = try await makeHarness()
        h.grader.delayed = true
        await beginAnswer(h)
        await submitBySilence(h)
        h.vm.continuePlayback()
        h.vm.presentPrompt(h.prompt)
        h.vm.answerText = "A different answer"
        h.grader.continuation?.resume(returning: h.grader.result)
        h.grader.continuation = nil
        try? await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertTrue(h.vm.feedbackText.isEmpty)
        XCTAssertFalse(h.vm.hasScoredActivePrompt)
        XCTAssertTrue(h.vm.audioManager.playbackIsHeld)
    }

    func testStaleFinalRecognitionCannotSubmitAfterReset() async throws {
        let h = try await makeHarness()
        await beginAnswer(h)
        h.speech.delayFinalization = true
        h.vm.drivingMicTapped()
        await eventually { h.speech.finalization != nil }
        XCTAssertTrue(h.vm.resetPromptProgress(for: h.vm.episode.id))
        h.vm.presentPrompt(h.prompt)
        h.speech.finalization?.resume(returning: "An obsolete answer")
        h.speech.finalization = nil
        try? await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertTrue(h.grader.answers.isEmpty)
        XCTAssertTrue(h.vm.answerText.isEmpty)
        XCTAssertTrue(h.vm.audioManager.playbackIsHeld)
    }

    func testStaleNarrationCannotStartMicrophoneForAnotherPrompt() async throws {
        let h = try await makeHarness()
        h.vm.presentPrompt(h.prompt)
        h.narrator.finish(0)
        try? await Task.sleep(nanoseconds: 500_000_000)
        XCTAssertEqual(h.speech.starts, 0)
        XCTAssertEqual(h.vm.drivingPromptState, .idle)
        XCTAssertTrue(h.vm.audioManager.playbackIsHeld)
    }

    func testNaturalLanguageAnswerContainingMoveOnIsGraded() async throws {
        let h = try await makeHarness()
        await beginAnswer(h)
        await submitBySilence(h, answer: "They chose to move on")
        XCTAssertEqual(h.grader.answers, ["They chose to move on"])
    }

    func testExplicitSpokenSkipResumesOnlyAfterAcknowledgement() async throws {
        let h = try await makeHarness()
        await beginAnswer(h)
        h.speech.transcript = "skip this question"
        await eventually { h.vm.answerText == "skip this question" }
        h.clock.date = h.clock.date.addingTimeInterval(4)
        await eventually { h.vm.drivingPromptState == .speakingFeedback }
        XCTAssertTrue(h.grader.answers.isEmpty)
        XCTAssertTrue(h.vm.audioManager.playbackIsHeld)
        h.narrator.finish()
        await eventually { !h.vm.showPrompt }
    }

    func testWrittenFeedbackWaitsForContinueAtEveryDetailLevel() async throws {
        for detail in FeedbackDetailLevel.allCases {
            let h = try await makeHarness(handsFree: false)
            h.vm.feedbackDetailLevel = detail
            h.vm.answerText = "New evidence"
            await h.vm.submitAnswer(pointsStore: h.points)
            XCTAssertTrue(h.vm.showPrompt)
            XCTAssertTrue(h.vm.audioManager.playbackIsHeld)
            XCTAssertFalse(h.vm.feedbackText.isEmpty)
            // Former timers fired at 1.6s/4.5s; waiting past both catches hidden automatic dismissals.
            try? await Task.sleep(nanoseconds: 4_700_000_000)
            XCTAssertTrue(h.vm.showPrompt)
            XCTAssertTrue(h.vm.audioManager.playbackIsHeld)
            h.vm.continuePlayback()
            XCTAssertTrue(h.vm.audioManager.isPlaying)
            h.vm.audioManager.pause()
        }
    }

    func testInterruptedFeedbackReplaysBeforeResume() async throws {
        let h = try await makeHarness()
        await beginAnswer(h)
        await submitBySilence(h)
        await eventually { h.vm.drivingPromptState == .speakingFeedback }
        let oldReading = h.narrator.readings.count - 1
        NotificationCenter.default.post(name: AVAudioSession.interruptionNotification, object: nil,
                                        userInfo: [AVAudioSessionInterruptionTypeKey: AVAudioSession.InterruptionType.began.rawValue])
        await eventually { h.vm.drivingPromptState == .idle }
        h.narrator.finish(oldReading)
        XCTAssertTrue(h.vm.audioManager.playbackIsHeld)
        NotificationCenter.default.post(name: AVAudioSession.interruptionNotification, object: nil,
                                        userInfo: [AVAudioSessionInterruptionTypeKey: AVAudioSession.InterruptionType.ended.rawValue,
                                                   AVAudioSessionInterruptionOptionKey: AVAudioSession.InterruptionOptions.shouldResume.rawValue])
        await eventually { h.narrator.readings.count > oldReading + 1 }
        XCTAssertTrue(h.vm.audioManager.playbackIsHeld)
        h.narrator.finish()
        await eventually { !h.vm.showPrompt }
    }
    func testFeedbackFinishingDuringInterruptionWaitsAndCanBeReplayed() async throws {
        let h = try await makeHarness()
        h.grader.delayed = true
        await beginAnswer(h)
        await submitBySilence(h)
        NotificationCenter.default.post(name: AVAudioSession.interruptionNotification, object: nil,
            userInfo: [AVAudioSessionInterruptionTypeKey: AVAudioSession.InterruptionType.began.rawValue])
        try? await Task.sleep(nanoseconds: 50_000_000)
        h.grader.continuation?.resume(returning: h.grader.result)
        h.grader.continuation = nil
        await eventually { h.vm.hasScoredActivePrompt }
        XCTAssertEqual(h.narrator.readings.count, 1)
        XCTAssertTrue(h.vm.audioManager.playbackIsHeld)
        NotificationCenter.default.post(name: AVAudioSession.interruptionNotification, object: nil,
            userInfo: [AVAudioSessionInterruptionTypeKey: AVAudioSession.InterruptionType.ended.rawValue,
                       AVAudioSessionInterruptionOptionKey: UInt(0)])
        try? await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertEqual(h.narrator.readings.count, 1)
        h.vm.replayFeedbackNarration()
        XCTAssertEqual(h.narrator.readings.count, 2)
        XCTAssertTrue(h.narrator.readings.last!.text.contains(h.grader.result.feedback))
        h.narrator.finish()
        await eventually { !h.vm.showPrompt }
        XCTAssertEqual(h.grader.answers.count, 1)
    }

    func testResetDuringFeedbackCompletionDelayCannotResume() async throws {
        let h = try await makeHarness()
        await beginAnswer(h)
        await submitBySilence(h)
        await eventually { h.vm.drivingPromptState == .speakingFeedback }
        h.narrator.finish()
        try? await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertTrue(h.vm.resetPromptProgress(for: h.vm.episode.id))
        try? await Task.sleep(nanoseconds: 400_000_000)
        XCTAssertFalse(h.vm.audioManager.isPlaying)
        XCTAssertFalse(h.vm.showPrompt)
        XCTAssertTrue(h.vm.promptResponses.isEmpty)
        XCTAssertEqual(h.vm.audioManager.currentTime, 0)
    }

    func testEditedAnswerCancelsObsoleteFeedbackBeforeResume() async throws {
        let h = try await makeHarness()
        await beginAnswer(h)
        await submitBySilence(h)
        await eventually { h.vm.drivingPromptState == .speakingFeedback }
        h.vm.answerText = "I want to correct my answer"
        h.vm.activeAnswerDidChange()
        h.narrator.finish()
        try? await Task.sleep(nanoseconds: 400_000_000)
        XCTAssertTrue(h.vm.audioManager.playbackIsHeld)
        XCTAssertFalse(h.vm.hasScoredActivePrompt)
        XCTAssertTrue(h.vm.feedbackText.isEmpty)
    }

    func testOfflineFeedbackIsReadAndRetryCannotDuplicatePoints() async throws {
        let h = try await makeHarness()
        h.grader.result = AIResult(score: 85, grade: .a, feedback: "Offline estimate. Add the new evidence that changed the speaker's view.", awardedPoints: 10, usedOfflineEstimate: true)
        await beginAnswer(h)
        await submitBySilence(h)
        await eventually { h.vm.drivingPromptState == .speakingFeedback }
        XCTAssertEqual(h.vm.response(for: h.prompt)?.usedOfflineEstimate, true)
        XCTAssertTrue(h.narrator.readings.last!.text.contains("Offline estimate"))
        h.vm.stopFeedbackNarration()
        let pointsAfterFirstAnswer = h.points.totalPoints
        h.grader.result = AIResult(score: 95, grade: .a, feedback: "Correct: new evidence changed the speaker's view.", awardedPoints: 10)
        await h.vm.submitAnswer(pointsStore: h.points)
        XCTAssertEqual(h.points.totalPoints, pointsAfterFirstAnswer)
        XCTAssertEqual(h.vm.response(for: h.prompt)?.usedOfflineEstimate, false)
        XCTAssertTrue(h.vm.audioManager.playbackIsHeld)
    }

    func testForegroundDoesNotRestartListeningDuringAnActiveInterruption() async throws {
        let h = try await makeHarness()
        await beginAnswer(h)
        NotificationCenter.default.post(name: AVAudioSession.interruptionNotification, object: nil,
            userInfo: [AVAudioSessionInterruptionTypeKey: AVAudioSession.InterruptionType.began.rawValue])
        await eventually { h.vm.drivingPromptState == .idle }
        let readingsBeforeForeground = h.narrator.readings.count
        h.vm.appDidBecomeActive()
        XCTAssertEqual(h.narrator.readings.count, readingsBeforeForeground)
        XCTAssertFalse(h.speech.isRecording)
        XCTAssertTrue(h.vm.audioManager.playbackIsHeld)
        NotificationCenter.default.post(name: AVAudioSession.interruptionNotification, object: nil,
            userInfo: [AVAudioSessionInterruptionTypeKey: AVAudioSession.InterruptionType.ended.rawValue,
                       AVAudioSessionInterruptionOptionKey: AVAudioSession.InterruptionOptions.shouldResume.rawValue])
        await eventually { h.narrator.readings.count == readingsBeforeForeground + 1 }
        h.narrator.finish()
        await eventually { h.speech.isRecording }
        XCTAssertTrue(h.vm.audioManager.playbackIsHeld)
    }

    // Check-ins fire only when playback crosses them continuously. Before this, a seek
    // past several check-ins asked the last one at once, about a passage the listener
    // skipped. Now anything skipped is saved to "Your Check-Ins" for later.
    func testSeekingPastACheckInQueuesItWithoutPausing() async throws {
        let h = try await makeHarness(reachFirstPrompt: false)
        h.vm.seek(to: 6)
        h.vm.checkForPrompt(at: 6.2)
        XCTAssertFalse(h.vm.showPrompt)
        XCTAssertFalse(h.vm.audioManager.playbackIsHeld)
        XCTAssertEqual(h.vm.queuedPrompts.map(\.id), [h.prompt.id])
        XCTAssertTrue(h.narrator.readings.isEmpty)
    }

    func testJumpThatSkipsACheckInWithoutSeekingQueuesIt() async throws {
        let h = try await makeHarness(reachFirstPrompt: false)
        h.vm.checkForPrompt(at: 0.6)
        // A restored position or stalled clock jumps well past the check-in.
        h.vm.checkForPrompt(at: 7)
        XCTAssertFalse(h.vm.showPrompt)
        XCTAssertEqual(h.vm.queuedPrompts.map(\.id), [h.prompt.id])
    }

    /// Start Listening loads an episode and plays it in the same step. The new player's
    /// late "paused" report must not mark it as stopped, or check-ins are never asked.
    func testNewListenersGetTheNewestStrongestAIUntilTheyChoose() {
        let key = "TheAgoraLA.AI.PowerLevel"
        let saved = UserDefaults.standard.string(forKey: key)
        defer { UserDefaults.standard.set(saved, forKey: key) }

        UserDefaults.standard.removeObject(forKey: key)
        XCTAssertEqual(AIAccountStore.selectedModelID(), AIModel.strongest)
        XCTAssertEqual(AIPowerLevel.inUse(saved: nil, onFreeCredits: true), .high, "Free credits use the strong AI")
        XCTAssertEqual(AIPowerLevel.inUse(saved: "maximum", onFreeCredits: true), .high)
        XCTAssertEqual(AIPowerLevel.inUse(saved: "maximum", onFreeCredits: false), .maximum)
        XCTAssertEqual(AIPowerLevel.inUse(saved: "economical", onFreeCredits: true), .economical)
        UserDefaults.standard.set(AIPowerLevel.balanced.rawValue, forKey: key)
        XCTAssertEqual(AIAccountStore.selectedModelID(), AIModel.balanced, "A listener's own choice is kept")

        for model in [AIModel.strongest, AIModel.strong, AIModel.balanced, AIModel.small] {
            XCTAssertTrue(model.hasPrefix("~") && model.hasSuffix("-latest"), "\(model) would stop getting newer versions")
        }
    }

    func testPlayingRightAfterLoadingStaysMarkedAsPlaying() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("agora-load-\(UUID()).wav")
        temporaryFiles.append(url)
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 8_000, channels: 1))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 80_000))
        buffer.frameLength = 80_000
        do {
            let file = try AVAudioFile(forWriting: url, settings: format.settings)
            try file.write(from: buffer)
        }

        let audio = AudioPlayerManager()
        audio.load(url: url)
        audio.play()
        await eventually { audio.currentTime > 0.2 }
        XCTAssertTrue(audio.isPlaying)

        audio.pause()
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertFalse(audio.isPlaying)
    }

    /// Every tap on Play buffers for a moment, so showing it must not push the controls around.
    func testWaitingForAudioNeverMovesTheControls() async throws {
        let h = try await makeHarness(handsFree: false, reachFirstPrompt: false)
        let host = UIHostingController(rootView: PlayerView(viewModel: h.vm).environmentObject(h.points))
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.rootViewController = host
        window.isHidden = false
        defer { window.isHidden = true }
        func height() -> CGFloat { host.sizeThatFits(in: CGSize(width: 390, height: CGFloat.greatestFiniteMagnitude)).height }
        await eventually { !h.vm.audioManager.isBuffering }
        let ready = height()

        // A server that accepts the connection and never answers keeps the player waiting.
        let server = socket(AF_INET, SOCK_STREAM, 0)
        defer { close(server) }
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        withUnsafeMutablePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                XCTAssertEqual(bind(server, $0, length), 0)
                XCTAssertEqual(listen(server, 5), 0)
                XCTAssertEqual(getsockname(server, $0, &length), 0)
            }
        }
        h.vm.audioManager.load(url: URL(string: "http://localhost:\(UInt16(bigEndian: address.sin_port))/never.mp3")!)
        for wait in [50_000_000, 1_200_000_000] as [UInt64] {
            try await Task.sleep(nanoseconds: wait)
            XCTAssertTrue(h.vm.audioManager.isBuffering)
            XCTAssertNil(h.vm.audioManager.playbackError)
            XCTAssertEqual(height(), ready, accuracy: 0.5, "Waiting for audio moved the player's controls")
        }
    }

    func testBundledSampleEpisodeIsReadyWithoutAnAIAccount() throws {
        let sample = MockEpisodeProvider.sampleEpisode
        XCTAssertFalse(sample.audioURL.isFileURL)
        XCTAssertEqual(sample.audioURL.scheme, "https")
        XCTAssertFalse((sample.summary ?? "").isEmpty)
        XCTAssertGreaterThanOrEqual(sample.prompts.count, PodcastPromptPolicy.minimumCount(for: sample.durationSeconds ?? 0))
        XCTAssertEqual(Set(sample.prompts.map(\.id)).count, sample.prompts.count)

        let segments = TranscriptTiming.segments(in: sample.transcript ?? "")
        let lastEnd = try XCTUnwrap(segments.last?.end)
        XCTAssertLessThanOrEqual(lastEnd, (sample.durationSeconds ?? 0) + 1)
        var previous = 0.0
        for prompt in sample.prompts {
            XCTAssertTrue(prompt.timingVerified)
            XCTAssertGreaterThan(prompt.timestampSeconds, previous)
            XCTAssertLessThanOrEqual(prompt.timestampSeconds, lastEnd)
            // Each check-in waits for the end of a spoken sentence, never mid-passage.
            XCTAssertTrue(segments.contains { abs($0.end - prompt.timestampSeconds) < 0.01 }, prompt.question)
            XCTAssertFalse(prompt.expectedAnswer.isEmpty)
            previous = prompt.timestampSeconds
        }
    }

    func testSampleEpisodeCanBeAddedAndReopenedFromTheLibrary() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("agora-sample-\(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        temporaryFiles.append(directory)

        let store = EpisodeStore(storageDirectory: directory)
        await store.loadLibraryIfNeeded()
        XCTAssertFalse(store.selectEpisode(id: MockEpisodeProvider.sampleEpisodeID))
        try await store.saveEpisode(MockEpisodeProvider.sampleEpisode, makeActive: true)
        XCTAssertEqual(store.episode.id, MockEpisodeProvider.sampleEpisodeID)

        let reopened = EpisodeStore(storageDirectory: directory)
        await reopened.loadLibraryIfNeeded()
        XCTAssertEqual(reopened.episode.id, MockEpisodeProvider.sampleEpisodeID)
        XCTAssertEqual(reopened.savedEpisodes.filter { $0.id == MockEpisodeProvider.sampleEpisodeID }.count, 1)
        XCTAssertEqual(reopened.episode.prompts.count, MockEpisodeProvider.sampleEpisode.prompts.count)
        XCTAssertTrue(reopened.selectEpisode(id: MockEpisodeProvider.sampleEpisodeID))
    }

}

/// Answers every web request inside the test, so nothing reaches OpenRouter or The Agora.
private final class StubWeb: URLProtocol {
    struct Reply {
        let status: Int
        let body: String
        var type = "application/json"
    }

    nonisolated(unsafe) static var answer: (URLRequest, [String: Any]) -> Reply = { _, _ in Reply(status: 500, body: "{}") }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        // A session made while the stub was on keeps it, so it plays the silent server too.
        if request.url?.lastPathComponent == "never.mp3" { return }
        var data = request.httpBody ?? Data()
        if let stream = request.httpBodyStream {
            stream.open()
            var buffer = [UInt8](repeating: 0, count: 65_536)
            while case let count = stream.read(&buffer, maxLength: buffer.count), count > 0 { data.append(contentsOf: buffer[0..<count]) }
            stream.close()
        }
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        let reply = Self.answer(request, json)
        let response = HTTPURLResponse(url: request.url!, statusCode: reply.status, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": reply.type])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(reply.body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

private extension URLSessionConfiguration {
    @objc var agoraStubbedProtocolClasses: [AnyClass]? { [StubWeb.self] }
}

/// The app once declared free credits "used up" with most of them left, because
/// OpenRouter refuses any request whose highest possible cost is over the balance.
@MainActor
final class FreeCreditsTests: XCTestCase {
    private var models: [String] = []
    private var keys: [String] = []
    private var claims = 0

    override class func setUp() {
        super.setUp()
        URLProtocol.registerClass(StubWeb.self)
        swapSessionProtocols()
    }

    /// Without this, the stub would keep answering the web requests of later tests.
    override class func tearDown() {
        swapSessionProtocols()
        URLProtocol.unregisterClass(StubWeb.self)
        super.tearDown()
    }

    /// Sessions copy their protocols when created, so every new one gets the stub.
    /// Calling this again puts the originals back.
    private class func swapSessionProtocols() {
        let type: AnyClass = object_getClass(URLSessionConfiguration.default)!
        let original = class_getInstanceMethod(type, #selector(getter: URLSessionConfiguration.protocolClasses))!
        let stubbed = class_getInstanceMethod(URLSessionConfiguration.self, #selector(getter: URLSessionConfiguration.agoraStubbedProtocolClasses))!
        method_exchangeImplementations(original, stubbed)
    }

    private static let tooLarge = #"{"error":{"code":402,"message":"More than your credits","metadata":{"reason":"weight_exceeds_budget","limit_source":"openrouter_credits"}}}"#
    private static let summary = "data: {\"choices\":[{\"delta\":{\"content\":\"{\\\"summary\\\":\\\"Ready\\\"}\"},\"finish_reason\":\"stop\"}]}\n\ndata: [DONE]\n\n"

    /// `remaining` is what the first key has left; `renewed` is the answer to a second claim.
    private func connect(remaining: Double, accepts: @escaping (_ model: String, _ key: String) -> Bool, renewed: StubWeb.Reply) async throws -> AIAccountStore {
        models = []; keys = []; claims = 0
        for name in ["TheAgoraLA.AI.PowerLevel", "TheAgoraLA.FreeCredits.UsedUp.v2"] { UserDefaults.standard.removeObject(forKey: name) }
        StubWeb.answer = { [unowned self] request, body in
            let path = request.url?.path ?? ""
            let key = (request.value(forHTTPHeaderField: "Authorization") ?? "").replacingOccurrences(of: "Bearer ", with: "")
            if path.hasSuffix("/v1/claim") {
                self.claims += 1
                return self.claims == 1 ? .init(status: 201, body: #"{"key":"sk-or-v1-first","allowanceUSD":2,"remainingUSD":2}"#) : renewed
            }
            if path.hasSuffix("/api/v1/key") { return .init(status: 200, body: #"{"data":{"limit":2,"limit_remaining":\#(remaining)}}"#) }
            // The app hosting the tests loads artwork meanwhile; only AI requests count.
            guard path.hasSuffix("/chat/completions") else { return .init(status: 404, body: "{}") }
            let model = body["model"] as? String ?? ""
            self.models.append(model); self.keys.append(key)
            return accepts(model, key) ? .init(status: 200, body: Self.summary, type: "text/event-stream") : .init(status: 402, body: Self.tooLarge)
        }
        let account = AIAccountStore()
        account.allowsAIProcessing = true
        if account.isConnected { account.disconnect(); account.allowsAIProcessing = true }
        try await account.startFreeCredits()
        XCTAssertTrue(AIAccountStore.usesFreeCredits(), "The test key wasn't saved")
        return account
    }

    override func tearDown() async throws { AIAccountStore().disconnect() }

    func testARequestThatIsTooLargeKeepsTheCreditsAndUsesALighterAI() async throws {
        let account = try await connect(remaining: 1.7, accepts: { model, _ in model == AIModel.balanced }, renewed: .init(status: 500, body: "{}"))
        let summary = try await OpenRouterClient().summarize(transcript: "words")
        XCTAssertTrue(summary.contains("Ready"))
        XCTAssertEqual(models, [AIModel.strong, AIModel.balanced])
        XCTAssertNotNil(AIAccountStore.apiKey(), "The key must not be thrown away while credits are left")
        XCTAssertFalse(account.freeCreditsUsedUp)
        XCTAssertEqual(claims, 1)
    }

    func testARaisedAllowanceContinuesOnTheNewKey() async throws {
        _ = try await connect(remaining: 0, accepts: { _, key in key == "sk-or-v1-second" },
                              renewed: .init(status: 200, body: #"{"key":"sk-or-v1-second","allowanceUSD":5,"remainingUSD":3}"#))
        _ = try await OpenRouterClient().summarize(transcript: "words")
        XCTAssertEqual(keys, ["sk-or-v1-first", "sk-or-v1-second"])
        XCTAssertEqual(models, [AIModel.strong, AIModel.strong])
        XCTAssertEqual(AIAccountStore.apiKey(), "sk-or-v1-second")
    }

    func testSpentCreditsStillEnd() async throws {
        _ = try await connect(remaining: 0, accepts: { _, _ in false }, renewed: .init(status: 402, body: #"{"code":"free_credits_used","message":"Used"}"#))
        do {
            _ = try await OpenRouterClient().summarize(transcript: "words")
            XCTFail("A spent key can't finish")
        } catch OpenRouterClientError.freeCreditsUsedUp {}
        XCTAssertEqual(models, [AIModel.strong])
    }

    /// An episode saved without questions gets them on the same entry, from the
    /// transcript it already has, so nothing is transcribed or listed twice.
    func testASavedEpisodeWithoutQuestionsGetsThem() async throws {
        let topics = ["gravity bends starlight around massive galaxies", "octopus neurons think inside every single arm",
                      "medieval bakers taxed bread using wooden tallies", "volcanic ash cooled summers across northern Europe",
                      "Arctic terns migrate farther than other birds", "copper wiring slowly replaced telegraph semaphore towers",
                      "sourdough cultures inherit microbes from each kitchen", "chess grandmasters remember patterns rather than positions"]
        let filler = "and the hosts keep talking about their week while the music fades under them for a moment"
        let segments = (0..<84).map { index -> TimedTranscriptSegment in
            let text = index % 10 == 5 ? "Our guest explains that \(topics[index / 10 % 8]) according to the study." : "Part \(index) \(filler)."
            return TimedTranscriptSegment(start: Double(index * 10), end: Double(index * 10 + 9), text: text)
        }
        let transcript = TranscriptTiming.annotate(segments)
        let quotes = topics.map { "Our guest explains that \($0) according to the study" }

        _ = try await connect(remaining: 2, accepts: { _, _ in true }, renewed: .init(status: 500, body: "{}"))
        let claim = StubWeb.answer
        var transcriptions = 0
        StubWeb.answer = { request, body in
            if request.url?.path.contains("transcriptions") == true { transcriptions += 1; return .init(status: 500, body: "{}") }
            let schema = (body["response_format"] as? [String: Any])?["json_schema"] as? [String: Any]
            guard let name = schema?["name"] as? String else { return claim(request, body) }
            var output: [String: Any]
            if name.hasPrefix("episode_evidence_section") {
                let sent = ((body["messages"] as? [[String: Any]])?.last?["content"] as? String) ?? ""
                output = ["ideas": quotes.enumerated().filter { sent.contains($0.element) }.map { index, quote in
                    ["id": "i\(index)", "title": topics[index], "claim": quote, "expected_answer": quote, "evidence_quote": quote,
                     "start_seconds": index * 100 + 50, "end_seconds": index * 100 + 59, "importance_reason": "Central", "importance": 0.9] as [String: Any]
                }]
            } else {
                output = [
                    "summary": Array(repeating: "The guest explains several surprising discoveries in detail.", count: 14).joined(separator: " "),
                    "content_depth_score": 0.8, "recommended_prompt_count": 4,
                    "priorities": quotes.enumerated().map { ["id": "i\($0)", "title": topics[$0], "importance_reason": "Central", "evidence_quote": $1, "start_seconds": $0 * 100 + 50, "end_seconds": $0 * 100 + 59] as [String: Any] },
                    "prompts": quotes.enumerated().map { index, quote in
                        ["time": index * 100 + 60, "priority_id": "i\(index)", "question": "What does the guest say happens when \(topics[index])?",
                         "expected_answer": "The guest explains that \(topics[index]) according to the study.",
                         "scores": ["overall": 0.9, "importance_to_listener": 0.9, "episode_specificity": 0.9, "answer_alignment": 0.9, "grounding": 0.9],
                         "evidence": [["quote": quote, "start_seconds": index * 100 + 50, "end_seconds": index * 100 + 59]], "passes_quality_gates": true] as [String: Any]
                    },
                ]
            }
            let content = String(data: try! JSONSerialization.data(withJSONObject: output), encoding: .utf8)!
            let event = String(data: try! JSONSerialization.data(withJSONObject: ["choices": [["delta": ["content": content], "finish_reason": "stop"]]]), encoding: .utf8)!
            return .init(status: 200, body: "data: \(event)\n\ndata: [DONE]\n\n", type: "text/event-stream")
        }

        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("agora-questions-\(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = EpisodeStore(storageDirectory: directory)
        await store.loadLibraryIfNeeded()
        let feed = URL(string: "https://example.com/feed.xml")!
        let bare = Episode(id: UUID(), title: "No questions", audioURL: URL(string: "https://example.com/a.mp3")!, sourceURL: feed,
                           prompts: [], feedURL: feed, episodeGUID: "guid-1", transcript: transcript, summary: nil, durationSeconds: 840)
        try await store.saveEpisode(bare, makeActive: true)

        let backlog = PodcastBacklogStore.shared
        backlog.addQuestions(to: bare.id, episodeStore: store)
        for _ in 0..<200 where !(backlog.items.first { $0.episodeID == bare.id }.map { [.complete, .failed].contains($0.status) } ?? false) {
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        let item = try XCTUnwrap(backlog.items.first { $0.episodeID == bare.id })
        XCTAssertEqual(item.status, .complete, item.errorMessage ?? "")
        XCTAssertEqual(store.savedEpisodes.filter { $0.title == "No questions" }.count, 1)
        XCTAssertGreaterThanOrEqual(store.episode.prompts.count, 3, "The questions belong on the episode in the player")
        XCTAssertEqual(store.episode.id, bare.id)
        XCTAssertEqual(transcriptions, 0, "The saved transcript must be used")
        await backlog.remove(item.id)
    }

    /// Setting a podcast aside must never spend AI credits on it.
    func testAnArchivedPodcastIsNotPrepared() async throws {
        _ = try await connect(remaining: 2, accepts: { _, _ in true }, renewed: .init(status: 500, body: "{}"))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("agora-archived-\(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = EpisodeStore(storageDirectory: directory)
        await store.loadLibraryIfNeeded()
        let bare = Episode(id: UUID(), title: "Set aside", audioURL: URL(string: "https://example.com/aside.mp3")!, sourceURL: nil,
                           prompts: [], feedURL: nil, episodeGUID: nil, transcript: "words", summary: nil, durationSeconds: 840)
        try await store.saveEpisode(bare)

        let backlog = PodcastBacklogStore.shared
        let itemID = await backlog.queueQuestions(for: bare)
        store.archive(id: bare.id)
        await backlog.startAll(episodeStore: store, retryingFailures: false)
        XCTAssertEqual(backlog.item(with: itemID)?.status, .waiting)
        XCTAssertTrue(models.isEmpty, "An archived podcast used AI")
        await backlog.remove(itemID)
    }
}
