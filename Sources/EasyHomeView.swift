import SwiftUI

/// First launch: what the app does in three lines, and one way to start.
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

/// One podcast the listener has added: saved, or still waiting for its questions.
enum EasyLibraryEntry: Identifiable {
    case episode(Episode)
    case queued(PodcastBacklogItem)

    var id: UUID {
        switch self {
        case .episode(let episode): return episode.id
        case .queued(let item): return item.id
        }
    }

    /// The ID it's archived by. A queued podcast uses the one its episode will be saved under.
    var episodeID: UUID {
        switch self {
        case .episode(let episode): return episode.id
        case .queued(let item): return item.episodeID
        }
    }

    var title: String {
        switch self {
        case .episode(let episode): return episode.title
        case .queued(let item): return item.displayTitle
        }
    }

    /// `onDelete` removes a saved episode, wherever it is.
    @MainActor
    func delete(from backlog: PodcastBacklogStore, episodeStore: EpisodeStore, onDelete: @escaping (UUID) -> Void) {
        AgoraHaptics.warning()
        switch self {
        case .episode(let episode):
            onDelete(episode.id)
            // Its queue entry goes too, so the same episode can be added again later.
            if let item = backlog.items.first(where: { $0.episodeID == episode.id }) {
                Task { await backlog.remove(item.id) }
            }
        case .queued(let item):
            // The row stood for a saved episode without questions, so that goes too.
            let bareEpisode = episodeStore.savedEpisodes.first { $0.id == item.episodeID && $0.prompts.isEmpty }
            Task {
                await backlog.remove(item.id)
                if let bareEpisode { onDelete(bareEpisode.id) } else { episodeStore.restore(id: item.episodeID) }
            }
        }
    }
}

/// What the listener is working on: episodes still being prepared, then the ones ready to
/// play. Archived podcasts are in the Backlog instead.
struct EasyLibraryCard: View {
    @ObservedObject var episodeStore: EpisodeStore
    let isPlaying: Bool
    let onAdd: () -> Void
    let onListen: (UUID) -> Void
    let onArchive: (UUID) -> Void
    let onDelete: (UUID) -> Void

    @ObservedObject private var backlog = PodcastBacklogStore.shared
    @ObservedObject private var downloads = EpisodeDownloads.shared
    @StateObject private var swipe = EasySwipeState()
    @State private var pendingWork: EasyWork?
    @State private var showsAll = false
    @State private var removal: EasyLibraryEntry?

    private static let leadingCount = 4

