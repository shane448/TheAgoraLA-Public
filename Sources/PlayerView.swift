import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

struct PlayerView: View {
    @ObservedObject var viewModel: PlayerViewModel
    @EnvironmentObject private var pointsStore: PointsStore
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    @State private var showHandsFreePermissionAlert = false

    var body: some View {
        VStack(spacing: 16) {
            AgoraCard {
                VStack(spacing: 16) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Now Playing")
                            .font(AgoraTheme.tagFont)
                            .foregroundStyle(AgoraTheme.inkMuted)

                        Text(viewModel.episode.title)
                            .font(AgoraTheme.cardValueFont)
                            .foregroundStyle(AgoraTheme.ink)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityElement(children: .combine)

                    // Observes the player clock on its own, so position updates redraw
                    // only the slider, times and check-in chips.
                    PlaybackProgressSection(
                        audio: viewModel.audioManager,
                        viewModel: viewModel,
                        tint: playerAccent
                    )

                    HStack(spacing: 16) {
                        Button {
                            viewModel.skip(by: -15)
                        } label: {
                            Image(systemName: "gobackward.15")
                                .font(.system(size: 18, weight: .semibold))
                                .frame(width: 48, height: 48)
                                .background(
                                    Circle().fill(AgoraTheme.cardSurface)
                                )
                                .foregroundStyle(AgoraTheme.ink)
                                .overlay(
                                    Circle().strokeBorder(AgoraTheme.ink.opacity(0.12), lineWidth: 1)
                                )
                        }
                        .accessibilityLabel("Skip back 15 seconds")

                        Button {
                            viewModel.togglePlay()
                        } label: {
                            Image(systemName: viewModel.isPlaying ? "pause.fill" : "play.fill")
                                .font(.system(size: 18, weight: .semibold))
                                .frame(width: 56, height: 56)
                                .background(
                                    Circle().fill(playerAccentGradient)
                                )
                                .foregroundStyle(AgoraTheme.inkOnAccent)
                                .shadow(color: AgoraTheme.shadow, radius: 8, x: 0, y: 4)
                        }
                        .disabled(viewModel.showPrompt)
                        .opacity(viewModel.showPrompt ? 0.5 : 1)
                        .accessibilityLabel(viewModel.isPlaying ? "Pause podcast" : "Play podcast")
                        .accessibilityHint(viewModel.showPrompt ? "Use Continue in the check-in to resume the podcast." : "")

                        Button {
                            viewModel.skip(by: 15)
                        } label: {
                            Image(systemName: "goforward.15")
                                .font(.system(size: 18, weight: .semibold))
                                .frame(width: 48, height: 48)
                                .background(
                                    Circle().fill(AgoraTheme.cardSurface)
                                )
                                .foregroundStyle(AgoraTheme.ink)
                                .overlay(
                                    Circle().strokeBorder(AgoraTheme.ink.opacity(0.12), lineWidth: 1)
                                )
                        }
                        .accessibilityLabel("Skip forward 15 seconds")
                    }

                    Divider()

                    HStack(spacing: 12) {
                        Image(systemName: "waveform.and.mic")
                            .font(.system(size: 22, weight: .semibold))
                            .foregroundStyle(playerAccent)
                            .frame(width: 30)
                            .accessibilityHidden(true)

                        Text("Complete Hands-Free")
                            .font(AgoraTheme.bodyFont)
                            .foregroundStyle(AgoraTheme.ink)
                        Spacer(minLength: 8)

                        Toggle(
                            "Complete Hands-Free",
                            isOn: Binding(
                                get: { viewModel.drivingModeEnabled },
                                set: { viewModel.setHandsFreeMode($0) }
                            )
                        )
                        .labelsHidden()
                        .toggleStyle(SwitchToggleStyle(tint: playerAccent))
                        .accessibilityLabel("Complete Hands-Free")
                    }

                    Divider()
                    EpisodeDownloadControl(episode: viewModel.episode)
                }
            }
            .animation(.easeInOut(duration: 0.4), value: viewModel.drivingModeEnabled)
            .padding(.horizontal, 16)

            if viewModel.showPrompt, let prompt = viewModel.activePrompt {
                InteractivePromptView(
                    prompt: prompt,
                    viewModel: viewModel,
                    pointsStore: pointsStore
                )
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            if !viewModel.queuedPrompts.isEmpty {
                promptQueue
            }
        }
        .animation(.easeInOut(duration: 0.3), value: viewModel.showPrompt)
        .task {
            viewModel.bind(pointsStore: pointsStore)
        }
        .onValueChange(of: scenePhase) { phase in
            switch phase {
            case .active:
                viewModel.appDidBecomeActive()
            case .inactive, .background:
                viewModel.appDidEnterBackground()
            @unknown default:
                break
            }
        }
        .onValueChange(of: viewModel.handsFreeNeedsSettings) { needsSettings in
            showHandsFreePermissionAlert = needsSettings
        }
        .alert("Hands-Free Needs Permission", isPresented: $showHandsFreePermissionAlert) {
            #if canImport(UIKit)
            Button("Open Settings") {
                guard let settingsURL = URL(string: UIApplication.openSettingsURLString) else { return }
                openURL(settingsURL)
            }
            #endif
            Button("Not Now", role: .cancel) {}
        } message: {
            Text("Allow Microphone and Speech Recognition access to use Complete Hands-Free.")
        }
    }

