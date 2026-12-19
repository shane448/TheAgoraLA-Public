import AVFoundation
import Foundation
#if canImport(UIKit)
import UIKit
#endif

@MainActor
protocol PromptNarrating: AnyObject {
    func speak(
        text: String, persist: Bool, preferNatural: Bool, voice: AVSpeechSynthesisVoice?,
        status: @escaping (String) -> Void,
        completion: @escaping (Result<Void, Error>) -> Void
    )
    func stop()
}

/// Keeps the app running briefly in the background while it waits on the network
/// (a voice clip, a grade) with the podcast paused. iOS only keeps a background-audio
/// app alive while it is producing sound.
@MainActor
final class BackgroundActivityLease {
    #if canImport(UIKit)
    private var identifier: UIBackgroundTaskIdentifier = .invalid
    #endif

    init(name: String) {
        #if canImport(UIKit)
        identifier = UIApplication.shared.beginBackgroundTask(withName: name) { [weak self] in
            Task { @MainActor in self?.end() }
        }
        #endif
    }

    func end() {
        #if canImport(UIKit)
        guard identifier != .invalid else { return }
        UIApplication.shared.endBackgroundTask(identifier)
        identifier = .invalid
        #endif
    }
}

/// Owns one narration at a time. Cancellation, silence, and decoding errors are never success.
@MainActor
final class PromptNarrator: NSObject, PromptNarrating {
    /// Feedback can't be prepared ahead, so it waits this long for the natural voice
    /// before the device voice reads it instead.
    private static let unpreparedClipDeadline: UInt64 = 4_000_000_000

    private let synthesizer = AVSpeechSynthesizer()
    private var player: AVAudioPlayer?
    private var preparation: Task<Void, Never>?
    private var deadline: Task<Void, Never>?
    private var watchdog: Task<Void, Never>?
    private var backgroundLease: BackgroundActivityLease?
    private var utterance: AVSpeechUtterance?
    private var requestID: UUID?
    private var completion: ((Result<Void, Error>) -> Void)?

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    func speak(
        text: String, persist: Bool, preferNatural: Bool, voice: AVSpeechSynthesisVoice?,
        status: @escaping (String) -> Void,
        completion: @escaping (Result<Void, Error>) -> Void
    ) {
        stop()
        let id = UUID()
        requestID = id
        self.completion = completion
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            finish(.failure(NaturalNarrationError.invalidResponse))
            return
        }
        guard preferNatural else {
            startSpeech(text: text, voice: voice, id: id)
            return
        }
        status("Preparing natural voice...")
        backgroundLease = BackgroundActivityLease(name: "Prepare check-in narration")

        // In hands-free a plain device voice is better than silence, so any failure to
        // prepare the natural voice falls back to the best installed English voice.
        let readWithDeviceVoice = { [weak self] (message: String) in
            guard let self, self.requestID == id else { return }
            self.preparation?.cancel()
            self.preparation = nil
            self.deadline?.cancel()
            self.deadline = nil
            self.player?.delegate = nil
            self.player?.stop()
            self.player = nil
            status(message)
            self.startSpeech(text: text, voice: voice ?? AVSpeechSynthesisVoice(language: "en-US"), id: id)
        }

        if !persist {
            deadline = Task { [weak self] in
                try? await Task.sleep(nanoseconds: Self.unpreparedClipDeadline)
                guard !Task.isCancelled, let self, self.requestID == id, self.player == nil else { return }
                readWithDeviceVoice("Reading with the device voice.")
            }
        }

