import SwiftUI

struct ContentView: View {
    @StateObject private var viewModel = PlayerViewModel()
    @EnvironmentObject private var pointsStore: PointsStore
    @EnvironmentObject private var episodeStore: EpisodeStore
    @EnvironmentObject private var aiAccount: AIAccountStore
    @State private var showEditor = false
    @State private var showAIAccount = false
    @State private var showPlaybackSettings = false
    @State private var isOpeningSample = false

    var body: some View {
        NavigationView {
            ZStack {
                AgoraBackgroundView()

                ScrollView(showsIndicators: false) {
                    VStack(spacing: 18) {
                        header
                        episodeEditorButton

                        if !hasUsableAI {
                            aiSetupCard
                        }

                        if hasConfiguredEpisode {
                            if !episodeStore.episode.audioURL.isFileURL {
                                PlayerView(viewModel: viewModel)
                            }

                            donationCard
                        } else {
                            emptyEpisodeCard
                            donationCard
                        }

                        pointsCard
                        legalLinks
                    }
                    .padding(.top, 20)
                    .padding(.bottom, 32)
                    .frame(maxWidth: 720)
                    .frame(maxWidth: .infinity)
                }
            }
            .navigationBarHidden(true)
            .episodeSaveErrorAlert(episodeStore, isSuppressed: showEditor)
            .sheet(isPresented: $showEditor) {
                // The editor supplies its own title, Done button and dismissal rules
                // through this NavigationStack's bar, so they stay put while scrolling.
                NavigationStack {
                    ScrollView {
                        PromptEditorView(episodeStore: episodeStore) { episodeID in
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
            .onReceive(NotificationCenter.default.publisher(for: .aiConnectionInvalidated)) { _ in
                aiAccount.invalidateConnection()
            }
            .onReceive(NotificationCenter.default.publisher(for: .agoraFreeCreditsUsedUp).receive(on: RunLoop.main)) { _ in
                aiAccount.markFreeCreditsUsedUp()
            }
            .alert("Free AI Credits Used Up", isPresented: Binding(
                get: { aiAccount.freeCreditsNoticePending && !showEditor && !showAIAccount && !showPlaybackSettings },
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
        .navigationViewStyle(.stack)
    }

    private var hasConfiguredEpisode: Bool {
        !episodeStore.episode.audioURL.isFileURL
    }

    private var hasUsableAI: Bool {
        aiAccount.isConnected
    }

    private var freeCreditsUsedUpExplanation: String {
        let covered = aiAccount.freeCreditsAllowanceUSD.map { "your first \(AgoraFreeCredits.formatted($0)) of" } ?? "your first"
        return "The Agora covered \(covered) AI usage, and those free credits are now used up. Connect your own AI account to keep analyzing episodes and grading answers. It takes about a minute."
    }

    private var aiSetupTitle: String {
        if aiAccount.canStartFreeCredits { return "Free AI Credits Included" }
        if aiAccount.freeCreditsUsedUp { return "Free AI Credits Used Up" }
        return "Connect Your AI"
    }

    private var aiSetupDetail: String {
        if aiAccount.canStartFreeCredits {
            return "The Agora covers your first AI usage, with no account or setup. Import a podcast to begin."
        }
        if aiAccount.freeCreditsUsedUp {
            return "The Agora's free AI credits for you are used up. Connect your own AI account to keep going. It takes about a minute."
        }
        return "Connect a personal AI provider account. The Agora is free and never sells credits or receives payment for AI usage."
    }

    private var episodeEditorButton: some View {
        Button {
            showEditor = true
        } label: {
            HStack(spacing: 12) {
                Image(systemName: hasConfiguredEpisode ? "slider.horizontal.3" : "plus.circle.fill")
                    .font(.system(size: 21, weight: .semibold))

                Text(hasConfiguredEpisode ? "Edit Episode & Prompts" : "Import a Podcast")
                    .font(AgoraTheme.buttonFont)

                Spacer()

                Image(systemName: "chevron.right")
                    .font(.system(size: 14, weight: .bold))
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 7)
        }
        .buttonStyle(AgoraPillButtonStyle())
        .padding(.horizontal, 16)
        .accessibilityHint(
            hasConfiguredEpisode
                ? "Opens episode details and prompt editing"
                : "Opens podcast import"
        )
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 10) {
            Text("AGORA\nINTERACTIVE PODCAST")
                .font(AgoraTheme.titleFont)
                .foregroundColor(AgoraTheme.ink)
                .lineLimit(2)
                .minimumScaleFactor(0.58)
                .lineSpacing(-4)
                .layoutPriority(1)

            Spacer()
            Button {
                showPlaybackSettings = true
            } label: {
                Image(systemName: "gearshape.fill")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundColor(AgoraTheme.accent)
                    .frame(width: 42, height: 42)
                    .background(Circle().fill(AgoraTheme.cardSurface))
            }
            .accessibilityLabel("Playback settings")

            Button {
                showAIAccount = true
            } label: {
                Image(systemName: hasUsableAI ? "brain.head.profile.fill" : "person.badge.key.fill")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundColor(AgoraTheme.accent)
                    .frame(width: 42, height: 42)
                    .background(Circle().fill(AgoraTheme.cardSurface))
            }
            .accessibilityLabel(hasUsableAI ? "AI access ready" : "Set up AI access")
        }
        .padding(.horizontal, 20)
    }

    private var aiSetupCard: some View {
        AgoraCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Image(systemName: aiAccount.canStartFreeCredits ? "gift.fill" : "person.badge.key.fill")
                        .foregroundColor(AgoraTheme.accent)
                    Text(aiSetupTitle)
                        .font(AgoraTheme.cardTitleFont)
                        .foregroundColor(AgoraTheme.ink)
                }
                Text(aiSetupDetail)
                    .font(AgoraTheme.bodyFont)
                    .foregroundColor(AgoraTheme.inkMuted)
                if aiAccount.canStartFreeCredits {
                    Button("Import a Podcast") {
                        showEditor = true
                    }
                    .buttonStyle(AgoraPillButtonStyle())
                    Button("Use My Own AI Instead") {
                        showAIAccount = true
                    }
                    .font(AgoraTheme.tagFont.weight(.semibold))
                    .foregroundColor(AgoraTheme.accent)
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

    private var emptyEpisodeCard: some View {
        AgoraCard {
            VStack(alignment: .leading, spacing: 10) {
                Text("Choose a podcast to begin")
                    .font(AgoraTheme.cardValueFont)
                    .foregroundColor(AgoraTheme.ink)
                Text("Import a podcast with your own AI account, or try a ready-made sample episode from Inside The Agora LA. The sample needs no AI account.")
                    .font(AgoraTheme.bodyFont)
                    .foregroundColor(AgoraTheme.inkMuted)
                    .fixedSize(horizontal: false, vertical: true)
                Button {
                    openSampleEpisode()
                } label: {
                    HStack {
                        Image(systemName: "play.circle.fill")
                        Text("Try the Sample Episode")
                        Spacer()
                    }
                }
                .buttonStyle(AgoraPillButtonStyle())
                .disabled(isOpeningSample)
                .accessibilityHint("Opens a sample episode with questions already prepared")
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
            } catch {
                episodeStore.saveError = "The sample episode could not be saved on this iPhone. Please try again."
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
                            .foregroundColor(AgoraTheme.ink)

                        Text("\(pointsStore.currentLevel.title) · \(pointsStore.totalPoints) points")
                            .font(AgoraTheme.tagFont)
                            .foregroundColor(AgoraTheme.inkMuted)

                        Text("View your training arc")
                            .font(AgoraTheme.bodyFont)
                            .foregroundColor(AgoraTheme.ink)
                    }

                    Spacer()

                    Image(systemName: pointsStore.currentLevel.icon)
                        .font(.system(size: 24, weight: .semibold))
                        .foregroundColor(AgoraTheme.accent)

                    Image(systemName: "chevron.right")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundColor(AgoraTheme.inkMuted)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Agora Points. \(pointsStore.currentLevel.title), \(pointsStore.totalPoints) points. View progress.")
        .padding(.horizontal, 16)
    }

    private var donationCard: some View {
        AgoraCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    Image(systemName: "heart.fill")
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundColor(AgoraTheme.accent)
                    Text("Keep the Public Square Open")
                        .font(AgoraTheme.cardTitleFont)
                        .foregroundColor(AgoraTheme.ink)
                    Spacer()
                    AgoraTag(text: "501(c)(3)")
                }

                Text("Donations support free public forums, educational resources, distinguished speakers, wider media access, and The Agora's long-term public-learning mission.")
                    .font(AgoraTheme.bodyFont)
                    .foregroundColor(AgoraTheme.inkMuted)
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
                    .font(AgoraTheme.tagFont)
                    .foregroundColor(AgoraTheme.inkMuted)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 16)
    }

    private var legalLinks: some View {
        HStack(spacing: 18) {
            Link("Privacy", destination: AppLinks.privacy)
            Link("Terms", destination: AppLinks.terms)
            Link("Support", destination: AppLinks.support)
        }
        .font(AgoraTheme.tagFont.weight(.semibold))
        .foregroundColor(AgoraTheme.inkMuted)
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
