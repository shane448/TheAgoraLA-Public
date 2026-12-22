import AuthenticationServices
import SwiftUI
import UIKit

private enum AISetupStage: Int, CaseIterable {
    case connect = 1
    case quality = 2
    case complete = 3

    var shortTitle: String {
        switch self {
        case .connect: return "Connect"
        case .quality: return "Quality"
        case .complete: return "Ready"
        }
    }
}

struct AIAccountView: View {
    @EnvironmentObject private var providerAccount: AIAccountStore
    @Environment(\.dismiss) private var dismiss
    @State private var stage: AISetupStage = .connect
    @State private var hasInitializedStage = false
    @State private var isConnectingProvider = false
    @State private var isVerifyingAPIKey = false
    @State private var showsAPIKeyEntry = false
    @State private var apiKey = ""
    @State private var errorMessage = ""
    @State private var showError = false
    @State private var showAIProcessingConsent = false
    @State private var consentForAPIKey = false
    @State private var consentForFreeCredits = false
    @State private var isStartingFreeCredits = false
    @State private var cloudDataMessage = ""
    @State private var confirmCloudDeletion = false
    @State private var confirmDisconnect = false
    @FocusState private var isAPIKeyFocused: Bool
    @ScaledMetric(relativeTo: .caption) private var stepCircleSize: CGFloat = 34

