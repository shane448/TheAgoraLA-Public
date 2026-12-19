import Foundation
import Combine
import Speech
import AVFoundation

@MainActor
protocol SpeechRecognizing: AnyObject {
    var transcript: String { get }
    var transcriptPublisher: AnyPublisher<String, Never> { get }
    var updates: AnyPublisher<Void, Never> { get }
    var isRecording: Bool { get }
    var inputName: String { get }
    var inputLevel: Double { get }
    var hasDetectedVoice: Bool { get }
    var lastVoiceActivityDate: Date { get }
    var authorizationNeedsSettings: Bool { get }
    /// A short, listener-facing reason the last start failed, if any.
    var lastErrorMessage: String? { get }
    /// The longest single answer the recognizer can transcribe reliably.
    var maximumAnswerSeconds: Double { get }
    func requestAuthorization() async -> Bool
    /// Names and key terms from the question, so recognition spells them correctly.
    func setContextualHints(_ hints: [String])
    func startRecording() async -> Bool
    func finishRecording() async -> String
    func stopRecording()
}

extension SpeechRecognizing {
    var lastErrorMessage: String? { nil }
    var maximumAnswerSeconds: Double { 90 }
    func setContextualHints(_ hints: [String]) {}
}

@MainActor
final class SpeechRecognitionManager: ObservableObject, SpeechRecognizing {
    var transcriptPublisher: AnyPublisher<String, Never> { $transcript.eraseToAnyPublisher() }
    var updates: AnyPublisher<Void, Never> { objectWillChange.eraseToAnyPublisher() }
    func stopRecording() { stopRecording(restorePlaybackSession: true) }

    @Published private(set) var transcript: String = ""
    @Published private(set) var isRecording: Bool = false
    @Published private(set) var inputName: String = "Microphone"
    @Published private(set) var lastErrorMessage: String?
    @Published private(set) var inputLevel: Double = 0
    @Published private(set) var hasDetectedVoice = false
    private(set) var lastVoiceActivityDate = Date.distantPast

    /// A new engine per answer, so a route change between answers (iPhone mic, then car
    /// Bluetooth or AirPods) never installs a tap with a stale hardware format.
    private var audioEngine: AVAudioEngine?
    private var engineObserver: AnyCancellable?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?
    /// English answers are recognized in the listener's English locale when possible,
    /// otherwise in US English, so a French- or Spanish-language phone still
    /// transcribes English answers correctly.
    private let recognizer: SFSpeechRecognizer? = {
        if Locale.current.language.languageCode == .english,
           let local = SFSpeechRecognizer(locale: .current) {
            return local
        }
        return SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
    }()
    private var contextualHints: [String] = []
    private var hasInstalledInputTap = false
    private var recognitionSessionID = UUID()
    private var recordingStartID = UUID()
    private var finalizationContinuation: CheckedContinuation<String, Never>?
    private var finalizationTimeoutTask: Task<Void, Never>?

    /// On-device recognition is private, works offline and has no server time cap.
    /// Apple's server recognition stops after about a minute.
    var maximumAnswerSeconds: Double {
        recognizer?.supportsOnDeviceRecognition == true ? 90 : 55
    }

    var authorizationNeedsSettings: Bool {
        let speechStatus = SFSpeechRecognizer.authorizationStatus()
        return speechStatus == .denied
            || speechStatus == .restricted
            || Self.microphonePermission == .denied
    }

    func setContextualHints(_ hints: [String]) {
        contextualHints = Array(hints.prefix(100))
    }

    func requestAuthorization() async -> Bool {
        let speechAuthorized: Bool
        switch SFSpeechRecognizer.authorizationStatus() {
        case .authorized:
            speechAuthorized = true
        case .notDetermined:
            speechAuthorized = await withCheckedContinuation { continuation in
                SFSpeechRecognizer.requestAuthorization { status in
                    continuation.resume(returning: status == .authorized)
                }
            }
        default:
            speechAuthorized = false
        }

        guard speechAuthorized else { return false }
        switch Self.microphonePermission {
        case .granted:
            return true
        case .undetermined:
            return await Self.requestMicrophonePermission()
        case .denied:
            return false
        }
    }

