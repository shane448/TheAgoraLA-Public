import SwiftUI

/// What the listener has chosen so far, kept apart from the screens so going back
/// never loses a choice.
@MainActor
final class EasySetupModel: ObservableObject {
    enum Step: Int, CaseIterable {
        case podcasts = 1
        case episodes
        case questions
    }

    struct Pick: Identifiable {
        enum Source {
            case show(PodcastCatalogShow)
            case link(URL)
        }

        enum Loading {
            case loading, ready, failed
        }

        let source: Source
        var loading: Loading
        var episodes: [PodcastCatalogEpisode] = []
        var episode: PodcastCatalogEpisode?

        var id: String { Self.id(for: source) }

        static func id(for source: Source) -> String {
            switch source {
            case .show(let show): return "show-\(show.id)"
            case .link(let url): return "link-\(PodcastSourceParser.identity(for: url))"
            }
        }

        var title: String {
            switch source {
            case .show(let show): return show.title
            case .link(let url): return url.host?.replacingOccurrences(of: "www.", with: "") ?? "Podcast link"
            }
        }

        var artworkURL: URL? {
            if case .show(let show) = source { return show.artworkURL }
            return nil
        }

        var selection: PodcastSearchSelection? {
            guard case .show(let show) = source, let feedURL = show.feedURL, let episode else { return nil }
            return PodcastSearchSelection(feedURL: feedURL, guid: episode.guid, title: episode.title)
        }

        var link: URL? {
            if case .link(let url) = source { return url }
            return nil
        }

        var isUsable: Bool { selection != nil || link != nil }
    }

    /// One episode handed to the queue, with the show's artwork to show until the
    /// episode's own arrives.
    struct QueuedEpisode: Identifiable {
        let id: UUID
        let artworkURL: URL?
    }

    @Published var step: Step = .podcasts
    @Published var searchText = ""
    @Published private(set) var results: [PodcastCatalogShow] = []
    @Published private(set) var popular: [PodcastCatalogShow] = []
    @Published private(set) var isSearching = false
    @Published private(set) var isLoadingPopular = false
    @Published private(set) var searchMessage = ""
    @Published private(set) var picks: [Pick] = []
    @Published var maximumPodcasts = EasySetupPlanner.maximumPodcasts(onFreeCredits: true)
    @Published private(set) var queued: [QueuedEpisode] = []

    private let service = PodcastImportService()

    var isFull: Bool { picks.count >= maximumPodcasts }
    var isLoadingEpisodes: Bool { picks.contains { $0.loading == .loading } }
    var usablePicks: [Pick] { picks.filter(\.isUsable) }