    private var promptQueue: some View {
        AgoraCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text(viewModel.showPrompt ? "Earlier Check-Ins" : "Your Check-Ins")
                        .font(AgoraTheme.cardTitleFont)
                        .foregroundStyle(AgoraTheme.ink)
                        .accessibilityAddTraits(.isHeader)
                    Spacer()
                    AgoraTag(text: "\(viewModel.queuedPrompts.count)")
                        .accessibilityLabel("\(viewModel.queuedPrompts.count) check-ins")
                }

                ForEach(Array(viewModel.queuedPrompts.enumerated()), id: \.element.id) { index, prompt in
                    Button {
                        viewModel.presentPrompt(prompt)
                    } label: {
                        HStack(alignment: .top, spacing: 12) {
                            Image(systemName: viewModel.response(for: prompt)?.score == nil
                                  ? "questionmark.circle"
                                  : "checkmark.circle.fill")
                                .font(.system(size: 20, weight: .semibold))
                                .foregroundStyle(playerAccent)
                                .accessibilityHidden(true)

                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 6) {
                                    Text(index == 0 && !viewModel.showPrompt ? "Most Recent" : "Previous Prompt")
                                        .font(AgoraTheme.tagFont)
                                        .foregroundStyle(AgoraTheme.inkMuted)

                                    Text(PlaybackTimeFormat.clock(viewModel.checkInTime(for: prompt)))
                                        .font(AgoraTheme.tagFont)
                                        .monospacedDigit()
                                        .foregroundStyle(AgoraTheme.inkMuted)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(Capsule().fill(AgoraTheme.tagBackground))
                                        .accessibilityLabel("Asked at \(PlaybackTimeFormat.spoken(viewModel.checkInTime(for: prompt)))")
                                }
                                Text(prompt.question)
                                    .font(AgoraTheme.bodyFont)
                                    .foregroundStyle(AgoraTheme.ink)
                                    .lineLimit(2)
                                    .multilineTextAlignment(.leading)

                                if let response = viewModel.response(for: prompt) {
                                    Text(response.score.map { "Score \($0)/100 · Tap to review or revise" }
                                         ?? "Draft saved · Tap to continue")
                                        .font(AgoraTheme.footnoteFont)
                                        .foregroundStyle(AgoraTheme.inkMuted)
                                } else {
                                    Text("Tap to answer")
                                        .font(AgoraTheme.footnoteFont)
                                        .foregroundStyle(AgoraTheme.inkMuted)
                                }
                            }

                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(AgoraTheme.inkMuted)
                                .accessibilityHidden(true)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityElement(children: .combine)

                    if index < viewModel.queuedPrompts.count - 1 {
                        Divider()
                    }
                }
            }
        }
        .padding(.horizontal, 16)
    }

    /// Complete Hands-Free repaints the Now Playing controls; the rest of the
    /// app keeps the fixed brand accent.
    private var playerAccent: Color {
        viewModel.drivingModeEnabled ? AgoraTheme.handsFreeAccent : AgoraTheme.accent
    }

    private var playerAccentGradient: LinearGradient {
        viewModel.drivingModeEnabled ? AgoraTheme.handsFreeAccentGradient : AgoraTheme.accentGradient
    }
}

