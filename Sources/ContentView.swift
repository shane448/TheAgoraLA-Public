import SwiftUI

struct ContentView: View {
    @StateObject private var viewModel = PlayerViewModel()
    @EnvironmentObject private var pointsStore: PointsStore
    @EnvironmentObject private var episodeStore: EpisodeStore
    @EnvironmentObject private var aiAccount: AIAccountStore
    @EnvironmentObject private var updates: AppUpdates
    @Environment(\.scenePhase) private var scenePhase
    @State private var showEditor = false
    @State private var showAIAccount = false
    @State private var showPlaybackSettings = false
    @State private var showEasySetup = false
    @State private var showBacklog = false
    /// Counts episode changes made from the list, each of which scrolls back up to the player.
    @State private var episodeChanges = 0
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

                            // Never in the way of a question.
                            if let release = updates.offered, !viewModel.showPrompt {
                                AppUpdateCard(release: release)
                            }

                            home

                            if hasConfiguredEpisode { pointsCard }
                            EasySupportRow()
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
            .episodeSaveErrorAlert(episodeStore, isSuppressed: showEditor || showEasySetup || showBacklog)
            .sheet(isPresented: $showEditor) {
                // The editor supplies its own title, Done button and dismissal rules
                // through this NavigationStack's bar, so they stay put while scrolling.
                NavigationStack {
                    ScrollView {
                        PromptEditorView(episodeStore: episodeStore, showsImport: false) { episodeID in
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
                    .environmentObject(updates)
            }
            .sheet(isPresented: $showBacklog) {
                EasyBacklogView(episodeStore: episodeStore, onListen: listen, onDelete: delete)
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
                        && !showEditor && !showAIAccount && !showPlaybackSettings && !showEasySetup && !showBacklog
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
            .task(id: scenePhase) {
                switch scenePhase {
                case .active:
                    await updates.appBecameActive(quietly: true)
                case .background:
                    updates.scheduleBackgroundCheck()
                    #if DEBUG
                    updates.testNotification()
                    #endif
                default: break
                }
            }
        }
        .tint(AgoraTheme.accentText)
    }

    /// One thing to do at a time: start, then listen.
    @ViewBuilder
    private var home: some View {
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

        if hasConfiguredEpisode || !backlog.items.isEmpty || !episodeStore.archivedIDs.isEmpty {
            // Answers can't be graded without AI, so this one notice stays until it's fixed.
            if needsOwnAI { freeCreditsUsedCard }

            EasyLibraryCard(
                episodeStore: episodeStore,
                isPlaying: viewModel.isPlaying,
                onAdd: { showEasySetup = true },
                onListen: listen,
                onArchive: archive,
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

    /// Sets a podcast aside in the Backlog. When it's the one in the player, the next
    /// podcast is loaded, paused, and this one's place is kept.
    private func archive(episodeID: UUID) {
        episodeStore.archive(id: episodeID)
        viewModel.updateEpisode(episodeStore.episode)
    }

    private func delete(episodeID: UUID) {
        episodeStore.deleteSavedEpisode(id: episodeID)
        viewModel.updateEpisode(episodeStore.episode)
        EpisodeDownloads.shared.removeDownload(for: episodeID)
        viewModel.forgetProgress(for: episodeID)
    }

    private var hasConfiguredEpisode: Bool {
        !episodeStore.episode.audioURL.isFileURL
    }

    /// Free credits are spent and no account of the listener's own is connected.
    private var needsOwnAI: Bool {
        !aiAccount.isConnected && !aiAccount.canStartFreeCredits && aiAccount.freeCreditsUsedUp
    }

    private var freeCreditsUsedUpExplanation: String {
        "\(AgoraFreeCredits.usedUpMessage) It takes about a minute."
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 10) {
            // `minimumScaleFactor` cuts a two-line title off instead of shrinking it, so the
            // largest size that fits beside the buttons is chosen here.
            ViewThatFits(in: .horizontal) {
                ForEach([30, 27, 24, 22, 20, 18, 16, 14, 12] as [CGFloat], id: \.self) { size in
                    Text("AGORA\nINTERACTIVE PODCAST")
                        .font(AgoraTheme.headerTitleFont(size: size))
                        .lineSpacing(-4)
                        .fixedSize()
                }
            }
            .foregroundStyle(AgoraTheme.ink)
            .layoutPriority(1)

            Spacer(minLength: 0)
            headerButton("Backlog", symbol: "archivebox.fill", symbolColor: AgoraTheme.ink, fill: AgoraTheme.archive) {
                showBacklog = true
            }
            .accessibilityValue("\(episodeStore.archivedIDs.count) podcast\(episodeStore.archivedIDs.count == 1 ? "" : "s")")
            .accessibilityHint("Opens the podcasts you archived")
            headerButton("Settings", symbol: "gearshape.fill", symbolColor: AgoraTheme.accentText, fill: AgoraTheme.cardSurface) {
                showPlaybackSettings = true
            }
        }
        // Like a system title bar: past this size the title and labels would be cut off.
        // Holding a button shows it enlarged instead.
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .padding(.horizontal, 20)
    }

    private func headerButton(
        _ title: String,
        symbol: String,
        symbolColor: Color,
        fill: Color,
        action: @escaping () -> Void
    ) -> some View {
        // Two buttons share the header with the title, so they stop growing before it's squeezed out.
        let size = min(headerButtonSize, 60)
        return Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: symbol)
                    .font(.headline)
                    .foregroundStyle(symbolColor)
                    .frame(width: size, height: size)
                    .background(Circle().fill(fill))
                Text(title)
                    .font(AgoraTheme.tagFont)
                    .foregroundStyle(AgoraTheme.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .frame(maxWidth: size + 8)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityShowsLargeContentViewer { Label(title, systemImage: symbol) }
    }

    private struct AppUpdateCard: View {
        let release: AppRelease
        @EnvironmentObject private var updates: AppUpdates

        var body: some View {
            AgoraCard {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Image(systemName: "arrow.down.app.fill")
                            .foregroundStyle(AgoraTheme.accentText)
                            .accessibilityHidden(true)
                        Text("A New Version Is Ready")
                            .font(AgoraTheme.cardTitleFont)
                            .foregroundStyle(AgoraTheme.ink)
                    }
                    Text("Version \(release.version) of \(AppUpdates.appName) is on the App Store.")
                        .font(AgoraTheme.bodyFont)
                        .foregroundStyle(AgoraTheme.inkMuted)
                    HStack(spacing: 18) {
                        Button("Update") { updates.openAppStore() }
                            .buttonStyle(AgoraPillButtonStyle())
                        Button("Not Now") { updates.notNow() }
                            .font(AgoraTheme.buttonFont)
                            .foregroundStyle(AgoraTheme.accentText)
                            .agoraMinimumTapTarget()
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 16)
        }
    }

    private var freeCreditsUsedCard: some View {
        AgoraCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Image(systemName: "person.badge.key.fill")
                        .foregroundStyle(AgoraTheme.accentText)
                        .accessibilityHidden(true)
                    Text("Free Credits Used")
                        .font(AgoraTheme.cardTitleFont)
                        .foregroundStyle(AgoraTheme.ink)
                }
                Text(freeCreditsUsedUpExplanation)
                    .font(AgoraTheme.bodyFont)
                    .foregroundStyle(AgoraTheme.inkMuted)
                Button("Connect My AI") {
                    showAIAccount = true
                }
                .buttonStyle(AgoraPillButtonStyle())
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
        .environmentObject(AppUpdates.shared)
}
#endif
