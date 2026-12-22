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
    let onDelete: (UUID) -> Void

    @ObservedObject private var backlog = PodcastBacklogStore.shared
    @StateObject private var swipe = EasySwipeState()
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
        // An episode still getting its questions is listed once, with its progress.
        let gettingQuestions = Set(unfinished.map(\.episodeID))
        let episodes = episodeStore.savedEpisodes.filter { !$0.prompts.isEmpty || !gettingQuestions.contains($0.id) }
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
                EasySwipeToDelete(id: item.id, swipe: swipe, isEnabled: !item.status.isActive) {
                    remove(.queued(item))
                } content: {
                    EasyQueueRow(item: item, artworkURL: item.artworkURL, isQueueRunning: backlog.isSubmitting) {
                        guard !swipe.isSwiping else { return }
                        pendingWork = .prepare(item.id)
                    }
                    .contextMenu {
                        if !item.status.isActive {
                            Button("Remove", role: .destructive) { removal = .queued(item) }
                        }
                    }
                }
            }

            ForEach(visible) { episode in
                EasySwipeToDelete(id: episode.id, swipe: swipe) {
                    remove(.episode(episode))
                } content: {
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
        let hasQuestions = !episode.prompts.isEmpty
        return Button {
            guard !swipe.isSwiping else { return }
            if hasQuestions { onListen(episode.id) } else { pendingWork = .addQuestions(episode.id) }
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
                        if !hasQuestions {
                            Text("Tap to add questions")
                                .font(AgoraTheme.footnoteFont.weight(.semibold))
                                .foregroundStyle(AgoraTheme.accentText)
                        }
                    }
                    .multilineTextAlignment(.leading)
                    Spacer(minLength: 8)
                    Image(systemName: !hasQuestions ? "plus.circle.fill" : isCurrent && isPlaying ? "pause.circle.fill" : "play.circle.fill")
                        .font(.title)
                        .foregroundStyle(AgoraTheme.accentText)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityHint(!hasQuestions ? "Writes questions for this episode" : isCurrent && isPlaying ? "Pauses this episode" : "Plays this episode")
        .contextMenu {
            if !hasQuestions {
                Button(isCurrent && isPlaying ? "Pause" : "Play Without Questions") { onListen(episode.id) }
            }
            Button("Remove", role: .destructive) { removal = .episode(episode) }
        }
    }

    private func remove(_ removal: Removal) {
        AgoraHaptics.warning()
        switch removal {
        case .episode(let episode):
            onDelete(episode.id)
            // Its queue entry goes too, so the same episode can be added again later.
            if let item = backlog.items.first(where: { $0.episodeID == episode.id }) {
                Task { await backlog.remove(item.id) }
            }
        case .queued(let item):
            Task { await backlog.remove(item.id) }
            // The row stood for a saved episode without questions, so that goes too.
            if let episode = episodeStore.savedEpisodes.first(where: { $0.id == item.episodeID }), episode.prompts.isEmpty {
                onDelete(episode.id)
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

/// Swiping a row left uncovers a red Delete button. `swipeActions` works only inside a
/// `List`, and these rows sit on the scrolling home screen.
struct EasySwipeToDelete<Content: View>: View {
    let id: UUID
    @ObservedObject var swipe: EasySwipeState
    let isEnabled: Bool
    let onDelete: () -> Void
    let content: Content

    @State private var drag: CGFloat = 0
    @State private var isHorizontal: Bool?
    @ScaledMetric(relativeTo: .footnote) private var buttonWidth: CGFloat = 84

    init(
        id: UUID,
        swipe: EasySwipeState,
        isEnabled: Bool = true,
        onDelete: @escaping () -> Void,
        @ViewBuilder content: () -> Content
    ) {
        self.id = id
        self.swipe = swipe
        self.isEnabled = isEnabled
        self.onDelete = onDelete
        self.content = content()
    }

    private var isOpen: Bool { isEnabled && swipe.openID == id }
    private var openWidth: CGFloat { min(buttonWidth, 130) + 8 }

    private var offset: CGFloat {
        let resting = isOpen ? -openWidth : 0
        // Past the button, the row gives only a little.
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
                if offset < -1 { deleteButton }
            }
            .modifier(EasySwipeGesture(isEnabled: isEnabled, fallback: dragGesture, onChange: swiped, onEnd: endSwipe))
            .accessibilityActions {
                if isEnabled { Button("Delete", action: delete) }
            }
    }

    private var deleteButton: some View {
        Button(role: .destructive, action: delete) {
            VStack(spacing: 4) {
                Image(systemName: "trash.fill").font(.title3)
                Text("Delete").font(AgoraTheme.footnoteFont.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.6)
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color.red))
        }
        .buttonStyle(.plain)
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

    private func delete() {
        withAnimation(.easeInOut(duration: 0.25)) {
            swipe.openID = nil
            onDelete()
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