    var trimmedSearchText: String {
        searchText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// A link pasted into the search field, so there is no separate screen for links.
    var pastedLink: URL? { PodcastSourceParser.urls(in: searchText).first }

    func loadPopularShows() async {
        guard popular.isEmpty, !isLoadingPopular else { return }
        isLoadingPopular = true
        defer { isLoadingPopular = false }
        // Suggestions are a convenience: without them, search still works.
        popular = (try? await service.popularShows()) ?? []
    }

    /// Runs for each change to the search text; the calling task is cancelled by the next one.
    func search() async {
        if let link = pastedLink {
            await findShow(at: link)
            return
        }
        let term = trimmedSearchText
        guard term.count >= 2 else {
            results = []
            searchMessage = ""
            isSearching = false
            return
        }
        isSearching = true
        searchMessage = ""
        try? await Task.sleep(nanoseconds: 350_000_000)
        guard !Task.isCancelled else { return }
        do {
            let found = try await service.searchShows(term: term).filter { $0.feedURL != nil }
            guard !Task.isCancelled else { return }
            results = found
            searchMessage = found.isEmpty ? "No podcasts found. Try the show's full name." : ""
        } catch {
            guard !Task.isCancelled else { return }
            results = []
            searchMessage = "Search isn't working right now. Check your connection and try again."
        }
        isSearching = false
    }

    /// Lists the show behind a pasted show link. Any other link is offered as it is.
    private func findShow(at link: URL) async {
        results = []
        searchMessage = ""
        guard let id = EasySetupPlanner.appleShowID(in: link) else {
            isSearching = false
            return
        }
        isSearching = true
        let show = try? await service.show(appleID: id)
        guard !Task.isCancelled else { return }
        results = show.map { [$0] } ?? []
        isSearching = false
    }

    func isPicked(_ source: Pick.Source) -> Bool {
        let id = Pick.id(for: source)
        return picks.contains { $0.id == id }
    }

    func toggle(_ source: Pick.Source) {
        let id = Pick.id(for: source)
        if picks.contains(where: { $0.id == id }) {
            picks.removeAll { $0.id == id }
            AgoraHaptics.selection()
            return
        }
        guard !isFull else {
            AgoraHaptics.warning()
            return
        }
        switch source {
        case .show:
            picks.append(Pick(source: source, loading: .loading))
            // Loaded right away, so the next screen is usually ready before it opens.
            Task { await loadEpisodes(for: id) }
        case .link:
            picks.append(Pick(source: source, loading: .ready))
        }
        AgoraHaptics.selection()
    }

    func remove(_ id: String) {
        picks.removeAll { $0.id == id }
        if picks.isEmpty { step = .podcasts }
    }

    func loadEpisodes(for id: String) async {
        guard let index = picks.firstIndex(where: { $0.id == id }),
              case .show(let show) = picks[index].source,
              let feedURL = show.feedURL else { return }
        picks[index].loading = .loading
        let episodes = (try? await service.episodes(inFeed: feedURL)) ?? []
        // The listener may have removed the show while its feed was loading.
        guard let index = picks.firstIndex(where: { $0.id == id }) else { return }
        picks[index].episodes = EasySetupPlanner.newestFirst(episodes)
        picks[index].episode = EasySetupPlanner.suggestedEpisode(in: episodes)
        picks[index].loading = episodes.isEmpty ? .failed : .ready
    }

    func choose(_ episode: PodcastCatalogEpisode, for id: String) {
        guard let index = picks.firstIndex(where: { $0.id == id }) else { return }
        picks[index].episode = episode
        AgoraHaptics.selection()
    }

    /// Hands the chosen episodes to the shared queue and moves to the last step.
    func addQuestions(using backlog: PodcastBacklogStore, episodeStore: EpisodeStore) {
        let chosen = usablePicks
        guard !chosen.isEmpty else { return }
        _ = backlog.addBrowsedEpisodes(chosen.compactMap(\.selection))
        let links = chosen.compactMap(\.link)
        if !links.isEmpty { backlog.addLinks(from: links.map(\.absoluteString)) }
        queued = chosen.compactMap { pick in
            guard let item = pick.selection.flatMap(backlog.item(for:)) ?? pick.link.flatMap(backlog.item(forLink:)) else { return nil }
            // Adding a podcast that was archived brings it back.
            episodeStore.restore(id: item.episodeID)
            return QueuedEpisode(id: item.id, artworkURL: pick.artworkURL)
        }
        step = .questions
        Task { await backlog.startAll(episodeStore: episodeStore, retryingFailures: false) }
    }
}

/// Setup from start to finish in three steps: pick podcasts, check the episodes, and wait
/// while the questions are written. Each screen asks one thing and has one main button.
struct EasySetupView: View {
    @ObservedObject var episodeStore: EpisodeStore
    /// Called with the saved episode to play once the listener taps Start Listening.
    let onListen: (UUID) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @EnvironmentObject private var aiAccount: AIAccountStore
    @ObservedObject private var backlog = PodcastBacklogStore.shared
    @StateObject private var model = EasySetupModel()
    @State private var pendingWork: EasyWork?
    @State private var changingPick: EasySetupModel.Pick?
    @FocusState private var isSearchFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            topBar
            Group {
                switch model.step {
                case .podcasts: podcastsStep
                case .episodes: episodesStep
                case .questions: questionsStep
                }
            }
            .transition(.opacity)
        }
        .frame(maxWidth: 720)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(AgoraBackgroundView())
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: model.step)
        .tint(AgoraTheme.accentText)
        .onAppear { updatePickLimit() }
        .onValueChange(of: aiAccount.isConnected) { _ in updatePickLimit() }
        .task { await model.loadPopularShows() }
        .task(id: model.searchText) { await model.search() }
        .easyAIReadiness(for: $pendingWork) { work in
            switch work {
            case .addPicks: model.addQuestions(using: backlog, episodeStore: episodeStore)
            case .prepare(let id): backlog.prepareAgain(id, episodeStore: episodeStore)
            case .addQuestions(let id): backlog.addQuestions(to: id, episodeStore: episodeStore)
            }
        }
        .sheet(item: $changingPick) { pick in
            EasyEpisodeList(pick: pick) { episode in
                model.choose(episode, for: pick.id)
            }
        }
        .episodeSaveErrorAlert(episodeStore)
    }

    // MARK: - Frame

    private var topBar: some View {
        VStack(spacing: 14) {
            HStack {
                if model.step == .episodes {
                    Button {
                        model.step = .podcasts
                    } label: {
                        Label("Back", systemImage: "chevron.left")
                            .labelStyle(.titleAndIcon)
                    }
                    .disabled(pendingWork != nil)
                }
                Spacer()
                Button("Close") { dismiss() }
                    .accessibilityHint(model.step == .questions ? "Your questions keep being added" : "Leaves setup")
            }
            .font(AgoraTheme.cardTitleFont)
            .foregroundStyle(AgoraTheme.accentText)
            .frame(minHeight: 44)

            HStack(spacing: 6) {
                ForEach(EasySetupModel.Step.allCases, id: \.rawValue) { step in
                    Capsule()
                        .fill(step.rawValue <= model.step.rawValue ? AgoraTheme.accentText : AgoraTheme.progressTrack)
                        .frame(height: 5)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Step \(model.step.rawValue) of \(EasySetupModel.Step.allCases.count)")
        }
        .padding(.horizontal, 20)
        .padding(.top, 6)
    }

    private func heading(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(AgoraTheme.titleFont)
                .foregroundStyle(AgoraTheme.ink)
                .accessibilityAddTraits(.isHeader)
            Text(detail)
                .font(AgoraTheme.bodyFont)
                .foregroundStyle(AgoraTheme.inkMuted)
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func stepLayout<Content: View, Action: View>(
        @ViewBuilder content: () -> Content,
        @ViewBuilder action: () -> Action
    ) -> some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 20, content: content)
                .padding(.horizontal, 20)
                .padding(.top, 22)
                .padding(.bottom, 24)
        }
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .bottom) {
            // Hidden while typing, so search results have room above the keyboard.
            if !isSearchFocused {
                VStack(spacing: 10, content: action)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 12)
                    .frame(maxWidth: .infinity)
                    .background(
                        AgoraTheme.cardSurface
                            .shadow(color: AgoraTheme.shadow.opacity(0.5), radius: 10, y: -2)
                            .ignoresSafeArea()
                    )
            }
        }
    }

    private func updatePickLimit() {
        model.maximumPodcasts = EasySetupPlanner.maximumPodcasts(
            onFreeCredits: aiAccount.isUsingFreeCredits || aiAccount.canStartFreeCredits
        )
    }

    // MARK: - Step 1: podcasts

    private var podcastsStep: some View {
        stepLayout {
            heading("Pick your podcasts", "Choose up to \(model.maximumPodcasts). You can add more later.")
            searchField

            if let link = model.pastedLink, model.results.isEmpty, !model.isSearching {
                EasyShowRow(
                    title: "Use this link",
                    detail: link.host ?? link.absoluteString,
                    artworkURL: nil,
                    symbol: "link",
                    isPicked: model.isPicked(.link(link)),
                    isDisabled: model.isFull
                ) { model.toggle(.link(link)) }
            } else if model.trimmedSearchText.count >= 2 {
                searchResults
            } else {
                popularShows
            }
        } action: {
            if !model.picks.isEmpty { pickedStrip }
            Button("Next") {
                isSearchFocused = false
                model.step = .episodes
            }
            .buttonStyle(AgoraLargeButtonStyle())
            .disabled(model.picks.isEmpty)
        }
    }

    private var searchField: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(AgoraTheme.inkMuted)
                .accessibilityHidden(true)
            TextField("Search for a podcast", text: $model.searchText)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .focused($isSearchFocused)
                .accessibilityHint("You can also paste a podcast link")
            if !model.searchText.isEmpty {
                Button {
                    model.searchText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(AgoraTheme.inkMuted)
                        .frame(width: 30, height: 30)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
        }
        .frame(minHeight: 30)
        .agoraFieldStyle()
    }

    @ViewBuilder
    private var searchResults: some View {
        if model.isSearching && model.results.isEmpty {
            ProgressView()
                .frame(maxWidth: .infinity)
                .padding(.top, 20)
                .accessibilityLabel("Searching")
        } else if !model.searchMessage.isEmpty {
            Text(model.searchMessage)
                .font(AgoraTheme.bodyFont)
                .foregroundStyle(AgoraTheme.inkMuted)
        } else {
            LazyVStack(spacing: 10) {
                ForEach(model.results) { show in
                    EasyShowRow(
                        title: show.title,
                        detail: show.author,
                        artworkURL: show.artworkURL,
                        isPicked: model.isPicked(.show(show)),
                        isDisabled: model.isFull
                    ) {
                        isSearchFocused = false
                        model.toggle(.show(show))
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var popularShows: some View {
        if model.isLoadingPopular {
            ProgressView()
                .frame(maxWidth: .infinity)
                .padding(.top, 20)
                .accessibilityLabel("Loading popular podcasts")
        } else if !model.popular.isEmpty {
            Text("Popular on Apple Podcasts")
                .font(AgoraTheme.cardTitleFont)
                .foregroundStyle(AgoraTheme.ink)
                .accessibilityAddTraits(.isHeader)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 100, maximum: 160), spacing: 14, alignment: .top)], spacing: 18) {
                ForEach(model.popular) { show in
                    EasyShowTile(
                        show: show,
                        isPicked: model.isPicked(.show(show)),
                        isDisabled: model.isFull
                    ) { model.toggle(.show(show)) }
                }
            }
        }
    }

    /// Keeps choices in view after a new search replaces the list they came from.
    private var pickedStrip: some View {
        HStack(spacing: 8) {
            ForEach(model.picks) { pick in
                Button {
                    model.remove(pick.id)
                } label: {
                    EasyArtwork(url: pick.artworkURL, size: 44, symbol: pick.link == nil ? "waveform" : "link")
                        .overlay(alignment: .topTrailing) {
                            Image(systemName: "xmark.circle.fill")
                                .font(.footnote)
                                .symbolRenderingMode(.palette)
                                .foregroundStyle(AgoraTheme.inkOnAccent, AgoraTheme.ink)
                                .offset(x: 5, y: -5)
                        }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Remove \(pick.title)")
            }
            Spacer()
            Text("\(model.picks.count) of \(model.maximumPodcasts)")
                .font(AgoraTheme.footnoteFont.weight(.semibold))
                .foregroundStyle(AgoraTheme.inkMuted)
                .accessibilityLabel("\(model.picks.count) of \(model.maximumPodcasts) chosen")
        }
    }

    // MARK: - Step 2: episodes

    private var episodesStep: some View {
        stepLayout {
            heading(
                "Check your episodes",
                model.picks.contains { $0.link == nil } ? "We picked a recent one from each show." : "Next, we'll add your questions."
            )
            VStack(spacing: 12) {
                ForEach(model.picks) { pick in
                    episodeCard(for: pick)
                }
            }
        } action: {
            if needsOwnAI {
                Text("Your free AI credits are used. You'll connect your own AI next.")
                    .font(AgoraTheme.footnoteFont)
                    .foregroundStyle(AgoraTheme.inkMuted)
                    .multilineTextAlignment(.center)
            }
            Button {
                pendingWork = .addPicks
            } label: {
                if pendingWork != nil {
                    ProgressView().tint(AgoraTheme.inkOnAccent)
                } else {
                    Text("Add My Questions")
                }
            }
            .buttonStyle(AgoraLargeButtonStyle())
            .disabled(model.isLoadingEpisodes || model.usablePicks.isEmpty || pendingWork != nil)
        }
    }

    private var needsOwnAI: Bool {
        aiAccount.freeCreditsUsedUp && !aiAccount.isConnected
    }

    private func episodeCard(for pick: EasySetupModel.Pick) -> some View {
        AgoraCard(style: .row) {
            HStack(alignment: .top, spacing: 14) {
                EasyArtwork(url: pick.artworkURL, size: 64, symbol: pick.link == nil ? "waveform" : "link")
                VStack(alignment: .leading, spacing: 4) {
                    Text(pick.title)
                        .font(AgoraTheme.footnoteFont)
                        .foregroundStyle(AgoraTheme.inkMuted)
                        .lineLimit(1)
                    switch pick.loading {
                    case .loading:
                        ProgressView()
                            .padding(.top, 4)
                            .accessibilityLabel("Loading episodes")
                    case .failed:
                        Text("We couldn't open this show.")
                            .font(AgoraTheme.cardTitleFont)
                            .foregroundStyle(AgoraTheme.ink)
                        HStack(spacing: 20) {
                            textButton("Try Again") { Task { await model.loadEpisodes(for: pick.id) } }
                            textButton("Remove") { model.remove(pick.id) }
                        }
                    case .ready:
                        Text(pick.episode?.title ?? "The episode at your link")
                            .font(AgoraTheme.cardTitleFont)
                            .foregroundStyle(AgoraTheme.ink)
                            .easyLineLimit(3)
                            .fixedSize(horizontal: false, vertical: true)
                        if let episode = pick.episode {
                            Text(EasySetupPlanner.episodeDetail(date: episode.releaseDate, duration: episode.durationSeconds))
                                .font(AgoraTheme.footnoteFont)
                                .foregroundStyle(AgoraTheme.inkMuted)
                            if EasySetupPlanner.isLong(episode) {
                                Text("Long episodes take more time and AI credits.")
                                    .font(AgoraTheme.footnoteFont)
                                    .foregroundStyle(AgoraTheme.accentText)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            textButton("Change Episode") { changingPick = pick }
                                .accessibilityLabel("Change episode of \(pick.title)")
                        }
                    }
                }
                Spacer(minLength: 0)
            }
        }
    }

    private func textButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .font(AgoraTheme.buttonFont)
            .foregroundStyle(AgoraTheme.accentText)
            .agoraMinimumTapTarget()
            .disabled(pendingWork != nil)
    }

    // MARK: - Step 3: questions

    private var queueItems: [(item: PodcastBacklogItem, artworkURL: URL?)] {
        model.queued.compactMap { queued in
            backlog.item(with: queued.id).map { ($0, $0.artworkURL ?? queued.artworkURL) }
        }
    }

    private var questionsStep: some View {
        let items = queueItems
        let ready = items.filter { $0.item.status == .complete }
        let isFinished = items.allSatisfy { $0.item.status == .complete || $0.item.status == .failed }

        return stepLayout {
            if !isFinished {
                heading("Adding your questions", "This takes a few minutes. Keep the app open.")
            } else if ready.isEmpty {
                heading("That didn't work", "Tap an episode to try again.")
            } else {
                heading("You're all set", "Press play. We'll pause to ask you questions along the way.")
            }

            VStack(spacing: 12) {
                ForEach(items, id: \.item.id) { entry in
                    EasyQueueRow(item: entry.item, artworkURL: entry.artworkURL, isQueueRunning: backlog.isSubmitting) {
                        pendingWork = .prepare(entry.item.id)
                    }
                }
            }
        } action: {
            Button("Start Listening") {
                guard let episodeID = ready.first?.item.episodeID else { return }
                dismiss()
                onListen(episodeID)
            }
            .buttonStyle(AgoraLargeButtonStyle())
            .disabled(ready.isEmpty)

            if !isFinished {
                Button("Go to Home While We Work") { dismiss() }
                    .font(AgoraTheme.buttonFont)
                    .foregroundStyle(AgoraTheme.accentText)
                    .agoraMinimumTapTarget()
            }
        }
        .onValueChange(of: ready.count) { count in
            if count > 0 { AgoraHaptics.success() }
        }
    }
}

// MARK: - Getting AI ready

/// Work that needs AI, held until permission, credits and an account are settled.
enum EasyWork: Equatable {
    case addPicks
    case prepare(UUID)
    /// Writes questions for a saved episode that has none.
    case addQuestions(UUID)
}

extension View {
    /// Settles everything AI work needs, in order and only when it's needed: permission,
    /// then The Agora's free credits, then the listener's own account. `work` is cleared
    /// when it starts or when the listener backs out.
    func easyAIReadiness(
        for work: Binding<EasyWork?>,
        onReady: @escaping (EasyWork) -> Void
    ) -> some View {
        modifier(EasyAIReadiness(work: work, onReady: onReady))
    }
}

private struct EasyAIReadiness: ViewModifier {
    @Binding var work: EasyWork?
    let onReady: (EasyWork) -> Void

    @EnvironmentObject private var aiAccount: AIAccountStore
    @State private var showConsent = false
    @State private var showAIAccount = false

    func body(content: Content) -> some View {
        content
            .onValueChange(of: work) { work in
                if work != nil { advance() }
            }
            .aiProcessingConsent(isPresented: $showConsent, allowTitle: "Allow & Continue", onAllow: {
                aiAccount.allowsAIProcessing = true
                Task { @MainActor in
                    await Task.yield()
                    advance()
                }
            }, onCancel: { work = nil })
            .sheet(isPresented: $showAIAccount, onDismiss: {
                if aiAccount.isConnected, aiAccount.allowsAIProcessing {
                    advance()
                } else {
                    work = nil
                }
            }) {
                AIAccountView()
                    .environmentObject(aiAccount)
            }
    }

    private func advance() {
        guard let current = work else { return }
        switch AIProcessingConsent.nextStep(
            isConnected: aiAccount.isConnected,
            allowsProcessing: aiAccount.allowsAIProcessing,
            freeCreditsAvailable: aiAccount.canStartFreeCredits
        ) {
        case .askPermission:
            showConsent = true
        case .startFreeCredits:
            Task { @MainActor in
                do {
                    try await aiAccount.startFreeCredits()
                    advance()
                } catch {
                    // AI Setup explains why and offers the listener's own account.
                    showAIAccount = true
                }
            }
        case .connectAccount:
            showAIAccount = true
        case .analyze:
            work = nil
            onReady(current)
        }
    }
}

extension PodcastBacklogStore {
    /// Reruns one episode that failed or was interrupted, without touching the others.
    func prepareAgain(_ id: UUID, episodeStore: EpisodeStore) {
        if let item = item(with: id) { episodeStore.restore(id: item.episodeID) }
        retry(id)
        Task { await startAll(episodeStore: episodeStore, retryingFailures: false) }
    }

    func addQuestions(to episodeID: UUID, episodeStore: EpisodeStore) {
        guard let episode = episodeStore.savedEpisodes.first(where: { $0.id == episodeID }) else { return }
        episodeStore.restore(id: episodeID)
        Task {
            _ = await queueQuestions(for: episode)
            await startAll(episodeStore: episodeStore, retryingFailures: false)
        }
    }
}

// MARK: - Pieces

private struct EasyLineLimit: ViewModifier {
    let limit: Int
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    func body(content: Content) -> some View {
        content.lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : limit)
    }
}

