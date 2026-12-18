import SwiftUI
import Foundation

/// One episode picked while browsing: its show's feed plus the GUID that
/// identifies it inside that feed.
struct PodcastSearchSelection: Identifiable, Hashable {
    let feedURL: URL
    let guid: String?
    let title: String

    var id: String { "\(feedURL.absoluteString)#\(guid ?? title)" }
}

/// Browse Apple's public podcast catalog without leaving the app. Picking an
/// episode hands its feed and GUID back to the caller, which then travels the
/// same import path a pasted link does.
struct PodcastSearchView: View {
    enum SelectionMode {
        /// Tapping an episode picks it and closes the sheet.
        case single
        /// Episodes accumulate until the caller's list is committed.
        case multiple
    }

    var mode: SelectionMode = .single
    /// Receives one episode in `.single` mode, or the whole batch in `.multiple`.
    let onSelect: ([PodcastSearchSelection]) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var searchText = ""
    @State private var shows: [PodcastCatalogShow] = []
    @State private var isSearching = false
    @State private var hasSearched = false
    @State private var errorMessage = ""
    @State private var searchTask: Task<Void, Never>?
    /// Bumped by every search so a slower, superseded search never clears the
    /// spinner or overwrites the results of the newest one.
    @State private var searchGeneration = 0
    @State private var lastSearchedTerm = ""
    @FocusState private var isSearchFocused: Bool

    private let service = PodcastImportService()