    @discardableResult
    func startRecording() async -> Bool {
        guard !isRecording else { return true }
        let startID = UUID()
        recordingStartID = startID
        guard await requestAuthorization() else {
            lastErrorMessage = authorizationNeedsSettings
                ? "Allow Microphone and Speech Recognition for Agora in Settings to answer by voice."
                : nil
            return false
        }
        guard !Task.isCancelled, recordingStartID == startID else { return false }
        stopRecording(restorePlaybackSession: false)
        transcript = ""
        lastErrorMessage = nil
        inputLevel = 0
        hasDetectedVoice = false
        lastVoiceActivityDate = .distantPast

        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(
                .playAndRecord,
                mode: .measurement,
                options: [.defaultToSpeaker, .allowBluetoothHFP]
            )
            try session.setActive(true, options: [])
            // Let the system honor the listener's headset or selected microphone.
            try? session.setPreferredInput(nil)
            #if targetEnvironment(simulator)
            inputName = "Mac microphone"
            #else
            inputName = session.currentRoute.inputs.first?.portName
                ?? session.preferredInput?.portName
                ?? "Microphone"
            #endif

            let engine = AVAudioEngine()
            let node = engine.inputNode
            let hardwareFormat = node.inputFormat(forBus: 0)
            guard hardwareFormat.sampleRate > 0, hardwareFormat.channelCount > 0 else {
                throw SpeechRecognitionError.inputUnavailable
            }

            guard let recognizer, recognizer.isAvailable else {
                throw SpeechRecognitionError.recognizerUnavailable
            }
            let newRequest = SFSpeechAudioBufferRecognitionRequest()
            newRequest.shouldReportPartialResults = true
            newRequest.taskHint = .dictation
            newRequest.addsPunctuation = true
            newRequest.contextualStrings = contextualHints
            if recognizer.supportsOnDeviceRecognition {
                newRequest.requiresOnDeviceRecognition = true
            }
            request = newRequest

            let sessionID = UUID()
            recognitionSessionID = sessionID
            recognitionTask = recognizer.recognitionTask(with: newRequest) { [weak self] result, error in
                let text = result?.bestTranscription.formattedString
                let isFinal = result?.isFinal ?? false
                let failure = error?.localizedDescription
                Task { @MainActor [weak self] in
                    guard let self, self.recognitionSessionID == sessionID else { return }
                    if let text {
                        self.transcript = text
                    }
                    if isFinal || failure != nil {
                        if let failure, self.transcript.isEmpty {
                            self.lastErrorMessage = failure
                        }
                        self.recognitionDidFinish()
                    }
                }
            }
            guard recognitionTask != nil else {
                throw SpeechRecognitionError.recognizerUnavailable
            }

            // A nil format taps in the node's current hardware format, which avoids the
            // sample-rate mismatch crash when a Bluetooth headset is involved.
            node.installTap(onBus: 0, bufferSize: 2048, format: nil) { [weak self] buffer, _ in
                newRequest.append(buffer)
                let level = Self.normalizedInputLevel(for: buffer)
                Task { @MainActor [weak self] in
                    guard let self, self.recognitionSessionID == sessionID else { return }
                    self.recordInputLevel(level)
                }
            }
            hasInstalledInputTap = true
            audioEngine = engine

            // If the route changes mid-answer (AirPods connect, a car takes over), the
            // engine stops. Finish what was heard; the player submits it or asks again.
            engineObserver = NotificationCenter.default
                .publisher(for: .AVAudioEngineConfigurationChange, object: engine)
                .receive(on: DispatchQueue.main)
                .sink { [weak self] _ in
                    guard let self, self.isRecording, self.recognitionSessionID == sessionID else { return }
                    self.stopAudioCapture()
                    self.request?.endAudio()
                }

            try engine.start()
            isRecording = true
            return true
        } catch {
            lastErrorMessage = (error as? SpeechRecognitionError)?.errorDescription
                ?? "The microphone couldn't start. Try again in a moment."
            stopRecording()
            return false
        }
    }

    func finishRecording() async -> String {
        guard isRecording else { return transcript }

        stopAudioCapture()
        return await withCheckedContinuation { continuation in
            finalizationContinuation = continuation
            request?.endAudio()
            finalizationTimeoutTask?.cancel()
            finalizationTimeoutTask = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 1_200_000_000)
                guard !Task.isCancelled else { return }
                self?.completeFinalization()
            }
        }
    }

    func stopRecording(restorePlaybackSession: Bool) {
        recordingStartID = UUID()
        stopAudioCapture()
        recognitionSessionID = UUID()
        request?.endAudio()
        recognitionTask?.cancel()
        completeFinalization(restorePlaybackSession: restorePlaybackSession)
        clearRecognitionResources(restorePlaybackSession: restorePlaybackSession)
    }

    /// Publishes the level meter only for visible changes, and voice detection only
    /// when it flips, instead of on every audio buffer.
    private func recordInputLevel(_ level: Double) {
        if abs(level - inputLevel) >= 0.03 || (level == 0 && inputLevel != 0) {
            inputLevel = level
        }
        if level >= 0.2 {
            if !hasDetectedVoice { hasDetectedVoice = true }
            lastVoiceActivityDate = Date()
        }
    }

    private func stopAudioCapture() {
        engineObserver = nil
        if let audioEngine {
            if audioEngine.isRunning {
                audioEngine.stop()
            }
            if hasInstalledInputTap {
                audioEngine.inputNode.removeTap(onBus: 0)
            }
        }
        hasInstalledInputTap = false
        audioEngine = nil
        if isRecording { isRecording = false }
        if inputLevel != 0 { inputLevel = 0 }
    }

    private func recognitionDidFinish() {
        stopAudioCapture()
        completeFinalization()
        clearRecognitionResources()
    }

    private func completeFinalization(restorePlaybackSession: Bool = true) {
        finalizationTimeoutTask?.cancel()
        finalizationTimeoutTask = nil
        guard let continuation = finalizationContinuation else { return }
        finalizationContinuation = nil
        let finalTranscript = transcript
        clearRecognitionResources(restorePlaybackSession: restorePlaybackSession)
        continuation.resume(returning: finalTranscript)
    }

    private func clearRecognitionResources(restorePlaybackSession: Bool = true) {
        recognitionSessionID = UUID()
        recognitionTask?.cancel()
        recognitionTask = nil
        request = nil
        if restorePlaybackSession {
            restorePlaybackAudioSession()
        }
    }

    private func restorePlaybackAudioSession() {
        do {
            let session = AVAudioSession.sharedInstance()
            // Keep Agora as the active media owner so a paused car app is not invited to resume.
            // Spoken-audio mode matches the podcast player, so the route doesn't change again.
            try session.setCategory(.playback, mode: .spokenAudio, options: [])
            try session.setActive(true, options: [])
        } catch {}
    }

    private enum MicrophonePermission {
        case granted, denied, undetermined
    }

    private static var microphonePermission: MicrophonePermission {
        if #available(iOS 17.0, *) {
            switch AVAudioApplication.shared.recordPermission {
            case .granted: return .granted
            case .undetermined: return .undetermined
            case .denied: return .denied
            @unknown default: return .denied
            }
        } else {
            switch AVAudioSession.sharedInstance().recordPermission {
            case .granted: return .granted
            case .undetermined: return .undetermined
            case .denied: return .denied
            @unknown default: return .denied
            }
        }
    }

    private static func requestMicrophonePermission() async -> Bool {
        if #available(iOS 17.0, *) {
            return await AVAudioApplication.requestRecordPermission()
        } else {
            return await withCheckedContinuation { continuation in
                AVAudioSession.sharedInstance().requestRecordPermission { granted in
                    continuation.resume(returning: granted)
                }
            }
        }
    }

    private nonisolated static func normalizedInputLevel(for buffer: AVAudioPCMBuffer) -> Double {
        guard let channel = buffer.floatChannelData?.pointee else { return 0 }
        let frameCount = Int(buffer.frameLength)
        guard frameCount > 0 else { return 0 }

        var sum: Float = 0
        for index in 0..<frameCount {
            let sample = channel[index]
            sum += sample * sample
        }
        let rms = sqrt(sum / Float(frameCount))
        let decibels = 20 * log10(max(rms, 0.000_000_1))
        return min(max(Double((decibels + 55) / 45), 0), 1)
    }
}

private enum SpeechRecognitionError: LocalizedError {
    case inputUnavailable
    case recognizerUnavailable

    var errorDescription: String? {
        switch self {
        case .inputUnavailable:
            return "No microphone input is available. Check that a microphone is connected."
        case .recognizerUnavailable:
            return "Speech recognition isn't available right now. Check your connection, or type your answer."
        }
    }
}