/// Only complete, durable files earn the offline label. An interrupted transfer
/// remains retryable and never masquerades as a downloaded episode.
private struct EpisodeDownloadControl: View {
    let episode: Episode
    @ObservedObject private var downloads = EpisodeDownloads.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            switch downloads.status(for: episode) {
            case .downloaded:
                HStack {
                    Label("Downloaded · Ready Offline", systemImage: "checkmark.circle.fill")
                        .font(AgoraTheme.footnoteFont)
                        .foregroundStyle(AgoraTheme.accentText)
                    Spacer()
                    Menu {
                        Button("Remove Download", role: .destructive) { downloads.removeDownload(for: episode.id) }
                    } label: {
                        Image(systemName: "ellipsis.circle").frame(width: 44, height: 44)
                    }
                    .accessibilityLabel("Download options")
                }
            case .downloading(let progress):
                HStack {
                    Text(progress.map { "Downloading \(Int($0 * 100))%" } ?? "Downloading Episode…")
                        .font(AgoraTheme.footnoteFont)
                    Spacer()
                    Button("Cancel") { downloads.cancelDownload(for: episode.id) }
                        .font(AgoraTheme.buttonFont)
                        .agoraMinimumTapTarget()
                }
                ProgressView(value: progress)
                Text("Keep Agora open until the download finishes.")
                    .font(AgoraTheme.footnoteFont)
                    .foregroundStyle(AgoraTheme.inkMuted)
            case .notDownloaded:
                downloadButton("Download Full Episode")
                Text("Save the audio on this device to listen without internet.")
                    .font(AgoraTheme.footnoteFont)
                    .foregroundStyle(AgoraTheme.inkMuted)
            case .failed(let message):
                Text(message)
                    .font(AgoraTheme.footnoteFont)
                    .foregroundStyle(AgoraTheme.inkMuted)
                    .fixedSize(horizontal: false, vertical: true)
                downloadButton("Retry Download")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func downloadButton(_ title: String) -> some View {
        Button { downloads.startDownload(episode) } label: {
            Label(title, systemImage: "arrow.down.circle")
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(AgoraOutlineButtonStyle())
    }
}

/// Times as listeners expect them: "4:05", "1:02:09", and full words for VoiceOver.
enum PlaybackTimeFormat {
    static func clock(_ seconds: Double) -> String {
        let total = seconds.isFinite ? max(Int(seconds), 0) : 0
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let remainder = total % 60
        return hours > 0
            ? String(format: "%d:%02d:%02d", hours, minutes, remainder)
            : String(format: "%d:%02d", minutes, remainder)
    }

    static func spoken(_ seconds: Double) -> String {
        let total = seconds.isFinite ? max(Int(seconds), 0) : 0
        let formatter = DateComponentsFormatter()
        formatter.unitsStyle = .full
        formatter.allowedUnits = total >= 3600 ? [.hour, .minute, .second] : [.minute, .second]
        formatter.zeroFormattingBehavior = .dropLeading
        return formatter.string(from: TimeInterval(total)) ?? clock(seconds)
    }
}

/// The parts of the player that move with the clock. Only this view observes the
/// position, so the rest of the screen stays still during playback.
private struct PlaybackProgressSection: View {
    @ObservedObject var audio: AudioPlayerManager
    let viewModel: PlayerViewModel
    let tint: Color
    @State private var scrubPosition = 0.0
    @State private var isScrubbing = false
    @State private var isLoadingSlowly = false

    var body: some View {
        VStack(spacing: 10) {
            PodcastProgressSlider(
                tintColor: tint,
                value: Binding(
                    get: { isScrubbing ? scrubPosition : audio.currentTime },
                    set: { scrubPosition = $0 }
                ),
                range: 0...max(audio.duration, 1),
                accessibilityValue: "\(PlaybackTimeFormat.spoken(displayedTime)) of \(PlaybackTimeFormat.spoken(audio.duration))",
                onEditingChanged: { editing in
                    if editing {
                        scrubPosition = audio.currentTime
                        isScrubbing = true
                    } else {
                        viewModel.seek(to: scrubPosition)
                        isScrubbing = false
                    }
                },
                onAccessibilityStep: { direction in
                    viewModel.skip(by: direction > 0 ? 15 : -15)
                }
            )
            .frame(height: 32)

            HStack {
                Text(PlaybackTimeFormat.clock(displayedTime))
                    .layoutPriority(1)
                    .accessibilityHidden(true)
                Spacer(minLength: 8)
                // Every start buffers for a moment. A line of its own would push the
                // controls down and back up, so a longer wait is noted in this row instead.
                if isLoadingSlowly, audio.playbackError == nil {
                    Text("Loading audio\u{2026}")
                        .minimumScaleFactor(0.5)
                    Spacer(minLength: 8)
                }
                Text("-" + PlaybackTimeFormat.clock(max(audio.duration - displayedTime, 0)))
                    .layoutPriority(1)
                    .accessibilityHidden(true)
            }
            .lineLimit(1)
            .font(AgoraTheme.tagFont)
            .monospacedDigit()
            .foregroundStyle(AgoraTheme.inkMuted)
            .padding(.top, -6)
            .task(id: audio.isBuffering) {
                if audio.isBuffering {
                    try? await Task.sleep(nanoseconds: 700_000_000)
                    guard !Task.isCancelled else { return }
                }
                isLoadingSlowly = audio.isBuffering
            }

            if let playbackError = audio.playbackError {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Label(playbackError, systemImage: "exclamationmark.triangle.fill")
                        .font(AgoraTheme.footnoteFont)
                        .foregroundStyle(AgoraTheme.destructive)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Button("Retry") {
                        viewModel.retryPlayback()
                    }
                    .font(AgoraTheme.buttonFont)
                    .foregroundStyle(AgoraTheme.accentText)
                    .agoraMinimumTapTarget()
                    .accessibilityHint("Reconnects to the episode audio at your place")
                }
            }

            if !scheduledCheckIns.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(scheduledCheckIns, id: \.prompt.id) { checkIn in
                            let hasPassed = audio.currentTime >= checkIn.time
                            Text(PlaybackTimeFormat.clock(checkIn.time))
                                .font(AgoraTheme.tagFont)
                                .monospacedDigit()
                                .foregroundStyle(hasPassed ? AgoraTheme.inkOnAccent : AgoraTheme.inkMuted)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 4)
                                .background(Capsule().fill(hasPassed ? tint : AgoraTheme.tagBackground))
                                .accessibilityLabel("Check-in at \(PlaybackTimeFormat.spoken(checkIn.time))\(hasPassed ? ", passed" : "")")
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Check-in times")
            }
        }
    }