    var body: some View {
        NavigationStack {
            ZStack {
                AgoraTheme.background.ignoresSafeArea()
                content
            }
            .navigationTitle("Browse Podcasts")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
        .tint(AgoraTheme.accentText)
        .onDisappear { searchTask?.cancel() }
        .task {
            // Open ready to type. A short wait lets the sheet finish presenting,
            // which focus needs on iOS 16.
            guard shows.isEmpty else { return }
            try? await Task.sleep(nanoseconds: 450_000_000)
            isSearchFocused = true
        }
        .task(id: searchText) {
            // Search as the listener types, once they pause for a moment.
            let term = trimmedSearchText
            guard term.count >= 2 else {
                if term.isEmpty { resetSearch() }
                return
            }
            try? await Task.sleep(nanoseconds: 350_000_000)
            guard !Task.isCancelled, term != lastSearchedTerm else { return }
            runSearch()
        }
    }

    private var trimmedSearchText: String {
        searchText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    @ViewBuilder
    private var content: some View {
        ScrollView(showsIndicators: false) {
            LazyVStack(alignment: .leading, spacing: 14) {
                AgoraCard {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Search")
                            .font(AgoraTheme.tagFont)
                            .foregroundStyle(AgoraTheme.inkMuted)
                            .accessibilityHidden(true)
                        TextField("Show name", text: $searchText)
                            .textInputAutocapitalization(.words)
                            .autocorrectionDisabled()
                            .submitLabel(.search)
                            .focused($isSearchFocused)
                            .onSubmit { runSearch(force: true) }
                            .agoraFieldStyle()
                            .accessibilityLabel("Search podcasts by show name")

                        Text("Find any show with a public feed, whichever app you normally listen in.")
                            .font(AgoraTheme.footnoteFont)
                            .foregroundStyle(AgoraTheme.inkMuted)
                            .fixedSize(horizontal: false, vertical: true)

                        Button("Search") { runSearch(force: true) }
                            .buttonStyle(AgoraPillButtonStyle())
                            .disabled(trimmedSearchText.isEmpty)
                    }
                }

                if isSearching {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("Searching the catalog...")
                            .font(AgoraTheme.footnoteFont)
                            .foregroundStyle(AgoraTheme.inkMuted)
                    }
                    .padding(.horizontal, 4)
                    .accessibilityElement(children: .combine)
                }

                if !errorMessage.isEmpty {
                    Label(errorMessage, systemImage: "wifi.exclamationmark")
                        .font(AgoraTheme.footnoteFont)
                        .foregroundStyle(AgoraTheme.accentText)
                        .padding(.horizontal, 4)
                }

                if !isSearching, hasSearched, shows.isEmpty, errorMessage.isEmpty {
                    Text("No shows matched that search. Try the show's exact name, or paste a link instead.")
                        .font(AgoraTheme.bodyFont)
                        .foregroundStyle(AgoraTheme.inkMuted)
                        .padding(.horizontal, 4)
                }

                ForEach(shows) { show in
                    NavigationLink {
                        PodcastEpisodePickerView(show: show, mode: mode) { picks in
                            onSelect(picks)
                            dismiss()
                        }
                    } label: {
                        AgoraCard(style: .row) {
                            HStack(spacing: 12) {
                                PodcastArtwork(url: show.artworkURL, size: 56)
                                    .accessibilityHidden(true)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(show.title)
                                        .font(AgoraTheme.cardTitleFont)
                                        .foregroundStyle(AgoraTheme.ink)
                                        .multilineTextAlignment(.leading)
                                    if let author = show.author {
                                        Text(author)
                                            .font(AgoraTheme.footnoteFont)
                                            .foregroundStyle(AgoraTheme.inkMuted)
                                            .multilineTextAlignment(.leading)
                                    }
                                }
                                Spacer(minLength: 8)
                                Image(systemName: "chevron.right")
                                    .font(.footnote.weight(.bold))
                                    .foregroundStyle(AgoraTheme.inkMuted)
                                    .accessibilityHidden(true)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityElement(children: .combine)
                    .accessibilityHint("Shows this podcast's episodes")
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 16)
            .frame(maxWidth: 720)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
    }

    private func resetSearch() {
        searchTask?.cancel()
        searchGeneration += 1
        isSearching = false
        errorMessage = ""
        hasSearched = false
        lastSearchedTerm = ""
        shows = []
    }

    /// Runs a catalog search for the current text. Typing triggers it after a short
    /// pause; Return and the Search button (force) run it right away.
    private func runSearch(force: Bool = false) {
        let term = trimmedSearchText
        guard !term.isEmpty else { return }
        if force { isSearchFocused = false }
        guard force || term != lastSearchedTerm else { return }
        searchTask?.cancel()
        searchGeneration += 1
        let generation = searchGeneration
        lastSearchedTerm = term
        errorMessage = ""
        isSearching = true
        searchTask = Task { @MainActor in
            defer {
                if generation == searchGeneration { isSearching = false }
            }
            do {
                let results = try await service.searchShows(term: term)
                guard !Task.isCancelled, generation == searchGeneration else { return }
                shows = results
                hasSearched = true
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled, generation == searchGeneration else { return }
                shows = []
                hasSearched = true
                lastSearchedTerm = ""
                errorMessage = (error as? URLError)?.code == .notConnectedToInternet
                    ? "You're offline. Connect to the internet to search, or paste a link instead."
                    : "The catalog could not be reached. Check your connection, or paste a link instead."
            }
        }
    }
}

/// The episode list for one browsed show.
private struct PodcastEpisodePickerView: View {
    let show: PodcastCatalogShow
    let mode: PodcastSearchView.SelectionMode
    let onSelect: ([PodcastSearchSelection]) -> Void

    @State private var episodes: [PodcastCatalogEpisode] = []
    @State private var isLoading = true
    @State private var errorMessage = ""
    @State private var pickedIDs: Set<String> = []

    private let service = PodcastImportService()

    var body: some View {
        ZStack {
            AgoraTheme.background.ignoresSafeArea()
            ScrollView(showsIndicators: false) {
                // Lazy: a daily show's feed can list thousands of episodes.
                LazyVStack(alignment: .leading, spacing: 12) {
                    if isLoading {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text("Loading episodes...")
                                .font(AgoraTheme.footnoteFont)
                                .foregroundStyle(AgoraTheme.inkMuted)
                        }
                        .padding(.horizontal, 4)
                    }

                    if !errorMessage.isEmpty {
                        Text(errorMessage)
                            .font(AgoraTheme.bodyFont)
                            .foregroundStyle(AgoraTheme.inkMuted)
                            .padding(.horizontal, 4)
                    }

                    ForEach(episodes) { episode in
                        let isPicked = pickedIDs.contains(episode.id)
                        Button {
                            tap(episode)
                        } label: {
                            AgoraCard(style: .row) {
                                VStack(alignment: .leading, spacing: 6) {
                                    HStack(alignment: .top, spacing: 8) {
                                        if mode == .multiple {
                                            Image(systemName: isPicked ? "checkmark.circle.fill" : "circle")
                                                .font(.body)
                                                .foregroundStyle(isPicked ? AgoraTheme.accentText : AgoraTheme.inkMuted)
                                                .accessibilityHidden(true)
                                        }
                                        Text(episode.title)
                                            .font(AgoraTheme.cardTitleFont)
                                            .foregroundStyle(AgoraTheme.ink)
                                            .multilineTextAlignment(.leading)
                                        Spacer(minLength: 0)
                                    }
                                    if let detail = episodeDetail(episode) {
                                        Text(detail)
                                            .font(AgoraTheme.footnoteFont)
                                            .foregroundStyle(AgoraTheme.inkMuted)
                                    }
                                    if let summary = episode.summary {
                                        Text(summary)
                                            .font(AgoraTheme.bodyFont)
                                            .foregroundStyle(AgoraTheme.inkMuted)
                                            .lineLimit(3)
                                            .multilineTextAlignment(.leading)
                                    }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                        .buttonStyle(.plain)
                        .accessibilityElement(children: .combine)
                        .accessibilityAddTraits(isPicked ? .isSelected : [])
                        .accessibilityHint(mode == .multiple ? "Adds or removes this episode from your selection" : "Imports this episode")
                    }
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 16)
                .frame(maxWidth: 720)
                .frame(maxWidth: .infinity)
            }
            .safeAreaInset(edge: .bottom) {
                if mode == .multiple, !pickedIDs.isEmpty {
                    Button("Add \(pickedIDs.count) to Backlog") {
                        AgoraHaptics.success()
                        commitSelection()
                    }
                        .buttonStyle(AgoraPillButtonStyle())
                        .padding(.horizontal, 18)
                        .padding(.vertical, 12)
                        .frame(maxWidth: .infinity)
                        .background(.ultraThinMaterial)
                }
            }
        }
        .navigationTitle(show.title)
        .navigationBarTitleDisplayMode(.inline)
        .task {
            guard let feedURL = show.feedURL else {
                errorMessage = "This show does not publish a feed Agora can read. Paste an episode link instead."
                isLoading = false
                return
            }
            do {
                episodes = try await service.episodes(inFeed: feedURL)
                if episodes.isEmpty {
                    errorMessage = "No playable episodes were found in this show's feed. Paste an episode link instead."
                }
            } catch {
                errorMessage = "Those episodes could not be loaded. Check your connection, or paste an episode link instead."
            }
            isLoading = false
        }
    }

    private func tap(_ episode: PodcastCatalogEpisode) {
        guard show.feedURL != nil else { return }
        switch mode {
        case .single:
            if let selection = selection(for: episode) { onSelect([selection]) }
        case .multiple:
            if pickedIDs.contains(episode.id) {
                pickedIDs.remove(episode.id)
            } else {
                pickedIDs.insert(episode.id)
            }
            AgoraHaptics.selection()
        }
    }

    private func commitSelection() {
        // Committed in list order so the backlog queues them as the feed lists them.
        let picks = episodes.filter { pickedIDs.contains($0.id) }.compactMap(selection(for:))
        guard !picks.isEmpty else { return }
        onSelect(picks)
    }

    private func selection(for episode: PodcastCatalogEpisode) -> PodcastSearchSelection? {
        guard let feedURL = show.feedURL else { return nil }
        return PodcastSearchSelection(feedURL: feedURL, guid: episode.guid, title: episode.title)
    }

    private func episodeDetail(_ episode: PodcastCatalogEpisode) -> String? {
        var parts: [String] = []
        if let date = episode.releaseDate {
            parts.append(date.formatted(date: .abbreviated, time: .omitted))
        }
        if let seconds = episode.durationSeconds, seconds >= 60 {
            parts.append("\(Int(seconds / 60)) min")
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

private struct PodcastArtwork: View {
    let url: URL?
    let size: CGFloat

    var body: some View {
        AsyncImage(url: url) { phase in
            switch phase {
            case .success(let image):
                image.resizable().scaledToFill()
            default:
                AgoraTheme.tagBackground
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}
