import SwiftUI

struct ContentView: View {
    @StateObject private var viewModel = PlayerViewModel()
    @EnvironmentObject private var pointsStore: PointsStore
    @EnvironmentObject private var episodeStore: EpisodeStore
    @EnvironmentObject private var aiAccount: AIAccountStore
    @State private var showEditor = false
    @State private var showAIAccount = false
    @State private var showPlaybackSettings = false
    @State private var showEasySetup = false
    /// Counts episode changes made from the list, each of which scrolls back up to the player.
    @State private var episodeChanges = 0
    @AppStorage(EasyMode.storageKey) private var easyMode = true
    @ObservedObject private var backlog = PodcastBacklogStore.shared
    @State private var isOpeningSample = false
    @ScaledMetric(relativeTo: .title3) private var headerButtonSize: CGFloat = 44

    var body: some View {
        NavigationStack {
            ZStack {
                AgoraBackgroundView()

                ScrollViewReader { proxy in
                    ScrollView(showsIndicators: false) {
                        VStack(spacing: 18) {
                            header
                                .id("homeTop")

                            if easyMode {
                                easyHome
                            } else if hasConfiguredEpisode {
                                episodeEditorButton

                                if !hasUsableAI {
                                    aiSetupCard
                                }

                                PlayerView(viewModel: viewModel)
                            } else {
                                // First run: one card with one clear next step.
                                onboardingCard
                            }

                            if easyMode {
                                if hasConfiguredEpisode { pointsCard }
                                EasySupportRow()
                            } else {
                                donationCard
                                pointsCard
                            }
                            legalLinks
                        }
                        .padding(.top, 20)
                        .padding(.bottom, 32)
                        .frame(maxWidth: 720)
                        .frame(maxWidth: .infinity)
                    }
                    .onValueChange(of: episodeChanges) { _ in
                        withAnimation(.easeInOut(duration: 0.35)) {
                            proxy.scrollTo("homeTop", anchor: .top)
                        }
                    }
                    .onValueChange(of: viewModel.showPrompt) { isShowing in
                        // A check-in pauses the podcast; bring its card on screen
                        // so the question is never hidden below the fold.
                        guard isShowing else { return }
                        withAnimation(.easeInOut(duration: 0.35)) {
                            proxy.scrollTo("activePrompt", anchor: .top)
                        }
                    }
                }
            }
            .toolbar(.hidden, for: .navigationBar)
            .episodeSaveErrorAlert(episodeStore, isSuppressed: showEditor || showEasySetup)
            .sheet(isPresented: $showEditor) {
                // The editor supplies its own title, Done button and dismissal rules
                // through this NavigationStack's bar, so they stay put while scrolling.
                NavigationStack {
                    ScrollView {
                        PromptEditorView(episodeStore: episodeStore, showsImport: !easyMode) { episodeID in
                            guard episodeStore.episode.id == episodeID else { return false }
                            viewModel.updateEpisode(episodeStore.episode)
                            return viewModel.resetPromptProgress(for: episodeID)
                        }
                            .padding(.vertical, 24)
                    }
                    .scrollDismissesKeyboard(.interactively)
                    .background(AgoraBackgroundView())
                }
                .tint(AgoraTheme.accentText)
                .episodeSaveErrorAlert(episodeStore)
                .onDisappear {
                    viewModel.updateEpisode(episodeStore.episode)
                }
            }
            .sheet(isPresented: $showAIAccount) {
                AIAccountView()
                    .environmentObject(aiAccount)
            }
            .sheet(isPresented: $showPlaybackSettings) {
                PlaybackSettingsView(viewModel: viewModel)
                    .environmentObject(aiAccount)
            }
            .fullScreenCover(isPresented: $showEasySetup) {
                EasySetupView(episodeStore: episodeStore, onListen: listen)
                    .environmentObject(aiAccount)
            }
            .onAppear {
                viewModel.updateEpisode(episodeStore.episode)
            }
            .onReceive(NotificationCenter.default.publisher(for: .audioDurationUpdated)) { notification in
                if let duration = notification.userInfo?["duration"] as? Double {
                    PlayerDurationCache.shared.duration = duration
                    episodeStore.updateDuration(duration)
                }
            }
            .onReceive(episodeStore.$episode) { updated in
                viewModel.updateEpisode(updated)
            }
            // Both notifications can be posted from networking code off the main
            // thread; account state must only change on the main thread.
            .onReceive(NotificationCenter.default.publisher(for: .aiConnectionInvalidated).receive(on: DispatchQueue.main)) { notification in
                aiAccount.invalidateConnection(matching: notification)
            }
            .onReceive(NotificationCenter.default.publisher(for: .agoraFreeCreditsUsedUp).receive(on: DispatchQueue.main)) { _ in
                aiAccount.markFreeCreditsUsedUp()
            }
            .alert("Free Credits Used", isPresented: Binding(
                get: {
                    aiAccount.freeCreditsNoticePending && !aiAccount.isConnected
                        && !showEditor && !showAIAccount && !showPlaybackSettings && !showEasySetup
                },
                set: { if !$0 { aiAccount.freeCreditsNoticePending = false } }
            )) {
                Button("Connect My AI") {
                    aiAccount.freeCreditsNoticePending = false
                    showAIAccount = true
                }
                Button("Not Now", role: .cancel) {
                    aiAccount.freeCreditsNoticePending = false
                }
            } message: {
                Text(freeCreditsUsedUpExplanation)
            }
            .task {
                await aiAccount.refreshConnectionStatus()
            }
        }
        .tint(AgoraTheme.accentText)
    }