extension View {
    /// Keeps titles tidy at normal sizes without cutting them off at the largest text sizes.
    func easyLineLimit(_ limit: Int) -> some View {
        modifier(EasyLineLimit(limit: limit))
    }
}

struct EasyArtwork: View {
    let url: URL?
    let size: CGFloat
    var symbol = "waveform"

    var body: some View {
        Group {
            if let url {
                PodcastArtwork(url: url, size: size)
            } else {
                Image(systemName: symbol)
                    .font(.system(size: size * 0.36, weight: .semibold))
                    .foregroundStyle(AgoraTheme.accentText)
                    .frame(width: size, height: size)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(AgoraTheme.accent.opacity(0.16))
                    )
            }
        }
        .accessibilityHidden(true)
    }
}

private struct EasyPickMark: View {
    let isPicked: Bool

    var body: some View {
        Image(systemName: isPicked ? "checkmark.circle.fill" : "plus.circle")
            .font(.title2.weight(.semibold))
            .symbolRenderingMode(.palette)
            .foregroundStyle(isPicked ? AgoraTheme.inkOnAccent : AgoraTheme.accentText, AgoraTheme.accentText)
            .accessibilityHidden(true)
    }
}

private struct EasyShowTile: View {
    let show: PodcastCatalogShow
    let isPicked: Bool
    let isDisabled: Bool
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            VStack(alignment: .leading, spacing: 6) {
                AsyncImage(url: show.artworkURL) { phase in
                    if case .success(let image) = phase {
                        image.resizable().scaledToFill()
                    } else {
                        AgoraTheme.tagBackground
                    }
                }
                .aspectRatio(1, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay {
                    if isPicked {
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(AgoraTheme.accentText, lineWidth: 4)
                    }
                }
                .overlay(alignment: .bottomTrailing) {
                    if isPicked { EasyPickMark(isPicked: true).padding(8) }
                }

                Text(show.title)
                    .font(AgoraTheme.footnoteFont.weight(.semibold))
                    .foregroundStyle(AgoraTheme.ink)
                    .easyLineLimit(2)
                    .multilineTextAlignment(.leading)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(isDisabled && !isPicked ? 0.4 : 1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(show.title)
        .accessibilityAddTraits(isPicked ? [.isButton, .isSelected] : .isButton)
    }
}

private struct EasyShowRow: View {
    let title: String
    let detail: String?
    let artworkURL: URL?
    var symbol = "waveform"
    let isPicked: Bool
    let isDisabled: Bool
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            AgoraCard(style: .row) {
                HStack(spacing: 12) {
                    EasyArtwork(url: artworkURL, size: 56, symbol: symbol)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(title)
                            .font(AgoraTheme.cardTitleFont)
                            .foregroundStyle(AgoraTheme.ink)
                            .easyLineLimit(2)
                        if let detail {
                            Text(detail)
                                .font(AgoraTheme.footnoteFont)
                                .foregroundStyle(AgoraTheme.inkMuted)
                                .lineLimit(1)
                        }
                    }
                    .multilineTextAlignment(.leading)
                    Spacer(minLength: 8)
                    EasyPickMark(isPicked: isPicked)
                }
            }
        }
        .buttonStyle(.plain)
        .opacity(isDisabled && !isPicked ? 0.4 : 1)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isPicked ? [.isButton, .isSelected] : .isButton)
    }
}