    private var appVersionLabel: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "Version \(version) (\(build))"
    }

    var body: some View {
        NavigationStack {
            ZStack {
                AgoraBackgroundView()
                ScrollView {
                    VStack(spacing: 18) {
                        if showsFreeCreditsCard {
                            freeCreditsCard
                        }
                        progressCard

                        // The step's own card comes first, so its button is on screen
                        // without scrolling past the privacy details.
                        switch stage {
                        case .connect:
                            connectionCard
                        case .quality:
                            qualityCard
                        case .complete:
                            completionCard
                        }

                        privacyCard
                    }
                    .padding(16)
                    .frame(maxWidth: 720)
                    .frame(maxWidth: .infinity)
                }
                .scrollDismissesKeyboard(.interactively)
            }
            .navigationTitle("AI Setup")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
            .onAppear {
                guard !hasInitializedStage else { return }
                stage = providerAccount.isConnected && !providerAccount.isUsingFreeCredits ? .complete : .connect
                hasInitializedStage = true
            }
            .alert("Could Not Connect", isPresented: $showError) {
                Button(showsAPIKeyEntry ? "Review Key" : "Try Again") {
                    if showsAPIKeyEntry {
                        isAPIKeyFocused = true
                    } else {
                        Task { await connectProvider() }
                    }
                }
                Button("Not Now", role: .cancel) {}
            } message: {
                Text(errorMessage)
            }
            .aiProcessingConsent(isPresented: $showAIProcessingConsent, allowTitle: "Allow AI & Connect") {
                providerAccount.allowsAIProcessing = true
                Task { @MainActor in
                    await Task.yield()
                    if consentForFreeCredits { await startFreeCredits() }
                    else if consentForAPIKey { await connectAPIKey() }
                    else { await connectProvider() }
                }
            }
            .onValueChange(of: showError) { isShowing in
                if isShowing { AgoraHaptics.error() }
            }
        }
        .tint(AgoraTheme.accentText)
    }

    /// One confirmation for both Disconnect buttons; each attaches it so the
    /// iPad popover points at the button that was tapped.
    private func disconnectConfirmation<Content: View>(_ content: Content) -> some View {
        content.confirmationDialog("Disconnect your AI account?", isPresented: $confirmDisconnect, titleVisibility: .visible) {
            Button("Disconnect", role: .destructive) {
                providerAccount.disconnect()
                AgoraHaptics.warning()
                withAnimation(.easeInOut(duration: 0.25)) {
                    stage = .connect
                }
            }
            Button("Keep Connected", role: .cancel) {}
        } message: {
            Text("The Agora removes its key from this device. Your OpenRouter account and its credits are not affected, and you can reconnect anytime.")
        }
    }

    private var showsFreeCreditsCard: Bool {
        providerAccount.isUsingFreeCredits || providerAccount.canStartFreeCredits || providerAccount.freeCreditsUsedUp
    }

    private var freeCreditsCard: some View {
        AgoraCard {
            VStack(alignment: .leading, spacing: 12) {
                if providerAccount.isUsingFreeCredits {
                    Label("Free AI Credits from The Agora", systemImage: "gift.fill")
                        .font(AgoraTheme.cardTitleFont)
                        .foregroundStyle(AgoraTheme.ink)
                    Text(freeCreditsBalanceText)
                        .font(AgoraTheme.bodyFont)
                        .foregroundStyle(AgoraTheme.inkMuted)
                    Text("When they run out, you'll connect your own AI account here. You can also connect it now below.")
                        .font(AgoraTheme.footnoteFont)
                        .foregroundStyle(AgoraTheme.inkMuted)
                } else if providerAccount.canStartFreeCredits {
                    Label("Start Free, No Setup", systemImage: "gift.fill")
                        .font(AgoraTheme.cardTitleFont)
                        .foregroundStyle(AgoraTheme.ink)
                    Text("The Agora covers your first AI usage, so you can try everything before creating any account.")
                        .font(AgoraTheme.bodyFont)
                        .foregroundStyle(AgoraTheme.inkMuted)
                    if let message = providerAccount.freeCreditsMessage {
                        Text(message)
                            .font(AgoraTheme.footnoteFont)
                            .foregroundStyle(AgoraTheme.inkMuted)
                    }
                    if isStartingFreeCredits {
                        HStack(spacing: 12) {
                            ProgressView()
                            Text("Starting your free credits...")
                                .font(AgoraTheme.bodyFont)
                                .foregroundStyle(AgoraTheme.inkMuted)
                        }
                        .frame(maxWidth: .infinity, alignment: .center)
                    } else {
                        Button("Start with Free Credits") {
                            Task { await startFreeCredits() }
                        }
                        .buttonStyle(AgoraPillButtonStyle())
                    }
                } else {
                    Label("Free Credits Used", systemImage: "exclamationmark.circle.fill")
                        .font(AgoraTheme.cardTitleFont)
                        .foregroundStyle(AgoraTheme.ink)
                    Text(providerAccount.freeCreditsMessage ?? AgoraFreeCredits.usedUpMessage)
                        .font(AgoraTheme.bodyFont)
                        .foregroundStyle(AgoraTheme.inkMuted)
                    Text("Connecting takes about a minute: sign in to OpenRouter (or create a free account), add credits, and approve The Agora. You pay OpenRouter directly, and The Agora receives nothing.")
                        .font(AgoraTheme.footnoteFont)
                        .foregroundStyle(AgoraTheme.inkMuted)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var freeCreditsBalanceText: String {
        guard let remaining = providerAccount.freeCreditsRemainingUSD else {
            return "The Agora is covering your AI usage for now."
        }
        if let allowance = providerAccount.freeCreditsAllowanceUSD {
            return "The Agora is covering your AI usage: \(AgoraFreeCredits.formatted(remaining)) of \(AgoraFreeCredits.formatted(allowance)) left."
        }
        return "The Agora is covering your AI usage: \(AgoraFreeCredits.formatted(remaining)) left."
    }

    private var progressCard: some View {
        AgoraCard {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("Step \(stage.rawValue) of 3")
                        .font(AgoraTheme.tagFont.weight(.bold))
                        .foregroundStyle(AgoraTheme.accentText)
                    Spacer()
                    Text(stage.shortTitle)
                        .font(AgoraTheme.tagFont)
                        .foregroundStyle(AgoraTheme.inkMuted)
                }

                HStack(spacing: 8) {
                    ForEach(AISetupStage.allCases, id: \.rawValue) { item in
                        VStack(spacing: 7) {
                            ZStack {
                                Circle()
                                    .fill(progressColor(for: item))
                                    .frame(width: stepCircleSize, height: stepCircleSize)
                                if item.rawValue < stage.rawValue || stage == .complete {
                                    Image(systemName: "checkmark")
                                        .font(.caption.weight(.bold))
                                        .foregroundStyle(.white)
                                } else {
                                    Text("\(item.rawValue)")
                                        .font(AgoraTheme.tagFont.weight(.bold))
                                        .foregroundStyle(item == stage ? .white : AgoraTheme.inkMuted)
                                }
                            }
                            Text(item.shortTitle)
                                .font(AgoraTheme.tagFont)
                                .foregroundStyle(item.rawValue <= stage.rawValue ? AgoraTheme.ink : AgoraTheme.inkMuted)
                        }

                        if item != .complete {
                            Rectangle()
                                .fill(item.rawValue < stage.rawValue ? AgoraTheme.accentText : AgoraTheme.ink.opacity(0.12))
                                .frame(height: 2)
                                .padding(.bottom, 25)
                        }
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("AI setup, step \(stage.rawValue) of 3: \(stage.shortTitle)")
            }
        }
    }

    private var connectionCard: some View {
        AgoraCard {
            VStack(alignment: .leading, spacing: 16) {
                Text("Connect Your AI Account")
                    .font(AgoraTheme.cardValueFont)
                    .foregroundStyle(AgoraTheme.ink)

                Text("Choose the path that matches what you see. Automatic connection is recommended, and an existing API key can be connected here without starting over.")
                    .font(AgoraTheme.bodyFont)
                    .foregroundStyle(AgoraTheme.inkMuted)

                SetupInstructionRow(
                    number: 1,
                    title: "Open secure sign-in",
                    detail: "Sign in to the OpenRouter account that should pay for AI usage."
                )
                SetupInstructionRow(
                    number: 2,
                    title: "Approve the connection",
                    detail: "OpenRouter creates a dedicated key for The Agora."
                )
                SetupInstructionRow(
                    number: 3,
                    title: "Return automatically",
                    detail: "After approval, this screen advances to analysis quality."
                )

                if isConnectingProvider {
                    HStack(spacing: 12) {
                        ProgressView()
                        Text("Waiting for OpenRouter approval...")
                            .font(AgoraTheme.bodyFont)
                            .foregroundStyle(AgoraTheme.inkMuted)
                    }
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 10)
                } else {
                    Button("Connect Automatically") {
                        Task { await connectProvider() }
                    }
                    .buttonStyle(AgoraPillButtonStyle())
                    .accessibilityHint("Opens OpenRouter and returns here after approval")
                }

                HStack(spacing: 12) {
                    Rectangle()
                        .fill(AgoraTheme.ink.opacity(0.12))
                        .frame(height: 1)
                    Text("OR")
                        .font(AgoraTheme.tagFont.weight(.bold))
                        .foregroundStyle(AgoraTheme.inkMuted)
                    Rectangle()
                        .fill(AgoraTheme.ink.opacity(0.12))
                        .frame(height: 1)
                }

                Button(showsAPIKeyEntry ? "Hide API Key Entry" : "I Already Have an API Key") {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        showsAPIKeyEntry.toggle()
                    }
                    if showsAPIKeyEntry {
                        isAPIKeyFocused = true
                    }
                }
                .font(AgoraTheme.bodyFont.weight(.semibold))
                .foregroundStyle(AgoraTheme.accentText)
                .frame(maxWidth: .infinity)
                .agoraMinimumTapTarget()
                .accessibilityValue(showsAPIKeyEntry ? "Expanded" : "Collapsed")

                if showsAPIKeyEntry {
                    apiKeyEntry
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }

                Text("The Agora is free. If the provider charges for usage, you pay the provider directly and The Agora receives nothing.")
                    .font(AgoraTheme.footnoteFont)
                    .foregroundStyle(AgoraTheme.inkMuted)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var apiKeyEntry: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Finish with the key you created", systemImage: "key.fill")
                .font(AgoraTheme.bodyFont.weight(.semibold))
                .foregroundStyle(AgoraTheme.ink)

            Text("Paste the complete regular OpenRouter key. The Agora verifies it before storing it securely in this device's Keychain.")
                .font(AgoraTheme.footnoteFont)
                .foregroundStyle(AgoraTheme.inkMuted)
                .fixedSize(horizontal: false, vertical: true)

            SecureField("sk-or-v1-...", text: $apiKey)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .textContentType(.password)
                .submitLabel(.go)
                .focused($isAPIKeyFocused)
                .onSubmit {
                    guard !trimmedAPIKey.isEmpty else { return }
                    Task { await connectAPIKey() }
                }
                .agoraFieldStyle()
                .accessibilityLabel("OpenRouter API key")

            // PasteButton reads the clipboard only when tapped, so iOS never shows
            // the "Allow Paste" prompt.
            PasteButton(payloadType: String.self) { strings in
                let pasted = strings.first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                Task { @MainActor in
                    guard !pasted.isEmpty else { return }
                    apiKey = pasted
                }
            }
            .buttonBorderShape(.capsule)
            .labelStyle(.titleAndIcon)
            .tint(AgoraTheme.accentText)

            if isVerifyingAPIKey {
                HStack(spacing: 10) {
                    ProgressView()
                    Text("Verifying securely...")
                        .font(AgoraTheme.footnoteFont)
                        .foregroundStyle(AgoraTheme.inkMuted)
                }
                .frame(maxWidth: .infinity)
            } else {
                Button("Verify & Connect") {
                    Task { await connectAPIKey() }
                }
                .buttonStyle(AgoraPillButtonStyle())
                .disabled(trimmedAPIKey.isEmpty)
            }

            ViewThatFits(in: .horizontal) {
                HStack {
                    Text("Need to create another key?")
                        .foregroundStyle(AgoraTheme.inkMuted)
                    Link("Open API Keys", destination: AppLinks.providerKeys)
                        .foregroundStyle(AgoraTheme.accentText)
                        .agoraMinimumTapTarget()
                }
                VStack(alignment: .leading, spacing: 0) {
                    Text("Need to create another key?")
                        .foregroundStyle(AgoraTheme.inkMuted)
                    Link("Open API Keys", destination: AppLinks.providerKeys)
                        .foregroundStyle(AgoraTheme.accentText)
                        .agoraMinimumTapTarget()
                }
            }
            .font(AgoraTheme.footnoteFont)
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(AgoraTheme.accent.opacity(0.06))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(AgoraTheme.accent.opacity(0.28), lineWidth: 1)
        )
    }

    private var trimmedAPIKey: String {
        apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var qualityCard: some View {
        AgoraCard {
            VStack(alignment: .leading, spacing: 14) {
                Label("Account Connected", systemImage: "checkmark.shield.fill")
                    .font(AgoraTheme.footnoteFont.weight(.bold))
                    .foregroundStyle(AgoraTheme.accentText)

                Text("Choose Analysis Quality")
                    .font(AgoraTheme.cardValueFont)
                    .foregroundStyle(AgoraTheme.ink)

                Text("\(AIPowerLevel.recommended.title) is recommended. You can change this later from AI Setup.")
                    .font(AgoraTheme.bodyFont)
                    .foregroundStyle(AgoraTheme.inkMuted)

                ForEach(AIPowerLevel.allCases) { level in
                    qualityOption(level)
                }

                Button("Continue with \(providerAccount.powerLevel.title)") {
                    withAnimation(.easeInOut(duration: 0.25)) {
                        stage = .complete
                    }
                }
                .buttonStyle(AgoraPillButtonStyle())

                disconnectConfirmation(
                    Button("Disconnect and Start Over", role: .destructive) {
                        confirmDisconnect = true
                    }
                    .font(AgoraTheme.footnoteFont.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .agoraMinimumTapTarget()
                )
            }
        }
    }

    private var completionCard: some View {
        AgoraCard {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 14) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.largeTitle.weight(.semibold))
                        .foregroundStyle(AgoraTheme.accentText)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Your AI Is Ready")
                            .font(AgoraTheme.cardValueFont)
                            .foregroundStyle(AgoraTheme.ink)
                        Text("Setup is complete")
                            .font(AgoraTheme.footnoteFont)
                            .foregroundStyle(AgoraTheme.inkMuted)
                    }
                }

                SetupCheckRow(text: "Secure provider account connected")
                SetupCheckRow(text: "\(providerAccount.powerLevel.title) analysis selected")
                SetupCheckRow(text: "Provider billing stays separate from The Agora")

                Text("Before analyzing a long episode, make sure your provider account has available credits. You can return here anytime.")
                    .font(AgoraTheme.footnoteFont)
                    .foregroundStyle(AgoraTheme.inkMuted)

                Button("Return to The Agora") {
                    dismiss()
                }
                .buttonStyle(AgoraPillButtonStyle())

                HStack {
                    Button("Change Quality") {
                        withAnimation(.easeInOut(duration: 0.25)) {
                            stage = .quality
                        }
                    }
                    .agoraMinimumTapTarget()
                    Spacer()
                    Link("Provider Credits", destination: AppLinks.providerCredits)
                        .agoraMinimumTapTarget()
                }
                .font(AgoraTheme.footnoteFont.weight(.semibold))
                .tint(AgoraTheme.accentText)

                disconnectConfirmation(
                    Button("Disconnect AI Account", role: .destructive) {
                        confirmDisconnect = true
                    }
                    .font(AgoraTheme.footnoteFont.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .agoraMinimumTapTarget()
                )
            }
        }
    }

    private var privacyCard: some View {
        AgoraCard {
            VStack(alignment: .leading, spacing: 10) {
                Label("Secure and Listener-Controlled", systemImage: "lock.shield.fill")
                    .font(AgoraTheme.cardTitleFont)
                    .foregroundStyle(AgoraTheme.ink)
                Toggle("Allow AI processing", isOn: $providerAccount.allowsAIProcessing)
                    .font(AgoraTheme.bodyFont.weight(.semibold))
                    .foregroundStyle(AgoraTheme.ink)
                    .tint(AgoraTheme.accentText)
                Text(AIProcessingConsent.disclosure)
                    .font(AgoraTheme.bodyFont)
                    .foregroundStyle(AgoraTheme.inkMuted)

                HStack(spacing: 16) {
                    Link("Privacy", destination: AppLinks.privacy)
                        .agoraMinimumTapTarget()
                    Link("Terms", destination: AppLinks.terms)
                        .agoraMinimumTapTarget()
                    Link("Support", destination: AppLinks.support)
                        .agoraMinimumTapTarget()
                }
                .font(AgoraTheme.footnoteFont.weight(.semibold))
                .tint(AgoraTheme.accentText)
                Text(appVersionLabel)
                    .font(AgoraTheme.tagFont)
                    .foregroundStyle(AgoraTheme.inkMuted)
                if CloudAnalysisClient.isConfigured {
                    Button("Delete My Cloud Data", role: .destructive) {
                        confirmCloudDeletion = true
                    }
                    .font(AgoraTheme.footnoteFont)
                    .agoraMinimumTapTarget()
                    .confirmationDialog("Delete cloud data and cancel unfinished cloud jobs?", isPresented: $confirmCloudDeletion, titleVisibility: .visible) {
                        Button("Delete Cloud Data", role: .destructive) {
                            Task {
                                do {
                                    try await CloudAnalysisClient().deleteCloudData()
                                    cloudDataMessage = "Cloud data deleted. Saved episodes on this device are unchanged."
                                    AgoraHaptics.success()
                                } catch { cloudDataMessage = error.localizedDescription }
                            }
                        }
                        Button("Keep My Data", role: .cancel) {}
                    } message: {
                        Text("Saved episodes on this device will stay.")
                    }
                    if !cloudDataMessage.isEmpty {
                        Text(cloudDataMessage).font(AgoraTheme.footnoteFont).foregroundStyle(AgoraTheme.inkMuted)
                    }
                }
            }
        }
    }

    private func progressColor(for item: AISetupStage) -> Color {
        item.rawValue <= stage.rawValue ? AgoraTheme.accentText : Color.white.opacity(0.75)
    }

    private func qualityOption(_ level: AIPowerLevel) -> some View {
        Button {
            guard providerAccount.powerLevel != level else { return }
            providerAccount.powerLevel = level
            AgoraHaptics.selection()
        } label: {
            HStack(spacing: 12) {
                Image(systemName: providerAccount.powerLevel == level ? "checkmark.circle.fill" : "circle")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(AgoraTheme.accentText)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 8) {
                        Text(level.title)
                            .font(AgoraTheme.bodyFont.weight(.semibold))
                            .foregroundStyle(AgoraTheme.ink)
                        if level == .recommended {
                            Text("RECOMMENDED")
                                .font(AgoraTheme.tagFont.weight(.bold))
                                .foregroundStyle(AgoraTheme.accentText)
                        }
                    }
                    Text(level.detail)
                        .font(AgoraTheme.footnoteFont)
                        .foregroundStyle(AgoraTheme.inkMuted)
                }
                Spacer()
            }
            .padding(12)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(providerAccount.powerLevel == level ? AgoraTheme.accent.opacity(0.1) : Color.white.opacity(0.65))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(providerAccount.powerLevel == level ? AgoraTheme.accentText : AgoraTheme.ink.opacity(0.12), lineWidth: 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(level.title), \(level.detail)\(level == .recommended ? ", recommended" : "")")
        .accessibilityAddTraits(providerAccount.powerLevel == level ? .isSelected : [])
    }

    @MainActor
    private func connectProvider() async {
        guard providerAccount.allowsAIProcessing else {
            consentForAPIKey = false
            consentForFreeCredits = false
            showAIProcessingConsent = true
            return
        }
        guard !isConnectingProvider else { return }
        isConnectingProvider = true
        defer { isConnectingProvider = false }
        do {
            try await providerAccount.connect()
            AgoraHaptics.success()
            withAnimation(.easeInOut(duration: 0.25)) {
                stage = .quality
            }
        } catch let error as ASWebAuthenticationSessionError where error.code == .canceledLogin {
            return
        } catch let error as URLError {
            errorMessage = error.code == .notConnectedToInternet
                ? "Connect to the internet, then choose Try Again."
                : "The secure provider page could not be reached. Check your connection and try again."
            showError = true
        } catch {
            errorMessage = "The connection was not completed. No account changes were made. Choose Try Again when you are ready."
            showError = true
        }
    }

    @MainActor
    private func startFreeCredits() async {
        guard providerAccount.allowsAIProcessing else {
            consentForFreeCredits = true
            consentForAPIKey = false
            showAIProcessingConsent = true
            return
        }
        consentForFreeCredits = false
        guard !isStartingFreeCredits else { return }
        isStartingFreeCredits = true
        defer { isStartingFreeCredits = false }
        do {
            try await providerAccount.startFreeCredits()
            AgoraHaptics.success()
            dismiss()
        } catch {
            // AI Setup shows why free credits could not start; connecting another account stays available.
        }
    }

    @MainActor
    private func connectAPIKey() async {
        guard providerAccount.allowsAIProcessing else {
            consentForAPIKey = true
            consentForFreeCredits = false
            isAPIKeyFocused = false
            showAIProcessingConsent = true
            return
        }
        guard !isVerifyingAPIKey else { return }
        isAPIKeyFocused = false
        isVerifyingAPIKey = true
        defer { isVerifyingAPIKey = false }
        do {
            try await providerAccount.connect(usingAPIKey: trimmedAPIKey)
            apiKey = ""
            AgoraHaptics.success()
            withAnimation(.easeInOut(duration: 0.25)) {
                stage = .quality
            }
        } catch let error as URLError {
            errorMessage = error.code == .notConnectedToInternet
                ? "Connect to the internet, then verify the key again."
                : "OpenRouter could not be reached. Check your connection and try again."
            showError = true
        } catch {
            errorMessage = error.localizedDescription
            showError = true
        }
    }
}

private struct SetupInstructionRow: View {
    let number: Int
    let title: String
    let detail: String
    @ScaledMetric(relativeTo: .caption) private var badgeSize: CGFloat = 28

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Text("\(number)")
                .font(AgoraTheme.tagFont.weight(.bold))
                .foregroundStyle(.white)
                .frame(width: badgeSize, height: badgeSize)
                .background(Circle().fill(AgoraTheme.accentText))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(AgoraTheme.bodyFont.weight(.semibold))
                    .foregroundStyle(AgoraTheme.ink)
                Text(detail)
                    .font(AgoraTheme.footnoteFont)
                    .foregroundStyle(AgoraTheme.inkMuted)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Step \(number): \(title). \(detail)")
    }
}

private struct SetupCheckRow: View {
    let text: String

    var body: some View {
        Label(text, systemImage: "checkmark.circle.fill")
            .font(AgoraTheme.bodyFont)
            .foregroundStyle(AgoraTheme.ink)
            .labelStyle(.titleAndIcon)
    }
}