    /// Easy Mode shows one thing to do at a time: start, then listen.
    @ViewBuilder
    private var easyHome: some View {
        if hasConfiguredEpisode {
            PlayerView(viewModel: viewModel)

            if !viewModel.showPrompt {
                Button {
                    showEditor = true
                } label: {
                    Label("Edit Questions", systemImage: "pencil")
                }
                .font(AgoraTheme.buttonFont)
                .foregroundStyle(AgoraTheme.accentText)
                .agoraMinimumTapTarget()
            }
        }

        if hasConfiguredEpisode || !backlog.items.isEmpty {
            // Answers can't be graded without AI, so this one notice stays until it's fixed.
            if onboardingState == .usedUp { aiSetupCard }

            EasyLibraryCard(
                episodeStore: episodeStore,
                isPlaying: viewModel.isPlaying,
                onAdd: { showEasySetup = true },
                onListen: listen,
                onDelete: delete
            )
        } else {
            EasyStartCard(
                isOpeningSample: isOpeningSample,
                onStart: { showEasySetup = true },
                onTrySample: openSampleEpisode
            )
        }
    }

    /// Plays a saved episode, or pauses it if it's already playing.
    private func listen(to episodeID: UUID) {
        if episodeStore.episode.id == episodeID {
            viewModel.togglePlay()
            return
        }
        Task { @MainActor in
            await episodeStore.loadLibraryIfNeeded()
            guard episodeStore.selectEpisode(id: episodeID) else { return }
            viewModel.updateEpisode(episodeStore.episode)
            viewModel.play()
            episodeChanges += 1
        }
    }

    private func delete(episodeID: UUID) {
        episodeStore.deleteSavedEpisode(id: episodeID)
        viewModel.updateEpisode(episodeStore.episode)
        viewModel.forgetProgress(for: episodeID)
    }

    private var hasConfiguredEpisode: Bool {
        !episodeStore.episode.audioURL.isFileURL
    }

    private var hasUsableAI: Bool {
        aiAccount.isConnected
    }

    private var freeCreditsUsedUpExplanation: String {
        "\(AgoraFreeCredits.usedUpMessage) It takes about a minute."
    }

    private var aiSetupTitle: String {
        if aiAccount.canStartFreeCredits { return "Free AI Credits Included" }
        if aiAccount.freeCreditsUsedUp { return "Free Credits Used" }
        return "Connect Your AI"
    }

    private var aiSetupDetail: String {
        if aiAccount.canStartFreeCredits {
            return "The Agora covers your first AI usage, with no account or setup. Import a podcast to begin."
        }
        if aiAccount.freeCreditsUsedUp {
            return "\(AgoraFreeCredits.usedUpMessage) It takes about a minute."
        }
        return "Connect a personal AI provider account. The Agora is free and never sells credits or receives payment for AI usage."
    }

    private enum OnboardingState {
        case ready, freeCredits, usedUp, needsOwnAI
    }

    private var onboardingState: OnboardingState {
        if hasUsableAI { return .ready }
        if aiAccount.canStartFreeCredits { return .freeCredits }
        if aiAccount.freeCreditsUsedUp { return .usedUp }
        return .needsOwnAI
    }

    private var onboardingDetail: String {
        let what = "Import any podcast and Agora pauses after key moments to ask you about what you just heard."
        switch onboardingState {
        case .ready:
            return "\(what) Or start with the ready-made sample episode."
        case .freeCredits:
            return "\(what) The Agora covers your first AI usage, so there's no account or setup. Or start with the sample episode."
        case .usedUp:
            return "You've used the free AI credits provided by The Agora LA. To keep importing podcasts, please connect your own AI. It takes about a minute. The sample episode needs no AI."
        case .needsOwnAI:
            return "\(what) Importing uses your own AI account, which takes about a minute to connect. The sample episode needs no AI account."
        }
    }