/// One episode on its way to being ready. A stopped one can be tapped to try again.
struct EasyQueueRow: View {
    let item: PodcastBacklogItem
    let artworkURL: URL?
    let isQueueRunning: Bool
    let onRetry: () -> Void

    private var canRetry: Bool {
        item.status == .failed || (item.status == .waiting && !isQueueRunning)
    }

    private var statusText: String {
        switch item.status {
        case .waiting: return isQueueRunning ? "Up next" : "Paused. Tap to finish."
        case .resolving: return "Getting the episode"
        case .submitting, .queued: return "Getting started"
        case .processing: return EasySetupPlanner.progressText(for: item.errorMessage)
        case .complete: return "Ready"
        case .failed: return "Didn't finish. Tap to try again."
        }
    }

    var body: some View {
        Button(action: onRetry) {
            AgoraCard(style: .row) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 14) {
                        EasyArtwork(url: artworkURL, size: 56)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(item.displayTitle)
                                .font(AgoraTheme.cardTitleFont)
                                .foregroundStyle(AgoraTheme.ink)
                                .easyLineLimit(2)
                            Text(statusText)
                                .font(AgoraTheme.footnoteFont.weight(.semibold))
                                .monospacedDigit()
                                .foregroundStyle(item.status == .failed ? AgoraTheme.destructiveText : AgoraTheme.accentText)
                        }
                        .multilineTextAlignment(.leading)
                        Spacer(minLength: 8)
                        statusIcon
                    }
                    if item.status == .failed, let reason = item.errorMessage, !reason.isEmpty {
                        Text(reason)
                            .font(AgoraTheme.footnoteFont)
                            .foregroundStyle(AgoraTheme.inkMuted)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        .buttonStyle(.plain)
        .allowsHitTesting(canRetry)
        .accessibilityElement(children: .combine)
        .accessibilityRemoveTraits(canRetry ? [] : .isButton)
    }