    private var displayedTime: Double {
        isScrubbing ? scrubPosition : audio.currentTime
    }

    /// Each chip shows when its check-in will actually pause the podcast, which can be
    /// later than the question's timestamp once the supporting passage is aligned.
    private var scheduledCheckIns: [(prompt: Prompt, time: Double)] {
        viewModel.episode.prompts
            .filter { $0.timestampSeconds.isFinite }
            .map { (prompt: $0, time: viewModel.checkInTime(for: $0)) }
            .sorted { $0.time < $1.time }
    }
}

#if canImport(UIKit)
private struct PodcastProgressSlider: UIViewRepresentable {
    let tintColor: Color
    @Binding var value: Double
    let range: ClosedRange<Double>
    let accessibilityValue: String
    let onEditingChanged: (Bool) -> Void
    let onAccessibilityStep: (Int) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(value: $value, onEditingChanged: onEditingChanged)
    }

    func makeUIView(context: Context) -> PodcastUISlider {
        let slider = PodcastUISlider(frame: .zero)
        slider.isContinuous = true
        slider.minimumTrackTintColor = UIColor(tintColor)
        slider.maximumTrackTintColor = UIColor(AgoraTheme.progressTrack)
        slider.thumbTintColor = .white
        slider.accessibilityLabel = "Episode position"
        slider.accessibilityHint = "Swipe up or down to skip 15 seconds."
        slider.addTarget(context.coordinator, action: #selector(Coordinator.editingBegan(_:)), for: .touchDown)
        slider.addTarget(context.coordinator, action: #selector(Coordinator.valueChanged(_:)), for: .valueChanged)
        slider.addTarget(
            context.coordinator,
            action: #selector(Coordinator.editingEnded(_:)),
            for: [.touchUpInside, .touchUpOutside, .touchCancel]
        )
        context.coordinator.lastTint = tintColor
        return slider
    }

    func updateUIView(_ slider: PodcastUISlider, context: Context) {
        context.coordinator.value = $value
        context.coordinator.onEditingChanged = onEditingChanged
        slider.onAccessibilityStep = onAccessibilityStep
        slider.accessibilityValue = accessibilityValue
        slider.minimumValue = Float(range.lowerBound)
        slider.maximumValue = Float(range.upperBound)
        // Animate only a real color change (hands-free on or off), not every redraw.
        if context.coordinator.lastTint != tintColor {
            context.coordinator.lastTint = tintColor
            UIView.animate(withDuration: 0.4) {
                slider.minimumTrackTintColor = UIColor(tintColor)
            }
        }
        if !slider.isTracking {
            slider.setValue(Float(min(max(value, range.lowerBound), range.upperBound)), animated: false)
        }
    }

    @MainActor
    final class Coordinator: NSObject {
        var value: Binding<Double>
        var onEditingChanged: (Bool) -> Void
        var lastTint: Color?

        init(value: Binding<Double>, onEditingChanged: @escaping (Bool) -> Void) {
            self.value = value
            self.onEditingChanged = onEditingChanged
        }

        @objc func editingBegan(_ slider: UISlider) {
            onEditingChanged(true)
        }

        @objc func valueChanged(_ slider: UISlider) {
            value.wrappedValue = Double(slider.value)
        }

        @objc func editingEnded(_ slider: UISlider) {
            value.wrappedValue = Double(slider.value)
            onEditingChanged(false)
        }
    }
}

private final class PodcastUISlider: UISlider {
    /// VoiceOver's adjust gesture never sends touch-up, so it skips by 15 seconds
    /// directly instead of moving the thumb by a tenth of the episode.
    var onAccessibilityStep: ((Int) -> Void)?

    override func trackRect(forBounds bounds: CGRect) -> CGRect {
        let defaultRect = super.trackRect(forBounds: bounds)
        return CGRect(x: defaultRect.minX, y: bounds.midY - 2, width: defaultRect.width, height: 4)
    }

    override func accessibilityIncrement() {
        onAccessibilityStep?(1)
    }

    override func accessibilityDecrement() {
        onAccessibilityStep?(-1)
    }
}
#endif

struct PlaybackSettingsView: View {
    @ObservedObject var viewModel: PlayerViewModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @EnvironmentObject private var aiAccount: AIAccountStore
    @EnvironmentObject private var updates: AppUpdates
    @State private var showAIAccount = false

    var body: some View {
        NavigationStack {
            ZStack {
                AgoraBackgroundView()

                ScrollView(showsIndicators: false) {
                    VStack(spacing: 16) {
                        aiAccountSettings
                        interactiveSettings
                        handsFreeSettings
                        updateSettings
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 20)
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .fontWeight(.semibold)
                }
            }
        }
        .tint(AgoraTheme.accentText)
    }

    private var aiAccountSettings: some View {
        AgoraCard {
            Button {
                showAIAccount = true
            } label: {
                HStack {
                    Text("AI Account")
                        .font(AgoraTheme.cardTitleFont)
                        .foregroundStyle(AgoraTheme.ink)
                    Spacer()
                    Text(aiAccountStatus)
                        .font(AgoraTheme.footnoteFont)
                        .foregroundStyle(AgoraTheme.inkMuted)
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.bold))
                        .foregroundStyle(AgoraTheme.inkMuted)
                        .accessibilityHidden(true)
                }
                .agoraMinimumTapTarget()
            }
            .buttonStyle(.plain)
        }
        .sheet(isPresented: $showAIAccount) {
            AIAccountView()
                .environmentObject(aiAccount)
        }
    }

    private var updateSettings: some View {
        AgoraCard {
            VStack(alignment: .leading, spacing: 10) {
                Text("App Updates")
                    .font(AgoraTheme.cardTitleFont)
                    .foregroundStyle(AgoraTheme.ink)

                Text("Get a notification when a new version is on the App Store.")
                    .font(AgoraTheme.footnoteFont)
                    .foregroundStyle(AgoraTheme.inkMuted)

                Toggle(
                    "Notify Me About New Versions",
                    isOn: Binding(
                        get: { updates.sendsNotifications },
                        set: { isOn in Task { await updates.setWantsNotifications(isOn) } }
                    )
                )
                .font(AgoraTheme.bodyFont)
                .foregroundStyle(AgoraTheme.ink)
                .toggleStyle(SwitchToggleStyle(tint: AgoraTheme.accentText))

                if updates.permission == .denied {
                    Button("Allow Notifications in Settings") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                    }
                    .font(AgoraTheme.buttonFont)
                    .foregroundStyle(AgoraTheme.accentText)
                    .agoraMinimumTapTarget()
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var aiAccountStatus: String {
        if aiAccount.isUsingFreeCredits || aiAccount.canStartFreeCredits { return "Free credits" }
        return aiAccount.isConnected ? "Connected" : "Not connected"
    }

    private var interactiveSettings: some View {
        AgoraCard {
            VStack(alignment: .leading, spacing: 10) {
                Text("Interactive Prompts")
                    .font(AgoraTheme.cardTitleFont)
                    .foregroundStyle(AgoraTheme.ink)

                Text("Pause at the best moments in the episode for AI-guided reflection.")
                    .font(AgoraTheme.footnoteFont)
                    .foregroundStyle(AgoraTheme.inkMuted)

                Toggle(
                    "Enable Interactive Prompts",
                    isOn: Binding(
                        get: { viewModel.interactiveModeEnabled },
                        set: { viewModel.setInteractiveMode($0) }
                    )
                )
                .font(AgoraTheme.bodyFont)
                .foregroundStyle(AgoraTheme.ink)
                .toggleStyle(SwitchToggleStyle(tint: AgoraTheme.accentText))

                if viewModel.interactiveModeEnabled {
                    Divider()
                    feedbackDetailControl
                    Divider()
                    answerAnalysisControl
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var feedbackDetailControl: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Feedback After Each Answer")
                .font(AgoraTheme.cardTitleFont)
                .foregroundStyle(AgoraTheme.ink)

            Text(feedbackDetailDescription)
                .font(AgoraTheme.footnoteFont)
                .foregroundStyle(AgoraTheme.inkMuted)

            Slider(
                value: Binding(
                    get: { Double(viewModel.feedbackDetailLevel.rawValue) },
                    set: { newValue in
                        viewModel.feedbackDetailLevel = FeedbackDetailLevel(rawValue: Int(newValue.rounded())) ?? .full
                    }
                ),
                in: 0...2,
                step: 1
            )
            .tint(AgoraTheme.accentText)
            .accessibilityLabel("Feedback detail")
            .accessibilityValue(feedbackDetailAccessibilityValue)

            HStack {
                Text("Little")
                Spacer()
                Text("Balanced")
                Spacer()
                Text("A Lot")
            }
            .font(AgoraTheme.tagFont)
            .foregroundStyle(AgoraTheme.inkMuted)
        }
    }

    private var answerAnalysisControl: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Analysis Of Your Answers")
                .font(AgoraTheme.cardTitleFont)
                .foregroundStyle(AgoraTheme.ink)

            Text(answerAnalysisDescription)
                .font(AgoraTheme.footnoteFont)
                .foregroundStyle(AgoraTheme.inkMuted)

            Slider(
                value: Binding(
                    get: { Double(viewModel.answerAnalysisDepth.rawValue) },
                    set: { newValue in
                        viewModel.answerAnalysisDepth = AnswerAnalysisDepth(rawValue: Int(newValue.rounded())) ?? .deepest
                    }
                ),
                in: 0...2,
                step: 1
            )
            .tint(AgoraTheme.accentText)
            .accessibilityLabel("Answer analysis depth")
            .accessibilityValue(answerAnalysisAccessibilityValue)

            HStack {
                Text("Faster")
                Spacer()
                Text("Thorough")
                Spacer()
                Text("Deepest")
            }
            .font(AgoraTheme.tagFont)
            .foregroundStyle(AgoraTheme.inkMuted)
        }
    }

    private var handsFreeSettings: some View {
        AgoraCard {
            VStack(alignment: .leading, spacing: 12) {
                Text("Complete Hands-Free")
                    .font(AgoraTheme.cardTitleFont)
                    .foregroundStyle(AgoraTheme.ink)

                Text("Prompts are read aloud. Speak your answer, then hear your score and corrections automatically. Turn this on from the player screen.")
                    .font(AgoraTheme.footnoteFont)
                    .foregroundStyle(AgoraTheme.inkMuted)

                Text("Say \"Repeat the question,\" \"Start over,\" or \"Skip this question\" at any time.")
                    .font(AgoraTheme.footnoteFont)
                    .foregroundStyle(AgoraTheme.inkMuted)

                Divider()

                narrationSettings

                #if targetEnvironment(simulator)
                Text("Testing on Mac: in Simulator, choose I/O > Audio Input > Mac microphone.")
                    .font(AgoraTheme.footnoteFont)
                    .foregroundStyle(AgoraTheme.accentText)
                #endif

                if !viewModel.drivingStatusText.isEmpty {
                    Text(viewModel.drivingStatusText)
                        .font(AgoraTheme.footnoteFont)
                        .foregroundStyle(viewModel.drivingModeEnabled ? AgoraTheme.accentText : AgoraTheme.destructive)
                }

                if viewModel.handsFreeNeedsSettings {
                    #if canImport(UIKit)
                    Button("Open Privacy Settings") {
                        guard let settingsURL = URL(string: UIApplication.openSettingsURLString) else { return }
                        openURL(settingsURL)
                    }
                    .buttonStyle(AgoraOutlineButtonStyle())
                    .accessibilityHint("Opens microphone and speech permissions for Agora Interactive Podcast")
                    #endif
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private var narrationSettings: some View {
        if let selectedVoice = selectedNarrationVoice {
            VStack(alignment: .leading, spacing: 8) {
                Text("Narrator")
                    .font(AgoraTheme.footnoteFont.weight(.bold))
                    .foregroundStyle(AgoraTheme.ink)

                Menu {
                    ForEach(viewModel.narrationVoiceOptions) { option in
                        Button {
                            viewModel.selectedNarrationVoiceID = option.id
                        } label: {
                            if option.id == viewModel.selectedNarrationVoiceID {
                                Label(option.name, systemImage: "checkmark")
                            } else {
                                Text(option.name)
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 10) {
                        Text(selectedVoice.name)
                            .font(AgoraTheme.bodyFont.weight(.semibold))
                            .foregroundStyle(AgoraTheme.ink)
                            .lineLimit(1)
                        Spacer(minLength: 8)
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(AgoraTheme.accentText)
                            .accessibilityHidden(true)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(Color.white.opacity(0.68))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(AgoraTheme.ink.opacity(0.12), lineWidth: 1)
                    )
                }
                .accessibilityLabel("Narrator voice")
                .accessibilityValue(selectedVoice.name)

                Text(selectedVoice.detail)
                    .font(AgoraTheme.footnoteFont)
                    .foregroundStyle(AgoraTheme.inkMuted)

                HStack(spacing: 16) {
                    Button {
                        viewModel.previewNarrationVoice()
                    } label: {
                        Label("Preview Voice", systemImage: "speaker.wave.2.fill")
                    }
                    .disabled(viewModel.drivingPromptState != .idle)
                    .agoraMinimumTapTarget()

                    if viewModel.selectedNarrationVoiceID != NarrationVoiceOption.automaticID {
                        Button("Use Natural AI Voice") {
                            viewModel.selectedNarrationVoiceID = NarrationVoiceOption.automaticID
                        }
                        .agoraMinimumTapTarget()
                    }
                }
                .font(AgoraTheme.footnoteFont.weight(.semibold))
                .foregroundStyle(AgoraTheme.accentText)
            }
        }
    }

    private var selectedNarrationVoice: NarrationVoiceOption? {
        viewModel.narrationVoiceOptions.first {
            $0.id == viewModel.selectedNarrationVoiceID
        }
    }

    private var feedbackDetailDescription: String {
        switch viewModel.feedbackDetailLevel {
        case .quick:
            return "Quick: receive your grade and helpful feedback. Hands-free resumes after narration; otherwise tap Continue."
        case .balanced:
            return "Balanced: see your grade, feedback, and the podcast's answer. Hands-free resumes after narration; otherwise tap Continue."
        case .full:
            return "Full: see your grade, feedback, and the podcast's answer. Hands-free resumes after narration; otherwise tap Continue."
        }
    }

    private var feedbackDetailAccessibilityValue: String {
        switch viewModel.feedbackDetailLevel {
        case .quick: return "Little"
        case .balanced: return "Balanced"
        case .full: return "A lot"
        }
    }

    private var answerAnalysisDescription: String {
        switch viewModel.answerAnalysisDepth {
        case .quick:
            return "Faster: your answer is graded with the least waiting, and feedback stays brief."
        case .thorough:
            return "Thorough: the AI weighs your answer more carefully before grading it."
        case .deepest:
            return "Deepest: the AI takes the most time to consider your answer, for the most precise feedback."
        }
    }

    private var answerAnalysisAccessibilityValue: String {
        switch viewModel.answerAnalysisDepth {
        case .quick: return "Faster"
        case .thorough: return "Thorough"
        case .deepest: return "Deepest"
        }
    }
}
