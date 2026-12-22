import SwiftUI

/// First launch in Easy Mode: what the app does in three lines, and one way to start.
struct EasyStartCard: View {
    let isOpeningSample: Bool
    let onStart: () -> Void
    let onTrySample: () -> Void

    var body: some View {
        AgoraCard {
            VStack(alignment: .leading, spacing: 22) {
                Text("Podcasts that ask you questions")
                    .font(AgoraTheme.titleFont)
                    .foregroundStyle(AgoraTheme.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)

                VStack(alignment: .leading, spacing: 16) {
                    line("magnifyingglass", "Pick a podcast you like")
                    line("headphones", "Press play")
                    line("bubble.left.and.text.bubble.right", "Answer questions as you listen")
                }

                VStack(spacing: 12) {
                    Button("Get Started", action: onStart)
                        .buttonStyle(AgoraLargeButtonStyle())
                        .accessibilityHint("Opens a three-step setup")

                    Button(action: onTrySample) {
                        HStack(spacing: 8) {
                            if isOpeningSample { ProgressView() }
                            Text("Try a Sample First")
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(AgoraOutlineButtonStyle())
                    .disabled(isOpeningSample)
                    .accessibilityHint("Opens an episode of Inside The Agora LA with its questions ready")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 6)
        }
        .padding(.horizontal, 16)
    }

    private func line(_ symbol: String, _ text: String) -> some View {
        HStack(spacing: 14) {
            Image(systemName: symbol)
                .font(.title3.weight(.semibold))
                .foregroundStyle(AgoraTheme.accentText)
                .frame(width: 34)
                .accessibilityHidden(true)
            Text(text)
                .font(AgoraTheme.bodyFont)
                .foregroundStyle(AgoraTheme.ink)
        }
    }
}

/// Everything the listener has added: episodes still being prepared, then the ones ready to play.
struct EasyLibraryCard: View {
    @ObservedObject var episodeStore: EpisodeStore
    let isPlaying: Bool
    let onAdd: () -> Void
    let onListen: (UUID) -> Void

    @ObservedObject private var backlog = PodcastBacklogStore.shared
    @State private var pendingWork: EasyWork?
    @State private var showsAll = false
    @State private var removal: Removal?

    private static let leadingCount = 4

    private enum Removal: Identifiable {
        case episode(Episode)
        case queued(PodcastBacklogItem)

        var id: UUID {
            switch self {
            case .episode(let episode): return episode.id
            case .queued(let item): return item.id
            }
        }

        var title: String {
            switch self {
            case .episode(let episode): return episode.title
            case .queued(let item): return item.displayTitle
            }
        }
    }

    var body: some View {
        let unfinished = backlog.orderedItems.filter { $0.status != .complete }
        let episodes = episodeStore.savedEpisodes
        let visible = showsAll ? episodes : Array(episodes.prefix(Self.leadingCount))

        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("My Podcasts")
                    .font(AgoraTheme.cardValueFont)
                    .foregroundStyle(AgoraTheme.ink)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Button(action: onAdd) {
                    Label("Add", systemImage: "plus")
                }
                .buttonStyle(AgoraPillButtonStyle())
                .accessibilityLabel("Add podcasts")
            }

            ForEach(unfinished) { item in
                EasyQueueRow(item: item, artworkURL: item.artworkURL, isQueueRunning: backlog.isSubmitting) {
                    pendingWork = .prepare(item.id)
                }
                .contextMenu {
                    if !item.status.isActive {
                        Button("Remove", role: .destructive) { removal = .queued(item) }
                    }
                }
            }

            ForEach(visible) { episode in
                episodeRow(episode)
            }

            if episodes.count > Self.leadingCount {
                Button(showsAll ? "Show Fewer" : "Show All \(episodes.count)") {
                    withAnimation(.easeInOut(duration: 0.2)) { showsAll.toggle() }
                }
                .font(AgoraTheme.buttonFont)
                .foregroundStyle(AgoraTheme.accentText)
                .frame(maxWidth: .infinity)
                .agoraMinimumTapTarget()
            }
        }
        .padding(.horizontal, 16)
        .task {
            await episodeStore.loadLibraryIfNeeded()
            await backlog.followCloudJobs(episodeStore: episodeStore)
        }
        .easyAIReadiness(for: $pendingWork) { work in
            if case .prepare(let id) = work { backlog.prepareAgain(id, episodeStore: episodeStore) }
        }
        .confirmationDialog(
            removal.map { "Remove \u{201C}\($0.title)\u{201D}?" } ?? "",
            isPresented: Binding(get: { removal != nil }, set: { if !$0 { removal = nil } }),
            titleVisibility: .visible,
            presenting: removal
        ) { removal in
            Button("Remove", role: .destructive) { remove(removal) }
            Button("Keep", role: .cancel) {}
        } message: { removal in
            if case .episode = removal {
                Text("Its questions and your answers are deleted from this device.")
            }
        }
    }

    private func episodeRow(_ episode: Episode) -> some View {
        let isCurrent = episode.id == episodeStore.episode.id
        return Button {
            onListen(episode.id)
        } label: {
            AgoraCard(style: .row) {
                HStack(spacing: 14) {
                    EasyArtwork(url: episode.artworkURL, size: 56)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(episode.title)
                            .font(AgoraTheme.cardTitleFont)
                            .foregroundStyle(AgoraTheme.ink)
                            .easyLineLimit(2)
                        Text(EasySetupPlanner.episodeDetail(
                            date: nil,
                            duration: episode.durationSeconds,
                            questionCount: episode.prompts.count
                        ))
                        .font(AgoraTheme.footnoteFont)
                        .foregroundStyle(AgoraTheme.inkMuted)
                    }
                    .multilineTextAlignment(.leading)
                    Spacer(minLength: 8)
                    Image(systemName: isCurrent && isPlaying ? "pause.circle.fill" : "play.circle.fill")
                        .font(.title)
                        .foregroundStyle(AgoraTheme.accentText)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityHint(isCurrent && isPlaying ? "Pauses this episode" : "Plays this episode")
        .contextMenu {
            // The loaded episode can't be deleted from under the player.
            if !isCurrent {
                Button("Remove", role: .destructive) { removal = .episode(episode) }
            }
        }
    }

    private func remove(_ removal: Removal) {
        AgoraHaptics.warning()
        switch removal {
        case .episode(let episode):
            episodeStore.deleteSavedEpisode(id: episode.id)
            // Its queue entry goes too, so the same episode can be added again later.
            if let item = backlog.items.first(where: { $0.episodeID == episode.id }) {
                Task { await backlog.remove(item.id) }
            }
        case .queued(let item):
            Task { await backlog.remove(item.id) }
        }
    }
}

/// The donation request in one line, so it never competes with the main button.
struct EasySupportRow: View {
    var body: some View {
        Link(destination: AppLinks.paypalDonation) {
            AgoraCard(style: .row) {
                HStack(spacing: 12) {
                    Image(systemName: "heart.fill")
                        .font(.title3)
                        .foregroundStyle(AgoraTheme.accentText)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Donate to The Agora")
                            .font(AgoraTheme.cardTitleFont)
                            .foregroundStyle(AgoraTheme.ink)
                        Text("A 501(c)(3) nonprofit. Donations never unlock features.")
                            .font(AgoraTheme.footnoteFont)
                            .foregroundStyle(AgoraTheme.inkMuted)
                    }
                    .multilineTextAlignment(.leading)
                    Spacer(minLength: 8)
                    Image(systemName: "arrow.up.right")
                        .font(.footnote.weight(.bold))
                        .foregroundStyle(AgoraTheme.inkMuted)
                        .accessibilityHidden(true)
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityHint("Opens The Agora LA's PayPal page")
        .padding(.horizontal, 16)
    }
}