    @ViewBuilder
    private var statusIcon: some View {
        switch item.status {
        case .complete:
            Image(systemName: "checkmark.circle.fill")
                .font(.title2)
                .foregroundStyle(AgoraTheme.accentText)
        case .failed:
            Image(systemName: "arrow.clockwise.circle.fill")
                .font(.title2)
                .foregroundStyle(AgoraTheme.destructiveText)
        case .waiting:
            Image(systemName: canRetry ? "play.circle.fill" : "clock")
                .font(.title2)
                .foregroundStyle(AgoraTheme.accentText)
        case .resolving, .submitting, .queued, .processing:
            ProgressView().tint(AgoraTheme.accentText)
        }
    }
}

private struct EasyEpisodeList: View {
    let pick: EasySetupModel.Pick
    let onChoose: (PodcastCatalogEpisode) -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(spacing: 10) {
                    ForEach(pick.episodes) { episode in
                        Button {
                            onChoose(episode)
                            dismiss()
                        } label: {
                            AgoraCard(style: .row) {
                                HStack(spacing: 12) {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(episode.title)
                                            .font(AgoraTheme.cardTitleFont)
                                            .foregroundStyle(AgoraTheme.ink)
                                            .easyLineLimit(3)
                                        Text(EasySetupPlanner.episodeDetail(date: episode.releaseDate, duration: episode.durationSeconds))
                                            .font(AgoraTheme.footnoteFont)
                                            .foregroundStyle(AgoraTheme.inkMuted)
                                    }
                                    .multilineTextAlignment(.leading)
                                    Spacer(minLength: 8)
                                    if episode.id == pick.episode?.id { EasyPickMark(isPicked: true) }
                                }
                            }
                        }
                        .buttonStyle(.plain)
                        .accessibilityElement(children: .combine)
                        .accessibilityAddTraits(episode.id == pick.episode?.id ? [.isButton, .isSelected] : .isButton)
                    }
                }
                .padding(16)
                .frame(maxWidth: 720)
                .frame(maxWidth: .infinity)
            }
            .background(AgoraBackgroundView())
            .navigationTitle(pick.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
        .tint(AgoraTheme.accentText)
    }
}