        preparation = Task { [weak self] in
            do {
                let apiKey = AIProcessingConsent.isAllowed() ? AIAccountStore.apiKey() : nil
                let data = try await NaturalNarrationService.shared.audio(for: text, apiKey: apiKey, persist: persist)
                try Task.checkCancellation()
                guard let self, self.requestID == id else { return }
                try self.configureSession()
                let clip: AVAudioPlayer
                do {
                    clip = try AVAudioPlayer(data: data)
                    guard clip.prepareToPlay() else { throw NaturalNarrationError.invalidAudio }
                } catch {
                    await NaturalNarrationService.shared.discardAudio(for: text)
                    throw NaturalNarrationError.invalidAudio
                }
                guard self.requestID == id, !Task.isCancelled else { return }
                clip.delegate = self
                self.player = clip
                guard clip.play() else { throw NaturalNarrationError.invalidAudio }
                self.preparation = nil
                self.deadline?.cancel()
                self.deadline = nil
                self.endBackgroundLease()
                status("Reading aloud...")
            } catch is CancellationError {
                // The caller owns the decision to retry or leave the check-in.
            } catch {
                guard let self, self.requestID == id else { return }
                readWithDeviceVoice("Natural voice unavailable. Reading with the device voice.")
            }
        }
    }

    func stop() {
        requestID = nil
        completion = nil
        preparation?.cancel()
        preparation = nil
        deadline?.cancel()
        deadline = nil
        watchdog?.cancel()
        watchdog = nil
        player?.delegate = nil
        player?.stop()
        player = nil
        utterance = nil
        synthesizer.stopSpeaking(at: .immediate)
        endBackgroundLease()
    }

    private func endBackgroundLease() {
        backgroundLease?.end()
        backgroundLease = nil
    }

    private func configureSession() throws {
        let session = AVAudioSession.sharedInstance()
        if session.category != .playback || session.mode != .spokenAudio {
            try session.setCategory(.playback, mode: .spokenAudio, options: [])
        }
        try session.setActive(true, options: [])
    }

    private func startSpeech(text: String, voice: AVSpeechSynthesisVoice?, id: UUID) {
        do { try configureSession() } catch {
            finish(.failure(error))
            return
        }
        let speech = AVSpeechUtterance(string: text)
        speech.voice = voice
        speech.rate = 0.47
        speech.preUtteranceDelay = 0.12
        speech.postUtteranceDelay = 0.22
        utterance = speech
        synthesizer.speak(speech)
        // The synthesizer is now producing audio, which keeps the app running.
        endBackgroundLease()
        watchdog = Task { [weak self] in
            var stoppedChecks = 0
            // If the engine never starts or loses its completion callback, keep the check-in held.
            // isSpeaking == false alone cannot prove the listener heard any feedback.
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 500_000_000)
                guard !Task.isCancelled, let self, self.requestID == id else { return }
                stoppedChecks = self.synthesizer.isSpeaking ? 0 : stoppedChecks + 1
                if stoppedChecks >= 3 {
                    self.finish(.failure(NaturalNarrationError.speechEngineFailed))
                    return
                }
            }
        }
    }

    private func finish(_ result: Result<Void, Error>) {
        let callback = completion
        stop()
        callback?(result)
    }

    fileprivate func utteranceDidEnd(_ identity: ObjectIdentifier, finished: Bool) {
        guard let utterance, ObjectIdentifier(utterance) == identity else { return }
        finish(finished ? .success(()) : .failure(NaturalNarrationError.speechEngineFailed))
    }

    fileprivate func clipDidEnd(_ identity: ObjectIdentifier, result: Result<Void, Error>) {
        guard let player, ObjectIdentifier(player) == identity else { return }
        finish(result)
    }
}

// Delegate callbacks compare object identities on the main actor rather than
// sending the AVFoundation objects across threads.
extension PromptNarrator: AVSpeechSynthesizerDelegate {
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        let identity = ObjectIdentifier(utterance)
        Task { @MainActor [weak self] in self?.utteranceDidEnd(identity, finished: true) }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        let identity = ObjectIdentifier(utterance)
        Task { @MainActor [weak self] in self?.utteranceDidEnd(identity, finished: false) }
    }
}

extension PromptNarrator: AVAudioPlayerDelegate {
    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        let identity = ObjectIdentifier(player)
        Task { @MainActor [weak self] in
            self?.clipDidEnd(identity, result: flag ? .success(()) : .failure(NaturalNarrationError.invalidAudio))
        }
    }

    nonisolated func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?) {
        let identity = ObjectIdentifier(player)
        Task { @MainActor [weak self] in
            self?.clipDidEnd(identity, result: .failure(NaturalNarrationError.invalidAudio))
        }
    }
}