    var body: some View {
        let unfinished = backlog.orderedItems.filter { $0.status != .complete && !episodeStore.isArchived($0.episodeID) }
        // An episode still getting its questions is listed once, with its progress.
        let gettingQuestions = Set(unfinished.map(\.episodeID))
        let episodes = episodeStore.savedEpisodes.filter {
            !episodeStore.isArchived($0.id) && (!$0.prompts.isEmpty || !gettingQuestions.contains($0.id))
        }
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

            if unfinished.isEmpty, episodes.isEmpty, episodeStore.isLibraryLoaded {
                AgoraCard(style: .row) {
                    Text(episodeStore.archivedIDs.isEmpty
                        ? "Tap Add to pick a podcast."
                        : "Your podcasts are in the Backlog. Open it at the top of this screen, or tap Add for something new.")
                        .font(AgoraTheme.bodyFont)
                        .foregroundStyle(AgoraTheme.inkMuted)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }

            ForEach(unfinished) { item in
                let entry = EasyLibraryEntry.queued(item)
                EasySwipeRow(id: item.id, swipe: swipe, isEnabled: !item.status.isActive, actions: swipeActions(for: entry)) {
                    EasyQueueRow(item: item, artworkURL: item.artworkURL, isQueueRunning: backlog.isSubmitting) {
                        guard !swipe.isSwiping else { return }
                        pendingWork = .prepare(item.id)
                    }
                    .contextMenu {
                        if !item.status.isActive { menuActions(for: entry) }
                    }
                }
            }

            ForEach(visible) { episode in
                EasySwipeRow(id: episode.id, swipe: swipe, actions: swipeActions(for: .episode(episode))) {
                    episodeRow(episode)
                }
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
            switch work {
            case .prepare(let id): backlog.prepareAgain(id, episodeStore: episodeStore)
            case .addQuestions(let id): backlog.addQuestions(to: id, episodeStore: episodeStore)
            case .addPicks: break
            }
        }
        .easyRemovalConfirmation(for: $removal, onRemove: delete)
    }

    private func episodeRow(_ episode: Episode) -> some View {
        let isCurrent = episode.id == episodeStore.episode.id
        let hasQuestions = !episode.prompts.isEmpty
        return Button {
            guard !swipe.isSwiping else { return }
            if hasQuestions { onListen(episode.id) } else { pendingWork = .addQuestions(episode.id) }
        } label: {
            EasyPodcastRow(
                entry: .episode(episode),
                note: hasQuestions ? (downloads.localURL(for: episode) != nil ? "Downloaded · Ready offline" : nil) : "Tap to add questions",
                symbol: !hasQuestions ? "plus.circle.fill" : isCurrent && isPlaying ? "pause.circle.fill" : "play.circle.fill"
            )
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityHint(!hasQuestions ? "Writes questions for this episode" : isCurrent && isPlaying ? "Pauses this episode" : "Plays this episode")
        .contextMenu {
            if !hasQuestions {
                Button(isCurrent && isPlaying ? "Pause" : "Play Without Questions") { onListen(episode.id) }
            }
            menuActions(for: .episode(episode))
        }
    }

    private func swipeActions(for entry: EasyLibraryEntry) -> [EasySwipeAction] {
        [.archive { archive(entry) }, .delete { delete(entry) }]
    }

    @ViewBuilder
    private func menuActions(for entry: EasyLibraryEntry) -> some View {
        Button { archive(entry) } label: { Label("Archive to Backlog", systemImage: "archivebox") }
        Button("Remove", role: .destructive) { removal = entry }
    }

    private func archive(_ entry: EasyLibraryEntry) {
        AgoraHaptics.success()
        withAnimation(.easeInOut(duration: 0.25)) { onArchive(entry.episodeID) }
    }

    private func delete(_ entry: EasyLibraryEntry) {
        entry.delete(from: backlog, episodeStore: episodeStore, onDelete: onDelete)
    }
}

/// Podcasts set aside for later. Playing one, or moving it back, returns it to My Podcasts.
struct EasyBacklogView: View {
    @ObservedObject var episodeStore: EpisodeStore
    let onListen: (UUID) -> Void
    let onDelete: (UUID) -> Void

    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var backlog = PodcastBacklogStore.shared
    @StateObject private var swipe = EasySwipeState()
    @State private var removal: EasyLibraryEntry?

    /// Most recently archived first.
    private var entries: [EasyLibraryEntry] {
        episodeStore.archivedIDs.compactMap { id in
            let episode = episodeStore.savedEpisodes.first { $0.id == id }
            if let episode, !episode.prompts.isEmpty { return .episode(episode) }
            if let item = backlog.items.first(where: { $0.episodeID == id && $0.status != .complete }) { return .queued(item) }
            return episode.map { .episode($0) }
        }
    }

    var body: some View {
        let listed = entries
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if !listed.isEmpty {
                        Text("Tap a podcast to play it and move it back to My Podcasts. Swipe left for more.")
                            .font(AgoraTheme.bodyFont)
                            .foregroundStyle(AgoraTheme.inkMuted)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.bottom, 4)
                    } else if episodeStore.isLibraryLoaded {
                        emptyCard
                    }

                    ForEach(listed) { entry in
                        EasySwipeRow(
                            id: entry.id,
                            swipe: swipe,
                            actions: [.moveBack { moveBack(entry) }, .delete { delete(entry) }]
                        ) {
                            row(entry)
                        }
                    }
                }
                .padding(16)
                .frame(maxWidth: 720)
                .frame(maxWidth: .infinity)
            }
            .background(AgoraBackgroundView())
            .navigationTitle("Backlog")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .fontWeight(.semibold)
                }
            }
        }
        .tint(AgoraTheme.accentText)
        .task { await episodeStore.loadLibraryIfNeeded() }
        .easyRemovalConfirmation(for: $removal, onRemove: delete)
        .episodeSaveErrorAlert(episodeStore)
    }

    private func row(_ entry: EasyLibraryEntry) -> some View {
        let isReady: Bool
        if case .episode(let episode) = entry { isReady = !episode.prompts.isEmpty } else { isReady = false }
        return Button {
            guard !swipe.isSwiping else { return }
            if isReady {
                dismiss()
                onListen(entry.episodeID)
            } else {
                moveBack(entry)
            }
        } label: {
            EasyPodcastRow(
                entry: entry,
                note: isReady ? nil : "No questions yet. Tap to move back.",
                symbol: isReady ? "play.circle.fill" : "arrow.uturn.backward.circle.fill"
            )
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityHint(isReady ? "Plays this episode and moves it back to My Podcasts" : "Moves this episode back to My Podcasts")
        .contextMenu {
            Button { moveBack(entry) } label: { Label("Move to My Podcasts", systemImage: "arrow.uturn.backward") }
            Button("Remove", role: .destructive) { removal = entry }
        }
    }

    private var emptyCard: some View {
        AgoraCard {
            VStack(spacing: 12) {
                Image(systemName: "archivebox.fill")
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(AgoraTheme.ink)
                    .frame(width: 60, height: 60)
                    .background(Circle().fill(AgoraTheme.archive))
                    .accessibilityHidden(true)
                Text("Nothing in your Backlog")
                    .font(AgoraTheme.cardValueFont)
                    .foregroundStyle(AgoraTheme.ink)
                Text("To save a podcast for later, swipe left on it in My Podcasts and tap Archive.")
                    .font(AgoraTheme.bodyFont)
                    .foregroundStyle(AgoraTheme.inkMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
        }
        .accessibilityElement(children: .combine)
    }

    private func moveBack(_ entry: EasyLibraryEntry) {
        AgoraHaptics.success()
        withAnimation(.easeInOut(duration: 0.25)) { episodeStore.restore(id: entry.episodeID) }
    }

    private func delete(_ entry: EasyLibraryEntry) {
        entry.delete(from: backlog, episodeStore: episodeStore, onDelete: onDelete)
    }
}

/// How a podcast looks in both lists.
private struct EasyPodcastRow: View {
    let entry: EasyLibraryEntry
    let note: String?
    let symbol: String

    private var artworkURL: URL? {
        switch entry {
        case .episode(let episode): return episode.artworkURL
        case .queued(let item): return item.artworkURL
        }
    }

    private var detail: String {
        switch entry {
        case .episode(let episode):
            return EasySetupPlanner.episodeDetail(date: nil, duration: episode.durationSeconds, questionCount: episode.prompts.count)
        case .queued(let item):
            return EasySetupPlanner.episodeDetail(date: nil, duration: item.durationSeconds)
        }
    }

    var body: some View {
        AgoraCard(style: .row) {
            HStack(spacing: 14) {
                EasyArtwork(url: artworkURL, size: 56)
                VStack(alignment: .leading, spacing: 4) {
                    Text(entry.title)
                        .font(AgoraTheme.cardTitleFont)
                        .foregroundStyle(AgoraTheme.ink)
                        .easyLineLimit(2)
                    if !detail.isEmpty {
                        Text(detail)
                            .font(AgoraTheme.footnoteFont)
                            .foregroundStyle(AgoraTheme.inkMuted)
                    }
                    if let note {
                        Text(note)
                            .font(AgoraTheme.footnoteFont.weight(.semibold))
                            .foregroundStyle(AgoraTheme.accentText)
                    }
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 8)
                Image(systemName: symbol)
                    .font(.title)
                    .foregroundStyle(AgoraTheme.accentText)
            }
        }
    }
}

private extension View {
    /// Asks before removing a podcast from its menu. Swiping to Delete doesn't ask again.
    func easyRemovalConfirmation(
        for removal: Binding<EasyLibraryEntry?>,
        onRemove: @escaping (EasyLibraryEntry) -> Void
    ) -> some View {
        confirmationDialog(
            removal.wrappedValue.map { "Remove \u{201C}\($0.title)\u{201D}?" } ?? "",
            isPresented: Binding(get: { removal.wrappedValue != nil }, set: { if !$0 { removal.wrappedValue = nil } }),
            titleVisibility: .visible,
            presenting: removal.wrappedValue
        ) { entry in
            Button("Remove", role: .destructive) { onRemove(entry) }
            Button("Keep", role: .cancel) {}
        } message: { entry in
            if case .episode = entry {
                Text("Its questions and your answers are deleted from this device.")
            }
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

/// Which row is swiped open. Shared by the list, so opening one closes the other.
@MainActor
final class EasySwipeState: ObservableObject {
    @Published var openID: UUID?
    /// True while a finger is swiping, so lifting it doesn't also tap the row.
    var isSwiping = false
}

/// One button uncovered by swiping a row left.
struct EasySwipeAction: Identifiable {
    let title: String
    let symbol: String
    let color: Color
    let labelColor: Color
    let perform: () -> Void

    var id: String { title }

    static func archive(_ perform: @escaping () -> Void) -> EasySwipeAction {
        EasySwipeAction(title: "Archive", symbol: "archivebox.fill", color: AgoraTheme.archive, labelColor: AgoraTheme.ink, perform: perform)
    }

    static func moveBack(_ perform: @escaping () -> Void) -> EasySwipeAction {
        EasySwipeAction(title: "Move Back", symbol: "arrow.uturn.backward", color: AgoraTheme.archive, labelColor: AgoraTheme.ink, perform: perform)
    }

    static func delete(_ perform: @escaping () -> Void) -> EasySwipeAction {
        EasySwipeAction(title: "Delete", symbol: "trash.fill", color: .red, labelColor: .white, perform: perform)
    }
}

/// Swiping a row left uncovers its buttons. `swipeActions` works only inside a `List`, and
/// these rows sit on a scrolling screen.
struct EasySwipeRow<Content: View>: View {
    let id: UUID
    @ObservedObject var swipe: EasySwipeState
    let isEnabled: Bool
    let actions: [EasySwipeAction]
    let content: Content

    @State private var drag: CGFloat = 0
    @State private var isHorizontal: Bool?
    @ScaledMetric(relativeTo: .footnote) private var buttonWidth: CGFloat = 78

    init(
        id: UUID,
        swipe: EasySwipeState,
        isEnabled: Bool = true,
        actions: [EasySwipeAction],
        @ViewBuilder content: () -> Content
    ) {
        self.id = id
        self.swipe = swipe
        self.isEnabled = isEnabled
        self.actions = actions
        self.content = content()
    }

    private var isOpen: Bool { isEnabled && swipe.openID == id }
    private var openWidth: CGFloat { (min(buttonWidth, 120) + 8) * CGFloat(actions.count) }

    private var offset: CGFloat {
        let resting = isOpen ? -openWidth : 0
        // Past the buttons, the row gives only a little.
        let moved = min(0, resting + drag)
        return moved < -openWidth ? -openWidth + (moved + openWidth) * 0.25 : moved
    }

    var body: some View {
        content
            .overlay {
                if isOpen {
                    Color.clear
                        .contentShape(Rectangle())
                        .onTapGesture { close() }
                        .accessibilityHidden(true)
                }
            }
            .offset(x: offset)
            .background(alignment: .trailing) {
                if offset < -1 { buttons }
            }
            .modifier(EasySwipeGesture(isEnabled: isEnabled, fallback: dragGesture, onChange: swiped, onEnd: endSwipe))
            .accessibilityActions {
                if isEnabled {
                    ForEach(actions) { action in
                        Button(action.title) { run(action) }
                    }
                }
            }
    }

    private var buttons: some View {
        HStack(spacing: 8) {
            ForEach(actions) { action in
                Button { run(action) } label: {
                    VStack(spacing: 4) {
                        Image(systemName: action.symbol).font(.title3)
                        Text(action.title).font(AgoraTheme.footnoteFont.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.6)
                    }
                    .foregroundStyle(action.labelColor)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(action.color))
                }
                .buttonStyle(.plain)
            }
        }
        .frame(width: max(0, -offset - 8))
        .clipped()
        .accessibilityHidden(!isOpen)
    }

    private var dragGesture: some Gesture {
        DragGesture(minimumDistance: 12)
            .onChanged { value in
                if isHorizontal == nil {
                    // Decided once, so scrolling the page never drags a row along.
                    isHorizontal = abs(value.translation.width) > abs(value.translation.height) * 1.5
                }
                if isHorizontal == true { swiped(by: value.translation.width) }
            }
            .onEnded { value in
                if isHorizontal == true {
                    endSwipe(translation: value.translation.width, predicted: value.predictedEndTranslation.width)
                }
                isHorizontal = nil
            }
    }

    private func swiped(by translation: CGFloat) {
        swipe.isSwiping = true
        drag = translation
    }

    private func endSwipe(translation: CGFloat, predicted: CGFloat) {
        let opens = translation < 0 && (offset < -openWidth / 2 || predicted < -openWidth * 1.5)
        withAnimation(.easeOut(duration: 0.2)) {
            if opens { swipe.openID = id } else if isOpen { swipe.openID = nil }
            drag = 0
        }
        // The row's own tap is delivered around now; let it pass first.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { swipe.isSwiping = false }
    }

    private func close() {
        withAnimation(.easeOut(duration: 0.2)) { swipe.openID = nil }
    }

    private func run(_ action: EasySwipeAction) {
        withAnimation(.easeInOut(duration: 0.25)) {
            swipe.openID = nil
            action.perform()
        }
    }
}

/// From iOS 18, a SwiftUI drag on a row stops the page from scrolling when the scroll
/// starts there. A UIKit pan that begins only on sideways movement leaves it alone.
private struct EasySwipeGesture<Fallback: Gesture>: ViewModifier {
    let isEnabled: Bool
    let fallback: Fallback
    let onChange: (CGFloat) -> Void
    let onEnd: (_ translation: CGFloat, _ predicted: CGFloat) -> Void

    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.gesture(EasySidewaysPan(isEnabled: isEnabled, onChange: onChange, onEnd: onEnd))
        } else {
            content.simultaneousGesture(fallback, including: isEnabled ? .all : .subviews)
        }
    }
}

@available(iOS 18.0, *)
private struct EasySidewaysPan: UIGestureRecognizerRepresentable {
    let isEnabled: Bool
    let onChange: (CGFloat) -> Void
    let onEnd: (_ translation: CGFloat, _ predicted: CGFloat) -> Void

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard let pan = recognizer as? UIPanGestureRecognizer else { return true }
            let velocity = pan.velocity(in: pan.view)
            return abs(velocity.x) > abs(velocity.y) * 1.2
        }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.delegate = context.coordinator
        pan.maximumNumberOfTouches = 1
        return pan
    }

    func updateUIGestureRecognizer(_ pan: UIPanGestureRecognizer, context: Context) {
        pan.isEnabled = isEnabled
    }

    func handleUIGestureRecognizerAction(_ pan: UIPanGestureRecognizer, context: Context) {
        let translation = pan.translation(in: pan.view).x
        switch pan.state {
        case .began, .changed: onChange(translation)
        case .ended: onEnd(translation, translation + pan.velocity(in: pan.view).x * 0.2)
        case .cancelled, .failed: onEnd(0, 0)
        default: break
        }
    }
}