    private var onboardingCard: some View {
        AgoraCard {
            VStack(alignment: .leading, spacing: 14) {
                Text("Listen, then talk it through")
                    .font(AgoraTheme.cardValueFont)
                    .foregroundStyle(AgoraTheme.ink)
                    .fixedSize(horizontal: false, vertical: true)

                Text(onboardingDetail)
                    .font(AgoraTheme.bodyFont)
                    .foregroundStyle(AgoraTheme.inkMuted)
                    .fixedSize(horizontal: false, vertical: true)

                if onboardingState == .usedUp {
                    Button {
                        showAIAccount = true
                    } label: {
                        Label("Connect My AI", systemImage: "person.badge.key.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(AgoraPillButtonStyle())
                } else {
                    Button {
                        showEditor = true
                    } label: {
                        Label("Import a Podcast", systemImage: "plus.circle.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(AgoraPillButtonStyle())
                    .accessibilityHint("Opens podcast import")
                }

                Button {
                    openSampleEpisode()
                } label: {
                    HStack(spacing: 8) {
                        if isOpeningSample {
                            ProgressView()
                        } else {
                            Image(systemName: "play.circle.fill")
                        }
                        Text("Try the Sample Episode")
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(AgoraOutlineButtonStyle())
                .disabled(isOpeningSample)
                .accessibilityHint("Opens a sample episode from Inside The Agora LA with questions already prepared")

                switch onboardingState {
                case .freeCredits:
                    Button("Use My Own AI Instead") { showAIAccount = true }
                        .font(AgoraTheme.footnoteFont.weight(.semibold))
                        .foregroundStyle(AgoraTheme.accentText)
                        .frame(maxWidth: .infinity)
                        .agoraMinimumTapTarget()
                case .needsOwnAI:
                    Button("Connect Your AI") { showAIAccount = true }
                        .font(AgoraTheme.footnoteFont.weight(.semibold))
                        .foregroundStyle(AgoraTheme.accentText)
                        .frame(maxWidth: .infinity)
                        .agoraMinimumTapTarget()
                case .ready, .usedUp:
                    EmptyView()
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 16)
    }

    private var episodeEditorButton: some View {
        Button {
            showEditor = true
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "slider.horizontal.3")
                    .font(.title3.weight(.semibold))

                Text("Edit Episode & Prompts")
                    .font(AgoraTheme.buttonFont)

                Spacer()

                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.bold))
                    .accessibilityHidden(true)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 7)
        }
        .buttonStyle(AgoraPillButtonStyle())
        .padding(.horizontal, 16)
        .accessibilityHint("Opens episode details, prompt editing and podcast import")
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 10) {
            Text("AGORA\nINTERACTIVE PODCAST")
                .font(AgoraTheme.titleFont)
                .foregroundStyle(AgoraTheme.ink)
                .lineLimit(2)
                .minimumScaleFactor(0.58)
                .lineSpacing(-4)
                .layoutPriority(1)

            Spacer()
            Button {
                showPlaybackSettings = true
            } label: {
                Image(systemName: "gearshape.fill")
                    .font(.headline)
                    .foregroundStyle(AgoraTheme.accentText)
                    .frame(width: headerButtonSize, height: headerButtonSize)
                    .background(Circle().fill(AgoraTheme.cardSurface))
            }
            .accessibilityLabel("Settings")

            // Easy Mode keeps AI Setup inside Settings; it opens by itself when needed.
            if !easyMode {
                Button {
                    showAIAccount = true
                } label: {
                    // "brain.head.profile" (iOS 14+); the filled variant needs iOS 17.
                    Image(systemName: hasUsableAI ? "brain.head.profile" : "person.badge.key.fill")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(AgoraTheme.accentText)
                        .frame(width: headerButtonSize, height: headerButtonSize)
                        .background(Circle().fill(AgoraTheme.cardSurface))
                }
                .accessibilityLabel(hasUsableAI ? "AI setup, ready" : "Set up AI")
            }
        }
        .padding(.horizontal, 20)
    }

    private var aiSetupCard: some View {
        AgoraCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Image(systemName: aiAccount.canStartFreeCredits ? "gift.fill" : "person.badge.key.fill")
                        .foregroundStyle(AgoraTheme.accentText)
                        .accessibilityHidden(true)
                    Text(aiSetupTitle)
                        .font(AgoraTheme.cardTitleFont)
                        .foregroundStyle(AgoraTheme.ink)
                }
                Text(aiSetupDetail)
                    .font(AgoraTheme.bodyFont)
                    .foregroundStyle(AgoraTheme.inkMuted)
                if aiAccount.canStartFreeCredits {
                    Button("Import a Podcast") {
                        showEditor = true
                    }
                    .buttonStyle(AgoraPillButtonStyle())
                    Button("Use My Own AI Instead") {
                        showAIAccount = true
                    }
                    .font(AgoraTheme.footnoteFont.weight(.semibold))
                    .foregroundStyle(AgoraTheme.accentText)
                    .agoraMinimumTapTarget()
                } else {
                    Button(aiAccount.freeCreditsUsedUp ? "Connect My AI" : "Connect Your AI") {
                        showAIAccount = true
                    }
                    .buttonStyle(AgoraPillButtonStyle())
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 16)
    }

    private func openSampleEpisode() {
        guard !isOpeningSample else { return }
        isOpeningSample = true
        Task { @MainActor in
            defer { isOpeningSample = false }
            await episodeStore.loadLibraryIfNeeded()
            guard !episodeStore.selectEpisode(id: MockEpisodeProvider.sampleEpisodeID) else { return }
            do {
                try await episodeStore.saveEpisode(MockEpisodeProvider.sampleEpisode, makeActive: true)
                AgoraHaptics.success()
            } catch {
                episodeStore.saveError = "The sample episode could not be saved on this device. Please try again."
            }
        }
    }

    private var pointsCard: some View {
        NavigationLink(destination: PointsProgressView()) {
            AgoraCard {
                HStack(alignment: .center, spacing: 14) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Agora Points")
                            .font(AgoraTheme.cardTitleFont)
                            .foregroundStyle(AgoraTheme.ink)

                        Text("\(pointsStore.currentLevel.title) · \(pointsStore.totalPoints) points")
                            .font(AgoraTheme.footnoteFont)
                            .foregroundStyle(AgoraTheme.inkMuted)

                        if !easyMode {
                            Text("View your training arc")
                                .font(AgoraTheme.bodyFont)
                                .foregroundStyle(AgoraTheme.ink)
                        }
                    }

                    Spacer()

                    Image(systemName: pointsStore.currentLevel.icon)
                        .font(.title2.weight(.semibold))
                        .foregroundStyle(AgoraTheme.accentText)

                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.bold))
                        .foregroundStyle(AgoraTheme.inkMuted)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Agora Points. \(pointsStore.currentLevel.title), \(pointsStore.totalPoints) points.")
        .accessibilityHint("Shows your training arc")
        .padding(.horizontal, 16)
    }

    private var donationCard: some View {
        AgoraCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    Image(systemName: "heart.fill")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(AgoraTheme.accentText)
                        .accessibilityHidden(true)
                    Text("Keep the Public Square Open")
                        .font(AgoraTheme.cardTitleFont)
                        .foregroundStyle(AgoraTheme.ink)
                    Spacer()
                    AgoraTag(text: "501(c)(3)", uppercased: false)
                }

                Text("Donations support free public forums, educational resources, distinguished speakers, wider media access, and The Agora's long-term public-learning mission.")
                    .font(AgoraTheme.bodyFont)
                    .foregroundStyle(AgoraTheme.inkMuted)
                    .fixedSize(horizontal: false, vertical: true)

                Link(destination: AppLinks.paypalDonation) {
                    HStack {
                        Text("Donate Securely with PayPal")
                        Spacer()
                        Image(systemName: "arrow.up.right")
                    }
                }
                .buttonStyle(AgoraPillButtonStyle())

                Text("Opens The Agora LA's secure PayPal donation page. Donations never unlock app features.")
                    .font(AgoraTheme.footnoteFont)
                    .foregroundStyle(AgoraTheme.inkMuted)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 16)
    }

    private var legalLinks: some View {
        HStack(spacing: 18) {
            Link("Privacy", destination: AppLinks.privacy)
                .agoraMinimumTapTarget()
            Link("Terms", destination: AppLinks.terms)
                .agoraMinimumTapTarget()
            Link("Support", destination: AppLinks.support)
                .agoraMinimumTapTarget()
        }
        .font(AgoraTheme.footnoteFont.weight(.semibold))
        .foregroundStyle(AgoraTheme.inkMuted)
        .padding(.top, 4)
        .accessibilityElement(children: .contain)
    }
}

#if DEBUG
#Preview {
    ContentView()
        .environmentObject(PointsStore())
        .environmentObject(EpisodeStore())
        .environmentObject(AIAccountStore())
}
#endif
