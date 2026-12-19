import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

struct InteractivePromptView: View {
    let prompt: Prompt
    @ObservedObject var viewModel: PlayerViewModel
    @ObservedObject var pointsStore: PointsStore
    @Environment(\.openURL) private var openURL
    @FocusState private var answerFieldFocused: Bool

    var body: some View {
        AgoraCard {
            VStack(spacing: 16) {
                HStack(spacing: 10) {
                    if let position = viewModel.activePromptPosition {
                        Text("\(position.number)")
                            .font(AgoraTheme.cardTitleFont)
                            .foregroundStyle(AgoraTheme.inkOnAccent)
                            .frame(width: 26, height: 26)
                            .background(Circle().fill(promptAccentGradient))
                            .accessibilityLabel("Question \(position.number) of \(position.total)")
                    }

                    Text("Agora Check-In")
                        .font(AgoraTheme.cardTitleFont)
                        .foregroundStyle(AgoraTheme.ink)
                        .accessibilityAddTraits(.isHeader)

                    Spacer()

                    AgoraTag(text: "Live")
                }

                Text(prompt.question)
                    .font(AgoraTheme.bodyFont)
                    .foregroundStyle(AgoraTheme.ink)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)

                VStack(alignment: .leading, spacing: 8) {
                    Text("Your Response")
                        .font(AgoraTheme.tagFont)
                        .foregroundStyle(AgoraTheme.inkMuted)

                    TextEditor(text: $viewModel.answerText)
                        .focused($answerFieldFocused)
                        .scrollContentBackground(.hidden)
                        .foregroundStyle(AgoraTheme.ink)
                        .frame(minHeight: 120)
                        .padding(10)
                        .background(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .fill(Color.white.opacity(0.8))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .strokeBorder(
                                    viewModel.isDictating ? promptAccent : AgoraTheme.ink.opacity(0.12),
                                    lineWidth: viewModel.isDictating ? 2 : 1
                                )
                        )
                        .disabled(
                            viewModel.drivingModeEnabled
                                && (viewModel.drivingPromptState == .listening
                                    || viewModel.drivingPromptState == .submitting)
                        )
                        .accessibilityLabel("Your response")
                }

                if viewModel.drivingModeEnabled {
                    VStack(spacing: 10) {
                        HStack(spacing: 8) {
                            Image(systemName: handsFreeStatusIcon)
                                .foregroundStyle(promptAccent)
                                .accessibilityHidden(true)
                            Text("Complete Hands-Free")
                                .font(AgoraTheme.cardTitleFont)
                                .foregroundStyle(AgoraTheme.ink)
                        }

                        if !viewModel.drivingStatusText.isEmpty {
                            Text(viewModel.drivingStatusText)
                                .font(AgoraTheme.footnoteFont)
                                .foregroundStyle(AgoraTheme.inkMuted)
                                .multilineTextAlignment(.center)
                        }

                        if viewModel.drivingPromptState == .listening {
                            VStack(spacing: 6) {
                                MicrophoneLevelMeter(monitor: viewModel.microphoneLevel, fill: promptAccentGradient)

                                Text(
                                    viewModel.speechManager.hasDetectedVoice
                                        ? "Voice detected. Submit is automatic when you finish."
                                        : "Start speaking when you are ready."
                                )
                                .font(AgoraTheme.footnoteFont)
                                .foregroundStyle(AgoraTheme.inkMuted)
                            }
                            .transition(.opacity)
                        }

                        if viewModel.drivingPromptState == .speakingFeedback {
                            Button {
                                viewModel.stopFeedbackNarration()
                            } label: {
                                Label("Stop Feedback", systemImage: "stop.fill")
                                    .font(AgoraTheme.bodyFont.weight(.semibold))
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(AgoraOutlineButtonStyle())
                            .accessibilityHint("Stops the narrator and keeps the written feedback on screen")
                        } else {
                            if viewModel.hasScoredActivePrompt, viewModel.drivingPromptState == .idle {
                                Button("Read Feedback") { viewModel.replayFeedbackNarration() }
                                    .buttonStyle(AgoraOutlineButtonStyle())
                            }
                            Button {
                                viewModel.drivingMicTapped()
                            } label: {
                                Image(systemName: isHandsFreeListening ? "stop.fill" : "mic.fill")
                                    .font(.system(size: 34, weight: .bold))
                                    .foregroundStyle(AgoraTheme.inkOnAccent)
                                    .frame(width: 110, height: 110)
                                    .background(Circle().fill(promptAccentGradient))
                                    .shadow(color: AgoraTheme.shadow, radius: 10, x: 0, y: 6)
                            }
                            .disabled(!viewModel.canUseDrivingMicrophone)
                            .accessibilityLabel(
                                isHandsFreeListening
                                    ? "Stop recording"
                                    : "Read the question and start answering"
                            )
                        }
                    }
                } else {
                    VStack(alignment: .leading, spacing: 8) {
                        Button {
                            answerFieldFocused = false
                            viewModel.toggleRecording()
                        } label: {
                            Label(
                                viewModel.isDictating ? "Stop Speaking" : "Speak Your Answer",
                                systemImage: viewModel.isDictating ? "stop.fill" : "mic.fill"
                            )
                            .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(AgoraOutlineButtonStyle())
                        .accessibilityHint(
                            viewModel.isDictating
                                ? "Stops listening and keeps what you said in your response"
                                : "Adds what you say to your response"
                        )

                        if viewModel.isDictating {
                            HStack(spacing: 8) {
                                Image(systemName: "waveform")
                                    .foregroundStyle(promptAccent)
                                    .accessibilityHidden(true)
                                MicrophoneLevelMeter(monitor: viewModel.microphoneLevel, fill: promptAccentGradient)
                            }
                            .transition(.opacity)
                        }

                        if !viewModel.voiceInputMessage.isEmpty {
                            Text(viewModel.voiceInputMessage)
                                .font(AgoraTheme.footnoteFont)
                                .foregroundStyle(AgoraTheme.destructive)
                                .fixedSize(horizontal: false, vertical: true)

                            #if canImport(UIKit)
                            if viewModel.voiceInputNeedsSettings {
                                Button("Open Settings") {
                                    guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
                                    openURL(url)
                                }
                                .font(AgoraTheme.footnoteFont.weight(.semibold))
                                .foregroundStyle(AgoraTheme.accentText)
                                .agoraMinimumTapTarget()
                            }
                            #endif
                        }
                    }
                    .animation(.easeInOut(duration: 0.2), value: viewModel.isDictating)
                }

                if viewModel.isEvaluating {
                    ProgressView("Evaluating...")
                        .font(AgoraTheme.bodyFont)
                }

                if !viewModel.feedbackText.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("Score")
                                .font(AgoraTheme.tagFont)
                                .foregroundStyle(AgoraTheme.inkMuted)

                            Spacer()

                            Text("\(viewModel.lastScore)/100")
                                .font(AgoraTheme.cardTitleFont)
                                .foregroundStyle(AgoraTheme.ink)
                        }
                        .accessibilityElement(children: .combine)

                        HStack {
                            Text("Grade \(viewModel.lastGrade.rawValue)")
                                .font(AgoraTheme.tagFont)
                                .foregroundStyle(AgoraTheme.inkMuted)
                            Spacer()
                            Text("\(viewModel.lastAwardedPoints) Agora Points earned")
                                .font(AgoraTheme.tagFont)
                                .foregroundStyle(AgoraTheme.inkMuted)
                        }
                        .accessibilityElement(children: .combine)

                        AgoraExpandableText(
                            text: viewModel.feedbackText,
                            collapsedLineLimit: viewModel.feedbackDetailLevel == .quick ? 3 : 7,
                            expansionThreshold: 320
                        )

                        if viewModel.feedbackDetailLevel != .quick {
                            Divider()

                            Text("Podcast-supported answer")
                                .font(AgoraTheme.tagFont)
                                .foregroundStyle(AgoraTheme.inkMuted)
                            AgoraExpandableText(
                                text: prompt.expectedAnswer,
                                collapsedLineLimit: 5,
                                expansionThreshold: 240,
                                color: AgoraTheme.ink
                            )
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                HStack(spacing: 12) {
                    Button("Submit") {
                        answerFieldFocused = false
                        Task {
                            await viewModel.submitAnswer(pointsStore: pointsStore)
                        }
                    }
                    .buttonStyle(AgoraPillButtonStyle())
                    .disabled(
                        (viewModel.drivingModeEnabled && viewModel.drivingPromptState != .idle)
                            || viewModel.isEvaluating
                            || !viewModel.canSubmitActiveAnswer
                    )

                    Button("Continue") {
                        answerFieldFocused = false
                        viewModel.continuePlayback()
                    }
                    .buttonStyle(AgoraOutlineButtonStyle())
                    .accessibilityHint("Saves your response and resumes the podcast")
                }
            }
        }
        .padding(.horizontal, 16)
        .onValueChange(of: viewModel.answerText) { _ in
            viewModel.activeAnswerDidChange()
        }
    }

    private var promptAccent: Color {
        viewModel.drivingModeEnabled ? AgoraTheme.handsFreeAccent : AgoraTheme.accent
    }

    private var promptAccentGradient: LinearGradient {
        viewModel.drivingModeEnabled ? AgoraTheme.handsFreeAccentGradient : AgoraTheme.accentGradient
    }

    private var handsFreeStatusIcon: String {
        switch viewModel.drivingPromptState {
        case .listening:
            return "waveform"
        case .submitting:
            return "sparkles"
        case .announcingPrompt, .speakingFeedback, .retryingListening:
            return "speaker.wave.2.fill"
        case .idle:
            return "waveform.and.mic"
        }
    }

    private var isHandsFreeListening: Bool {
        viewModel.drivingPromptState == .listening
    }
}

/// The live microphone meter. It observes only the level monitor, so it can move
/// many times a second without redrawing the rest of the check-in.
private struct MicrophoneLevelMeter: View {
    @ObservedObject var monitor: MicrophoneLevelMonitor
    let fill: LinearGradient

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(AgoraTheme.inkMuted.opacity(0.14))
                Capsule()
                    .fill(fill)
                    .frame(width: max(8, geometry.size.width * monitor.level))
            }
        }
        .frame(height: 8)
        .animation(.linear(duration: 0.08), value: monitor.level)
        .accessibilityElement()
        .accessibilityLabel("Microphone input level")
        .accessibilityValue(monitor.hasDetectedVoice ? "Voice detected" : "Waiting for speech")
    }
}
