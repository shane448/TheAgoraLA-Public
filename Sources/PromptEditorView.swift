import SwiftUI
import Foundation

private enum PromptEditorError: LocalizedError {
    case invalidURL

    var errorDescription: String? {
        "Enter a valid podcast page, public RSS feed, or direct audio link."
    }
}

private struct BrowsedEpisodeSelection {
    let sourceText: String
    let feedURL: URL
    let guid: String?
    let title: String
}

private enum PromptCountMode: String, CaseIterable, Identifiable {
    case automatic = "Automatic"
    case manual = "Manual"

    var id: String { rawValue }
}

struct PromptEditorView: View {
    @ObservedObject var episodeStore: EpisodeStore
    /// Off everywhere now: podcasts are added through setup, and this screen is
    /// only for reviewing one episode's questions.
    var showsImport = true
    let onResetPromptProgress: (UUID) -> Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @EnvironmentObject private var aiAccount: AIAccountStore
    @State private var audioURLText = ""
    @State private var titleText = ""
    @State private var transcriptText = ""
    @State private var transcriptPreview = ""
    @State private var transcriptWordCount = 0
    @State private var summaryText = ""
    @State private var showInvalidURL = false
    @State private var isResolving = false
    @State private var importStatusText = ""
    @State private var isPreparingTranscript = false
    @State private var analysisErrorMessage = ""
    @State private var showAnalysisError = false
    @State private var showProviderCreditsAction = false
    @State private var showConnectOwnAIAction = false
    @State private var showFullTranscript = false
    @State private var selectedPromptCount = 5
    @State private var promptCountMode: PromptCountMode = .automatic
    @State private var showAllPrompts = false
    @State private var showAIAccount = false
    @State private var showAIProcessingConsent = false
    @State private var resumeImportAfterConnection = false
    @State private var resumeImportAfterSearch = false
    @State private var showPodcastBacklog = false
    @State private var showPodcastSearch = false
    @State private var browsedEpisode: BrowsedEpisodeSelection?
    @State private var importTask: Task<Void, Never>?
    @State private var loadedSourceText = ""
    @State private var isLoadingSavedEpisode = false
    @State private var episodeDetailsExpanded = false
    @State private var showPromptResetConfirmation = false
    @State private var promptResetEpisodeID: UUID?
    @State private var promptResetStatusText = ""

    /// Prompts shown before "Show more"; the rest stay one tap away in the same list.
    private static let leadingPromptCount = 3

    /// The app says "question" everywhere; the retired import editor keeps its own wording.
    private var promptNoun: String { showsImport ? "Prompt" : "Question" }

    var body: some View {
        VStack(spacing: 16) {
            if showsImport {
                aiAccessCard
                importCard
                backlogCard
            }

            // Details, prompts and manual prompts only mean something once an
            // episode exists, so a first-time listener sees two clear steps.
            if hasEpisode {
                // Edit Questions opens this screen, so the questions come first.
                if showsImport { episodeDetailsCard }
                promptsSection
                AddPromptCard(
                    noun: promptNoun,
                    title: showsImport ? "Add a Prompt Manually" : "Add Your Own Question",
                    detail: showsImport ? "Optional: create your own question and answer." : "Optional",
                    episodeDuration: promptEditorDurationSeconds
                ) { prompt in
                    episodeStore.addPrompt(prompt)
                    AgoraHaptics.success()
                }
                if !showsImport { episodeDetailsCard }
            }
        }
        .padding(16)
        .animation(.easeInOut(duration: 0.2), value: hasEpisode)
        .navigationTitle(!showsImport ? "Edit Questions" : hasEpisode ? "Edit Episode" : "Import a Podcast")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Done") { dismiss() }
                    .fontWeight(.semibold)
                    .disabled(isBusy)
                    .accessibilityHint(isBusy ? "Available when the current import finishes or is canceled" : "Closes the editor")
            }
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") { Self.dismissKeyboard() }
            }
        }
        // Swiping the sheet away mid-import would orphan the running task, so it
        // closes only through Done (enabled again once the import ends or is canceled).
        .interactiveDismissDisabled(isBusy)
        .navigationDestination(isPresented: $showPodcastBacklog) {
            PodcastBacklogView(episodeStore: episodeStore)
                .environmentObject(aiAccount)
        }
        .navigationDestination(isPresented: $showFullTranscript) {
            EpisodeTranscriptView(
                title: titleText.isEmpty ? episodeStore.episode.title : titleText,
                transcript: transcriptText
            )
        }
        .onAppear {
            loadSavedEpisodeFields()
            resumeCloudAnalysisIfNeeded()
        }
        .onValueChange(of: episodeStore.episode.id) { _ in
            showPromptResetConfirmation = false
            promptResetEpisodeID = nil
            promptResetStatusText = ""
            loadSavedEpisodeFields()
        }
        .onValueChange(of: audioURLText) { newValue in
            guard !isLoadingSavedEpisode, normalizedSourceText(newValue) != loadedSourceText else { return }
            titleText = ""
            setTranscriptText("")
            summaryText = ""
            showAllPrompts = false
            importStatusText = newValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? ""
                : "New link detected. Import will replace the current episode."
        }
        .alert("Reset \(promptNoun) Progress?", isPresented: $showPromptResetConfirmation) {
            Button("Reset & Rewind", role: .destructive) {
                guard let episodeID = promptResetEpisodeID,
                      episodeStore.episode.id == episodeID else { return }
                if onResetPromptProgress(episodeID) {
                    promptResetStatusText = "Ready to replay. Tap Done, then Play to hear these questions again."
                    AgoraHaptics.success()
                }
                promptResetEpisodeID = nil
            }
            Button("Cancel", role: .cancel) { promptResetEpisodeID = nil }
        } message: {
            Text("This clears this episode's saved answers and grades and rewinds it to the beginning. Your \(promptNoun.lowercased())s, transcript, and earned Agora Points are kept. Repeating an answer won't award the same points again.")
        }
        .alert("Invalid Link", isPresented: $showInvalidURL) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Paste one complete podcast page, public RSS feed, or direct audio link.")
        }
        .alert(showConnectOwnAIAction ? "Free Credits Used" : "Podcast Analysis", isPresented: $showAnalysisError) {
            if showConnectOwnAIAction {
                Button("Connect My AI") {
                    resumeImportAfterConnection = true
                    showAIAccount = true
                }
                Button("Not Now", role: .cancel) {}
            } else {
                if showProviderCreditsAction {
                    Button("Open Provider Credits") {
                        openURL(AppLinks.providerCredits)
                    }
                }
                Button("OK", role: .cancel) {}
            }
        } message: {
            Text(analysisErrorMessage)
        }
        .aiProcessingConsent(isPresented: $showAIProcessingConsent) {
            aiAccount.allowsAIProcessing = true
            Task { @MainActor in
                await Task.yield()
                requestImport()
            }
        }
        .sheet(isPresented: $showAIAccount, onDismiss: resumeImportAfterAISetup) {
            AIAccountView()
                .environmentObject(aiAccount)
        }
        .sheet(isPresented: $showPodcastSearch, onDismiss: {
            guard resumeImportAfterSearch else { return }
            resumeImportAfterSearch = false
            requestImport()
        }) {
            PodcastSearchView { picks in
                guard let pick = picks.first else { return }
                applyBrowsedEpisode(feedURL: pick.feedURL, guid: pick.guid, title: pick.title)
            }
        }
    }

    // MARK: - Sections

    private var aiAccessCard: some View {
        AgoraCard {
            HStack(spacing: 12) {
                Image(systemName: hasUsableAI || aiAccount.canStartFreeCredits ? "checkmark.shield.fill" : "person.badge.key.fill")
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(AgoraTheme.accentText)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(aiAccessTitle)
                        .font(AgoraTheme.cardTitleFont)
                        .foregroundStyle(AgoraTheme.ink)
                    Text(aiAccessDetail)
                        .font(AgoraTheme.footnoteFont)
                        .foregroundStyle(AgoraTheme.inkMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
                Spacer(minLength: 8)
                Button(hasUsableAI || aiAccount.canStartFreeCredits ? "Manage" : "Set Up") {
                    showAIAccount = true
                }
                .buttonStyle(AgoraOutlineButtonStyle())
                .accessibilityLabel(hasUsableAI || aiAccount.canStartFreeCredits ? "Manage AI account" : "Set up AI account")
            }
        }
    }

    private var importCard: some View {
        AgoraCard {
            VStack(alignment: .leading, spacing: 12) {
                EditorStepHeader(
                    number: 1,
                    title: "Choose & Analyze an Episode",
                    detail: "Paste a link or browse, then import, analyze, and save."
                )

                VStack(alignment: .leading, spacing: 4) {
                    Text("Podcast Link")
                        .font(AgoraTheme.footnoteFont.weight(.semibold))
                        .foregroundStyle(AgoraTheme.ink)
                    Text("Paste an episode link from any podcast app, a public RSS feed, or a direct audio link.")
                        .font(AgoraTheme.footnoteFont)
                        .foregroundStyle(AgoraTheme.inkMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }

                TextField("https://...", text: $audioURLText)
                    .keyboardType(.URL)
                    .textContentType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.go)
                    .onSubmit { requestImport() }
                    .disabled(isBusy)
                    .padding(.trailing, audioURLText.isEmpty ? 0 : 26)
                    .agoraFieldStyle()
                    .overlay(alignment: .trailing) {
                        if !audioURLText.isEmpty {
                            Button {
                                audioURLText = ""
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(AgoraTheme.inkMuted)
                                    .frame(width: 44, height: 44)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Clear link")
                            .disabled(isBusy)
                        }
                    }

                browsePodcastsButton

                if hasPendingSourceChange {
                    Label("New podcast link ready to import", systemImage: "arrow.triangle.2.circlepath")
                        .font(AgoraTheme.footnoteFont.weight(.semibold))
                        .foregroundStyle(AgoraTheme.accentText)
                }

                Divider()

                Text("Let AI choose the right number of questions, or set it yourself.")
                    .font(AgoraTheme.footnoteFont)
                    .foregroundStyle(AgoraTheme.inkMuted)
                    .fixedSize(horizontal: false, vertical: true)

                Picker("Prompt Count", selection: $promptCountMode) {
                    ForEach(PromptCountMode.allCases) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .disabled(isBusy)
                .onValueChange(of: promptCountMode) { _ in AgoraHaptics.selection() }

                if promptCountMode == .manual {
                    HStack {
                        Text("Number of prompts")
                            .font(AgoraTheme.footnoteFont)
                            .foregroundStyle(AgoraTheme.inkMuted)
                        Spacer()
                        Menu {
                            Picker("Number of prompts", selection: $selectedPromptCount) {
                                ForEach(3...12, id: \.self) { count in
                                    Text("\(count) prompts").tag(count)
                                }
                            }
                        } label: {
                            Text("\(selectedPromptCount) prompts")
                        }
                        .buttonStyle(AgoraOutlineButtonStyle())
                        .disabled(isBusy)
                    }
                } else {
                    Text("Automatic adapts to episode length, content depth, and the number of important ideas.")
                        .font(AgoraTheme.footnoteFont)
                        .foregroundStyle(AgoraTheme.inkMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Button("Import, Analyze & Save") {
                    requestImport()
                }
                .buttonStyle(AgoraPillButtonStyle())
                .disabled(isBusy)

                importProgress
            }
        }
    }

    @ViewBuilder
    private var importProgress: some View {
        if isBusy {
            HStack(alignment: .top, spacing: 10) {
                ProgressView()
                    .tint(AgoraTheme.accentText)
                Text(importStatusText.isEmpty
                     ? (isResolving ? "Finding this episode..." : "Preparing transcript and summary...")
                     : importStatusText)
                    .font(AgoraTheme.footnoteFont)
                    .foregroundStyle(AgoraTheme.ink)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)

            VStack(alignment: .leading, spacing: 10) {
                Text("Episode details are saved as soon as they are found. Longer audio can take several minutes; Agora keeps your screen awake until it finishes.")
                    .font(AgoraTheme.footnoteFont)
                    .foregroundStyle(AgoraTheme.inkMuted)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Cancel Import", role: .cancel) {
                    cancelImport()
                }
                .buttonStyle(AgoraOutlineButtonStyle())
            }
        } else if !importStatusText.isEmpty {
            Text(importStatusText)
                .font(AgoraTheme.footnoteFont)
                .foregroundStyle(AgoraTheme.inkMuted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var backlogCard: some View {
        AgoraCard {
            VStack(alignment: .leading, spacing: 12) {
                EditorStepHeader(
                    number: 2,
                    title: "Podcast Backlog",
                    detail: "Queue several episodes to analyze in one batch."
                )

                Button {
                    showPodcastBacklog = true
                } label: {
                    Label("Open Podcast Backlog", systemImage: "rectangle.stack.badge.plus")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(AgoraOutlineButtonStyle())
                .disabled(isBusy)
                .accessibilityHint("Opens the multi-episode podcast analysis queue")
            }
        }
    }

    private var episodeDetailsCard: some View {
        AgoraCard {
            VStack(alignment: .leading, spacing: 12) {
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        episodeDetailsExpanded.toggle()
                    }
                } label: {
                    HStack(spacing: 12) {
                        EditorStepHeader(
                            number: showsImport ? 3 : nil,
                            title: showsImport ? "Review Episode Details" : "Episode Details",
                            detail: episodeDetailsSummary
                        )
                        Spacer()
                        Image(systemName: "chevron.down")
                            .font(.footnote.weight(.bold))
                            .foregroundStyle(AgoraTheme.accentText)
                            .rotationEffect(.degrees(episodeDetailsExpanded ? 180 : 0))
                            .accessibilityHidden(true)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityValue(episodeDetailsExpanded ? "Expanded" : "Collapsed")
                .accessibilityHint("Shows the title, summary, and transcript")

                if episodeDetailsExpanded {
                    Divider()

                    Text("Episode Title")
                        .font(AgoraTheme.footnoteFont.weight(.semibold))
                        .foregroundStyle(AgoraTheme.ink)
                    TextField("Fills in after import", text: $titleText)
                        .submitLabel(.done)
                        .agoraFieldStyle()

                    Text("Episode Summary")
                        .font(AgoraTheme.footnoteFont.weight(.semibold))
                        .foregroundStyle(AgoraTheme.ink)
                    AgoraExpandableText(
                        text: summaryText.isEmpty ? "A useful episode summary will appear after import." : summaryText,
                        collapsedLineLimit: 4,
                        expansionThreshold: 260,
                        color: summaryText.isEmpty ? AgoraTheme.inkMuted : AgoraTheme.ink
                    )
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .fill(Color.white.opacity(0.85))
                        )

                    Text("Episode Transcript")
                        .font(AgoraTheme.footnoteFont.weight(.semibold))
                        .foregroundStyle(AgoraTheme.ink)
                    transcriptPreviewCard
                }
            }
        }
    }

    /// A short, read-only preview. The full transcript opens on its own screen,
    /// rendered lazily, so a two-hour episode never lays out in one text view.
    private var transcriptPreviewCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            if transcriptPreview.isEmpty {
                Text("No transcript yet. It appears here after import.")
                    .font(AgoraTheme.footnoteFont)
                    .foregroundStyle(AgoraTheme.inkMuted)
            } else {
                Text(transcriptPreview)
                    .font(AgoraTheme.bodyFont)
                    .foregroundStyle(AgoraTheme.ink)
                    .lineLimit(4)
                    .frame(maxWidth: .infinity, alignment: .leading)
                HStack {
                    Text("About \(transcriptWordCount.formatted()) words")
                        .font(AgoraTheme.footnoteFont)
                        .foregroundStyle(AgoraTheme.inkMuted)
                    Spacer()
                    Button("Read Full Transcript") { showFullTranscript = true }
                        .buttonStyle(AgoraOutlineButtonStyle())
                }
            }
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color.white.opacity(0.85))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(AgoraTheme.ink.opacity(0.12), lineWidth: 1)
        )
    }

    @ViewBuilder
    private var promptsSection: some View {
        let prompts = episodeStore.episode.prompts
        let visibleCount = showAllPrompts ? prompts.count : min(prompts.count, Self.leadingPromptCount)
        let hiddenCount = prompts.count - visibleCount

        EditorStepHeader(
            number: showsImport ? 4 : nil,
            title: showsImport ? "Review Prompts" : "Your Questions",
            detail: prompts.isEmpty
                ? "Generated questions will appear here."
                : showsImport
                    ? "\(prompts.count) questions, saved automatically."
                    : "Tap one to change it. Changes save automatically."
        )
        .frame(maxWidth: .infinity, alignment: .leading)

        if !prompts.isEmpty {
            PromptTimelineCard(
                noun: promptNoun,
                timestamps: prompts.map(\.timestampSeconds),
                durationSeconds: promptEditorDurationSeconds,
                statusText: promptResetStatusText,
                isResetDisabled: isBusy
            ) {
                promptResetEpisodeID = episodeStore.episode.id
                showPromptResetConfirmation = true
            }
        }

        ForEach(Array(prompts.prefix(visibleCount).enumerated()), id: \.element.id) { index, prompt in
            PromptRow(noun: promptNoun, index: index, prompt: prompt, episodeDuration: promptEditorDurationSeconds) {
                withAnimation(.easeInOut(duration: 0.25)) {
                    episodeStore.deletePrompt(prompt)
                }
            } onUpdate: { updated, animated in
                if animated {
                    withAnimation(.easeInOut(duration: 0.25)) { episodeStore.updatePrompt(updated) }
                } else {
                    episodeStore.updatePrompt(updated)
                }
            }
            .transition(.opacity.combined(with: .move(edge: .top)))
        }

        if prompts.count > Self.leadingPromptCount {
            Button {
                withAnimation(.easeInOut(duration: 0.25)) { showAllPrompts.toggle() }
            } label: {
                Label(
                    showAllPrompts ? "Show Fewer \(promptNoun)s" : "Show \(hiddenCount) More \(promptNoun)\(hiddenCount == 1 ? "" : "s")",
                    systemImage: showAllPrompts ? "chevron.up" : "chevron.down"
                )
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(AgoraOutlineButtonStyle())
            .accessibilityValue(showAllPrompts ? "Expanded" : "Collapsed")
        }
    }

    private var browsePodcastsButton: some View {
        Button {
            showPodcastSearch = true
        } label: {
            Label("Browse Podcasts", systemImage: "magnifyingglass")
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(AgoraOutlineButtonStyle())
        .disabled(isBusy)
        .accessibilityHint("Search podcasts and pick an episode without leaving Agora")
    }

    // MARK: - State helpers

    private var isBusy: Bool {
        isResolving || isPreparingTranscript
    }

    private var hasEpisode: Bool {
        !episodeStore.episode.audioURL.isFileURL
    }

    private var episodeDetailsSummary: String {
        let title = titleText.trimmingCharacters(in: .whitespacesAndNewlines)
        if title.isEmpty { return "Title, summary, and full transcript." }
        return title
    }

    private var hasUsableAI: Bool {
        aiAccount.isConnected
    }

    private var aiAccessTitle: String {
        if aiAccount.isUsingFreeCredits { return "Free AI credits from The Agora" }
        if aiAccount.isConnected { return "Your AI is connected" }
        if aiAccount.canStartFreeCredits { return "Free AI credits included" }
        return "Connect your AI"
    }

    private var aiAccessDetail: String {
        if aiAccount.isUsingFreeCredits {
            if let remaining = aiAccount.freeCreditsRemainingUSD {
                return "The Agora is covering your AI usage (\(AgoraFreeCredits.formatted(remaining)) left). Connect your own AI anytime."
            }
            return "The Agora is covering your AI usage for now. Connect your own AI anytime."
        }
        if aiAccount.isConnected { return "Analysis is billed directly to the provider account you connected." }
        if aiAccount.canStartFreeCredits { return "The Agora covers your first AI usage. Just import a podcast, no setup needed." }
        if aiAccount.freeCreditsUsedUp { return AgoraFreeCredits.usedUpMessage }
        return "Connect a provider account to create transcripts and questions."
    }

    /// Keeps the full transcript (with its timing markers) for analysis and a
    /// small plain-text preview for display, computed once per change rather than
    /// on every redraw.
    @MainActor
    private func setTranscriptText(_ value: String) {
        transcriptText = value
        guard !value.isEmpty else {
            transcriptPreview = ""
            transcriptWordCount = 0
            return
        }
        let words = TranscriptTiming.plainText(value).split(whereSeparator: { $0.isWhitespace })
        transcriptWordCount = words.count
        transcriptPreview = words.prefix(120).joined(separator: " ")
    }

    @MainActor
    private func cancelImport() {
        importTask?.cancel()
        AgoraHaptics.impact()
        if let pending = CloudAnalysisClient.pendingAnalysis,
           pending.expectedAudioURL == episodeStore.episode.audioURL {
            Task {
                do {
                    try await CloudAnalysisClient().cancel(jobID: pending.jobID)
                    importStatusText = "Cloud analysis canceled."
                } catch {
                    importStatusText = "Stopped waiting, but the cloud job may still be running. Reopen this page to reconnect and cancel it."
                }
            }
        }
    }

    private static func dismissKeyboard() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }

    @MainActor
    private func loadSavedEpisodeFields() {
        isLoadingSavedEpisode = true
        audioURLText = episodeStore.episode.audioURL.isFileURL
            ? ""
            : (episodeStore.episode.sourceURL ?? episodeStore.episode.audioURL).absoluteString
        loadedSourceText = normalizedSourceText(audioURLText)
        titleText = episodeStore.episode.audioURL.isFileURL ? "" : episodeStore.episode.title
        setTranscriptText(episodeStore.episode.transcript ?? "")
        summaryText = episodeStore.episode.summary ?? ""
        showAllPrompts = false
        showFullTranscript = false
        isLoadingSavedEpisode = false
    }

    /// A browsed episode fills the URL field with its show's feed and remembers
    /// which episode was picked, then runs the same import the paste path runs.
    @MainActor
    private func applyBrowsedEpisode(feedURL: URL, guid: String?, title: String) {
        let sourceText = normalizedSourceText(feedURL.absoluteString)
        audioURLText = feedURL.absoluteString
        browsedEpisode = BrowsedEpisodeSelection(
            sourceText: sourceText,
            feedURL: feedURL,
            guid: guid,
            title: title
        )
        resumeImportAfterSearch = true
    }

    @MainActor
    private func requestImport() {
        guard !isResolving, !isPreparingTranscript, importTask == nil else { return }
        guard (try? validatedInputURL()) != nil else {
            showInvalidURL = true
            return
        }
        switch AIProcessingConsent.nextStep(
            isConnected: hasUsableAI,
            allowsProcessing: aiAccount.allowsAIProcessing,
            freeCreditsAvailable: aiAccount.canStartFreeCredits
        ) {
        case .askPermission:
            showAIProcessingConsent = true
        case .startFreeCredits:
            resumeImportAfterConnection = false
            importTask = Task { await startFreeCreditsThenImport() }
        case .connectAccount:
            resumeImportAfterConnection = true
            showAIAccount = true
        case .analyze:
            resumeImportAfterConnection = false
            importTask = Task { await importAndSaveEpisode() }
        }
    }

    /// Starts The Agora's free credits for a new listener, then continues the same import.
    /// If free credits cannot start, AI Setup opens and explains why.
    @MainActor
    private func startFreeCreditsThenImport() async {
        isResolving = true
        importStatusText = "Starting your free AI credits from The Agora..."
        do {
            try await aiAccount.startFreeCredits()
            isResolving = false
            await importAndSaveEpisode()
        } catch {
            isResolving = false
            importTask = nil
            importStatusText = ""
            resumeImportAfterConnection = true
            showAIAccount = true
        }
    }

    @MainActor
    private func resumeImportAfterAISetup() {
        guard resumeImportAfterConnection else { return }
        resumeImportAfterConnection = false
        guard hasUsableAI, aiAccount.allowsAIProcessing else { return }
        requestImport()
    }

    @MainActor
    private func importAndSaveEpisode() async {
        guard !isResolving, !isPreparingTranscript else { return }
        isResolving = true
        importStatusText = "Finding the episode and its feed..."
        // Auto-lock would suspend Agora mid-transcription and waste the AI work
        // already paid for, so the screen stays on and iOS grants extra background
        // time until the run ends.
        let processingLease = AgoraProcessingLease.begin(named: "Agora episode analysis")
        defer {
            processingLease.end()
            isResolving = false
            importTask = nil
        }

        do {
            let inputURL = try validatedInputURL()
            let requestedSourceText = normalizedSourceText(inputURL.absoluteString)
            let service = PodcastImportService()
            let imported: PodcastImportResult
            if let selection = browsedEpisode, selection.sourceText == requestedSourceText {
                imported = try await service.importEpisode(
                    feedURL: selection.feedURL,
                    guid: selection.guid,
                    title: selection.title
                )
            } else {
                imported = try await service.importMetadata(from: inputURL)
            }
            try Task.checkCancellation()
            guard normalizedSourceText(audioURLText) == requestedSourceText else {
                importStatusText = "The podcast link changed before import finished. Tap Import, Analyze & Save again to use the new link."
                return
            }
            let oldTranscript = (episodeStore.episode.transcript ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let editedTranscript = transcriptText.trimmingCharacters(in: .whitespacesAndNewlines)
            let sourceChanged = !episodeStore.matchesResolvedEpisode(
                audioURL: imported.audioURL,
                feedURL: imported.feedURL,
                episodeGUID: imported.episodeGUID
            )
            let preferredTranscript = sourceChanged && editedTranscript == oldTranscript
                ? nil
                : (editedTranscript.isEmpty ? nil : editedTranscript)
            let transcriptChanged = !sourceChanged && editedTranscript != oldTranscript
            let promptCountMatches = promptCountMode == .automatic
                || episodeStore.episode.prompts.count == selectedPromptCount
            let editedTitle = titleText.trimmingCharacters(in: .whitespacesAndNewlines)
            let preferredTitle = imported.feedURL == nil && !editedTitle.isEmpty
                ? editedTitle
                : (!sourceChanged && !editedTitle.isEmpty && editedTitle != episodeStore.episode.title
                    ? editedTitle
                    : nil)

            applyImportedMetadata(
                imported,
                sourceURL: inputURL,
                preferredTitle: preferredTitle,
                preferredTranscript: preferredTranscript
            )
            isResolving = false
            guard hasUsableAI else {
                importStatusText = "Episode details saved. Connect your AI when you are ready to create a transcript and prompts."
                return
            }
            let alreadyPrepared = !sourceChanged
                && !transcriptChanged
                && promptCountMatches
                && (preferredTranscript?.split(whereSeparator: { $0.isWhitespace }).count ?? 0) >= 120
                && episodeStore.episode.prompts.count >= requiredPromptCount(
                    duration: imported.durationSeconds ?? estimateDurationFromTranscript(preferredTranscript ?? "")
                )
                && PodcastPromptPolicy.hasAdequateCoverage(
                    episodeStore.episode.prompts,
                    duration: imported.durationSeconds ?? estimateDurationFromTranscript(preferredTranscript ?? "")
                )
                && !(episodeStore.episode.summary ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            if alreadyPrepared {
                importStatusText = "Episode loaded instantly. Its saved transcript, brief, and prompts are ready."
                AgoraHaptics.success()
                return
            }
            importStatusText = "Episode saved. Analyzing the complete podcast..."
            isPreparingTranscript = true
            if CloudAnalysisClient.isConfigured {
                await prepareCloudEpisode(
                    imported,
                    preferredTranscript: preferredTranscript,
                    forceRefresh: !sourceChanged
                )
            } else {
                await prepareCompleteEpisode(imported, preferredTranscript: preferredTranscript)
            }
        } catch {
            if operationWasCancelled(error) {
                importStatusText = "Analysis canceled. The episode details already saved were kept."
            } else {
                importStatusText = ""
                presentAnalysisError(error)
            }
        }
    }

    @MainActor
    private func prepareCloudEpisode(
        _ imported: PodcastImportResult,
        preferredTranscript: String?,
        forceRefresh: Bool
    ) async {
        defer { isPreparingTranscript = false }
        do {
            guard let providerKey = AIAccountStore.apiKey() else { throw OpenRouterClientError.notConnected }
            let duration = imported.durationSeconds ?? estimateDurationFromTranscript(preferredTranscript ?? "")
            let count: Int? = promptCountMode == .manual ? selectedPromptCount : nil
            let (analysis, expectedURL, completedJobID) = try await CloudAnalysisClient().submitAndWait(
                title: titleText,
                audioURL: imported.audioURL,
                transcript: preferredTranscript,
                transcriptSource: imported.transcriptSource,
                duration: duration > 10 ? duration : nil,
                promptCount: count,
                model: AIAccountStore.selectedModelID(),
                providerAPIKey: providerKey,
                forceRefresh: forceRefresh,
                progress: statusReporter()
            )
            try await applyAnalysis(analysis, expectedAudioURL: expectedURL)
            CloudAnalysisClient.acknowledgeSavedAnalysis(jobID: completedJobID)
            selectedPromptCount = analysis.recommendedPromptCount
            importStatusText = "Episode brief, full transcript, and \(analysis.prompts.count) prompts are ready."
            AgoraHaptics.success()
        } catch {
            if CloudAnalysisClient.pendingAnalysis != nil, !operationWasCancelled(error) {
                importStatusText = "Your cloud analysis is still saved. Reopen this page to reconnect; no duplicate AI run has been started."
                return
            }
            if !operationWasCancelled(error), shouldFallBackToDirectAnalysis(error) {
                importStatusText = "Cloud analysis is unavailable. Continuing through your connected AI; keep Agora open for this run."
                await prepareCompleteEpisode(imported, preferredTranscript: preferredTranscript)
                return
            }
            importStatusText = "Episode details were saved, but cloud analysis could not finish."
            presentAnalysisError(error)
        }
    }

    /// A Sendable progress callback that hops to the main actor to update the status line.
    private func statusReporter() -> @Sendable (String) -> Void {
        let update: @MainActor @Sendable (String) -> Void = { status in
            importStatusText = status
        }
        return { status in
            Task { @MainActor in update(status) }
        }
    }

    private func shouldFallBackToDirectAnalysis(_ error: Error) -> Bool {
        if error is URLError || error is CloudAnalysisError { return true }
        return false
    }

    @MainActor
    private func resumeCloudAnalysisIfNeeded() {
        guard CloudAnalysisClient.isConfigured,
              CloudAnalysisClient.pendingAnalysis != nil,
              importTask == nil else { return }
        isPreparingTranscript = true
        importTask = Task {
            defer {
                isPreparingTranscript = false
                importTask = nil
            }
            do {
                guard let (analysis, expectedURL, completedJobID) = try await CloudAnalysisClient().resumePending(
                    progress: statusReporter()
                ) else { return }
                try await applyAnalysis(analysis, expectedAudioURL: expectedURL)
                CloudAnalysisClient.acknowledgeSavedAnalysis(jobID: completedJobID)
                selectedPromptCount = analysis.recommendedPromptCount
                importStatusText = "Your cloud analysis is complete and ready."
                AgoraHaptics.success()
            } catch {
                presentAnalysisError(error)
            }
        }
    }

    @MainActor
    private func applyImportedMetadata(
        _ imported: PodcastImportResult,
        sourceURL: URL,
        preferredTitle: String?,
        preferredTranscript: String?
    ) {
        let importedTitle = preferredTitle ?? imported.title
        let initialSummary = imported.publisherSummary
            ?? (imported.audioURL == episodeStore.episode.audioURL ? episodeStore.episode.summary : nil)

        titleText = importedTitle
        isLoadingSavedEpisode = true
        audioURLText = sourceURL.absoluteString
        loadedSourceText = normalizedSourceText(sourceURL.absoluteString)
        isLoadingSavedEpisode = false
        setTranscriptText(preferredTranscript ?? "")
        summaryText = initialSummary ?? ""
        if let duration = imported.durationSeconds { PlayerDurationCache.shared.duration = duration }
        episodeStore.importEpisode(
            title: importedTitle,
            audioURL: imported.audioURL,
            sourceURL: sourceURL,
            feedURL: imported.feedURL,
            episodeGUID: imported.episodeGUID,
            transcript: preferredTranscript,
            summary: initialSummary,
            durationSeconds: imported.durationSeconds,
            artworkURL: imported.artworkURL
        )
    }

    @MainActor
    private func prepareCompleteEpisode(
        _ imported: PodcastImportResult,
        preferredTranscript: String?
    ) async {
        defer { isPreparingTranscript = false }
        do {
            var transcript = preferredTranscript?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !PodcastPromptPolicy.transcriptAppearsComplete(
                transcript,
                duration: imported.durationSeconds
            ),
               let source = imported.transcriptSource {
                importStatusText = "Downloading the published transcript..."
                transcript = (try? await PodcastImportService().downloadTranscript(from: source)) ?? ""
            }

            try Task.checkCancellation()
            var transcriptionDuration: Double?
            if !PodcastPromptPolicy.transcriptAppearsComplete(
                transcript,
                duration: imported.durationSeconds
            ) {
                let transcription = try await AIService().transcribeAudio(at: imported.audioURL) { status in
                    Task { @MainActor in
                        guard isPreparingTranscript else { return }
                        importStatusText = status
                    }
                }
                transcript = transcription.transcript
                transcriptionDuration = transcription.duration
            }

            guard transcript.split(whereSeparator: { $0.isWhitespace }).count >= 120 else {
                throw AIServiceError.transcriptTooShort
            }
            setTranscriptText(transcript)
            if episodeStore.episode.audioURL == imported.audioURL {
                episodeStore.updateTranscript(transcript)
            }
            importStatusText = "Transcript saved. Building the episode brief and best questions..."

            let estimatedDuration = estimateDurationFromTranscript(transcript)
            let effectiveDuration = [transcriptionDuration, imported.durationSeconds, estimatedDuration]
                .compactMap { $0 }
                .first { $0.isFinite && $0 > 10 }
            let analysis = try await AIService().analyzeEpisode(
                title: titleText,
                audioURL: imported.audioURL,
                transcript: transcript,
                audioDuration: effectiveDuration,
                desiredCount: promptCountMode == .manual ? selectedPromptCount : nil,
                progress: { status in
                    Task { @MainActor in
                        guard isPreparingTranscript else { return }
                        importStatusText = status
                    }
                }
            )
            try await applyAnalysis(analysis, expectedAudioURL: imported.audioURL)
            if promptCountMode == .automatic {
                selectedPromptCount = analysis.recommendedPromptCount
            }
            importStatusText = "Episode brief, full transcript, and \(analysis.prompts.count) prompts are ready."
            AgoraHaptics.success()
        } catch {
            if operationWasCancelled(error) {
                importStatusText = "Analysis canceled. Saved episode details and transcript were kept."
            } else {
                importStatusText = "Episode details were saved, but analysis could not finish."
                presentAnalysisError(error)
            }
        }
    }

    @MainActor
    private func presentAnalysisError(_ error: Error) {
        if case AIAccountError.dataSharingPermissionRequired = error {
            showAIProcessingConsent = true
            return
        }
        if error is PromptEditorError {
            showInvalidURL = true
            return
        }
        analysisErrorMessage = error.localizedDescription
        AgoraHaptics.warning()
        if case OpenRouterClientError.freeCreditsUsedUp = error {
            // Mark the credits spent first: the app-wide notification can arrive after
            // this alert, and must then find nothing left to announce a second time.
            aiAccount.markFreeCreditsUsedUp()
            aiAccount.freeCreditsNoticePending = false
            analysisErrorMessage = freeCreditsUsedUpExplanation
            showConnectOwnAIAction = true
        } else {
            showConnectOwnAIAction = false
        }
        if case OpenRouterClientError.insufficientCredits = error {
            showProviderCreditsAction = true
        } else {
            showProviderCreditsAction = false
        }
        showAnalysisError = true
    }

    private var freeCreditsUsedUpExplanation: String {
        "\(AgoraFreeCredits.usedUpMessage) It takes about a minute, and this episode will continue once you're connected."
    }

    @MainActor
    private func applyAnalysis(_ analysis: EpisodeAnalysisResult, expectedAudioURL: URL) async throws {
        let requiredCount = requiredPromptCount(duration: analysis.duration)
        guard analysis.prompts.count >= requiredCount,
              PodcastPromptPolicy.hasAdequateCoverage(analysis.prompts, duration: analysis.duration) else {
            throw AIServiceError.noQualityPrompts
        }
        try await episodeStore.saveAnalysis(analysis, expectedAudioURL: expectedAudioURL)
        setTranscriptText(analysis.transcript)
        summaryText = analysis.summary
        if analysis.duration.isFinite, analysis.duration > 10 {
            PlayerDurationCache.shared.duration = analysis.duration
        }
    }

    private func validatedInputURL() throws -> URL {
        guard let url = PodcastSourceParser.urls(in: audioURLText).first else {
            throw PromptEditorError.invalidURL
        }
        return url
    }

    private var hasPendingSourceChange: Bool {
        !audioURLText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && normalizedSourceText(audioURLText) != loadedSourceText
    }

    private func normalizedSourceText(_ value: String) -> String {
        PodcastSourceParser.urls(in: value).first?.absoluteString
            ?? value.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func operationWasCancelled(_ error: Error) -> Bool {
        if error is CancellationError { return true }
        if let urlError = error as? URLError, urlError.code == .cancelled { return true }
        return Task.isCancelled
    }

    private func estimateDurationFromTranscript(_ transcript: String) -> Double {
        let words = transcript.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).count
        if words == 0 { return 0 }
        // 2.6 words/sec ~= 156 wpm typical spoken pace.
        let estimated = Double(words) / 2.6
        return max(180, min(86_400, estimated))
    }

    private func requiredPromptCount(duration: Double) -> Int {
        if promptCountMode == .manual { return selectedPromptCount }
        return PodcastPromptPolicy.minimumCount(for: duration)
    }

    private var promptEditorDurationSeconds: Double {
        let maxPrompt = episodeStore.episode.prompts.map(\.timestampSeconds).max() ?? 0
        return max(episodeStore.episode.durationSeconds ?? 0, PlayerDurationCache.shared.duration, maxPrompt + 60, 600)
    }
}

/// "Step N" header used by the editor cards. VoiceOver reads it as one element.
private struct EditorStepHeader: View {
    /// Nil outside the numbered import steps.
    let number: Int?
    let title: String
    let detail: String
    @ScaledMetric(relativeTo: .headline) private var badgeSize: CGFloat = 30

    var body: some View {
        HStack(alignment: .top, spacing: 11) {
            if let number {
                Text("\(number)")
                    .font(AgoraTheme.buttonFont)
                    .foregroundStyle(AgoraTheme.inkOnAccent)
                    .frame(width: badgeSize, height: badgeSize)
                    .background(Circle().fill(AgoraTheme.accentText))
            }

            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(AgoraTheme.cardTitleFont)
                    .foregroundStyle(AgoraTheme.ink)
                Text(detail)
                    .font(AgoraTheme.footnoteFont)
                    .foregroundStyle(AgoraTheme.inkMuted)
                    .lineLimit(2)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(number.map { "Step \($0): \(title)" } ?? title)
        .accessibilityValue(detail)
        .accessibilityAddTraits(.isHeader)
    }
}

private struct PromptTimelineCard: View {
    let noun: String
    let timestamps: [Double]
    let durationSeconds: Double
    let statusText: String
    let isResetDisabled: Bool
    let onReset: () -> Void

    var body: some View {
        AgoraCard {
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 12) {
                    Text("\(noun) timeline")
                        .font(AgoraTheme.footnoteFont.weight(.semibold))
                        .foregroundStyle(AgoraTheme.ink)
                    Spacer(minLength: 8)
                    Button(action: onReset) {
                        Label("Reset Progress", systemImage: "arrow.counterclockwise")
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                    }
                    .buttonStyle(AgoraOutlineButtonStyle())
                    .disabled(isResetDisabled)
                    .accessibilityLabel("Reset this episode's \(noun.lowercased()) progress")
                    .accessibilityHint("Clears answers and grades and rewinds this episode, keeping its questions and earned points")
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(Array(timestamps.enumerated()), id: \.offset) { _, seconds in
                            AgoraTag(text: formatEpisodeClock(seconds))
                        }
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(noun) times")
                .accessibilityValue(timestamps.map { formatEpisodeClock($0) }.joined(separator: ", "))
                Text("\(timestamps.count) questions across \(formatEpisodeClock(durationSeconds)).")
                    .font(AgoraTheme.footnoteFont)
                    .foregroundStyle(AgoraTheme.inkMuted)
                if !statusText.isEmpty {
                    Text(statusText)
                        .font(AgoraTheme.footnoteFont.weight(.semibold))
                        .foregroundStyle(AgoraTheme.accentText)
                        .accessibilityIdentifier("promptResetStatus")
                }
            }
        }
    }
}

/// Owns its own text state so typing a manual prompt only redraws this card.
private struct AddPromptCard: View {
    let noun: String
    let title: String
    let detail: String
    let episodeDuration: Double
    let onAdd: (Prompt) -> Void

    @State private var isExpanded = false
    @State private var timestampText = ""
    @State private var leadTime = 0.0
    @State private var question = ""
    @State private var answer = ""

    var body: some View {
        AgoraCard {
            VStack(alignment: .leading, spacing: 12) {
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        isExpanded.toggle()
                    }
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "plus.circle.fill")
                            .font(.title2.weight(.semibold))
                            .foregroundStyle(AgoraTheme.accentText)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(title)
                                .font(AgoraTheme.cardTitleFont)
                                .foregroundStyle(AgoraTheme.ink)
                            Text(detail)
                                .font(AgoraTheme.footnoteFont)
                                .foregroundStyle(AgoraTheme.inkMuted)
                        }
                        Spacer()
                        Image(systemName: "chevron.down")
                            .font(.footnote.weight(.bold))
                            .foregroundStyle(AgoraTheme.accentText)
                            .rotationEffect(.degrees(isExpanded ? 180 : 0))
                            .accessibilityHidden(true)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityValue(isExpanded ? "Expanded" : "Collapsed")

                if isExpanded {
                    Divider()

                    VStack(alignment: .leading, spacing: 4) {
                        Text("Answer heard by")
                            .font(AgoraTheme.footnoteFont.weight(.semibold))
                            .foregroundStyle(AgoraTheme.ink)
                        TextField("Time, like 31:20 or 1880", text: $timestampText)
                            .keyboardType(.numbersAndPunctuation)
                            .autocorrectionDisabled()
                            .submitLabel(.next)
                            .agoraFieldStyle()
                            .accessibilityHint("Minutes and seconds, or total seconds")
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("Extra delay: \(Int(leadTime))s after answer")
                                .font(AgoraTheme.footnoteFont)
                                .foregroundStyle(AgoraTheme.inkMuted)
                            Spacer()
                            Menu {
                                ForEach([0, 5, 10, 15, 20, 30], id: \.self) { step in
                                    Button("\(step)s") { leadTime = Double(step) }
                                }
                            } label: {
                                Text("Quick Select")
                            }
                            .buttonStyle(AgoraOutlineButtonStyle())
                        }
                        Slider(value: $leadTime, in: 0...60, step: 5)
                            .accessibilityLabel("Extra delay")
                            .accessibilityValue("\(Int(leadTime)) seconds")
                    }
                    .padding(.top, 4)

                    TextField("Question", text: $question, axis: .vertical)
                        .lineLimit(1...6)
                        .agoraFieldStyle()

                    TextField("Expected answer", text: $answer, axis: .vertical)
                        .lineLimit(1...6)
                        .agoraFieldStyle()

                    Button("Add \(noun)") {
                        addPrompt()
                    }
                    .buttonStyle(AgoraPillButtonStyle())
                    .disabled(validationMessage != nil)

                    if let validationMessage {
                        Text(validationMessage)
                            .font(AgoraTheme.footnoteFont)
                            .foregroundStyle(AgoraTheme.inkMuted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }

    private func addPrompt() {
        guard validationMessage == nil, let timestamp = parseEpisodeTimestamp(timestampText) else { return }
        onAdd(Prompt(
            id: UUID(),
            timestampSeconds: timestamp,
            question: question.trimmingCharacters(in: .whitespacesAndNewlines),
            expectedAnswer: answer.trimmingCharacters(in: .whitespacesAndNewlines),
            leadTimeSeconds: leadTime
        ))
        timestampText = ""
        question = ""
        answer = ""
        leadTime = 0
    }

    private var validationMessage: String? {
        let hasAnyInput = !timestampText.isEmpty || !question.isEmpty || !answer.isEmpty
        guard hasAnyInput else { return "Enter when the answer has been heard, the question, and its podcast-supported answer." }
        guard let timestamp = parseEpisodeTimestamp(timestampText) else {
            return "Enter the time as minutes:seconds (31:20) or total seconds (1880)."
        }
        guard timestamp >= 1, timestamp <= episodeDuration else {
            return "Choose a time between 0:01 and \(formatEpisodeClock(episodeDuration))."
        }
        guard !question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return "Enter the question to ask the listener."
        }
        guard !answer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return "Enter the answer supported by the podcast."
        }
        return nil
    }
}

private struct PromptRow: View {
    private enum Field: Hashable { case question, answer }

    let noun: String
    let index: Int
    let prompt: Prompt
    let episodeDuration: Double
    let onDelete: () -> Void
    /// The second argument asks for an animated update (used when a timing change re-sorts the list).
    let onUpdate: (Prompt, Bool) -> Void

    @State private var question: String
    @State private var expectedAnswer: String
    @State private var timestampSeconds: Double
    @State private var leadTimeSeconds: Double
    @State private var isExpanded = false
    @State private var showDeleteConfirmation = false
    @State private var isDraggingSlider = false
    @State private var hasPendingEdits = false
    @State private var commitTask: Task<Void, Never>?
    @FocusState private var focusedField: Field?

    init(noun: String, index: Int, prompt: Prompt, episodeDuration: Double, onDelete: @escaping () -> Void, onUpdate: @escaping (Prompt, Bool) -> Void) {
        self.noun = noun
        self.index = index
        self.prompt = prompt
        self.episodeDuration = episodeDuration
        self.onDelete = onDelete
        self.onUpdate = onUpdate
        _question = State(initialValue: prompt.question)
        _expectedAnswer = State(initialValue: prompt.expectedAnswer)
        _timestampSeconds = State(initialValue: min(max(prompt.timestampSeconds, 1), max(episodeDuration, 60)))
        _leadTimeSeconds = State(initialValue: prompt.leadTimeSeconds)
    }

    var body: some View {
        AgoraCard {
            VStack(alignment: .leading, spacing: 10) {
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        isExpanded.toggle()
                    }
                } label: {
                    HStack(alignment: .top, spacing: 10) {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 8) {
                                Text("\(noun) \(index + 1)")
                                    .font(AgoraTheme.cardTitleFont)
                                    .foregroundStyle(AgoraTheme.ink)
                                AgoraTag(text: positionLabel)
                            }
                            Text(question.isEmpty ? "Untitled question" : question)
                                .font(AgoraTheme.bodyFont)
                                .foregroundStyle(AgoraTheme.ink)
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)
                            Text("Ask after \(formatEpisodeClock(timestampSeconds))")
                                .font(AgoraTheme.footnoteFont)
                                .foregroundStyle(AgoraTheme.inkMuted)
                        }
                        Spacer()
                        Image(systemName: "chevron.down")
                            .font(.footnote.weight(.bold))
                            .foregroundStyle(AgoraTheme.accentText)
                            .rotationEffect(.degrees(isExpanded ? 180 : 0))
                            .padding(.top, 5)
                            .accessibilityHidden(true)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityValue(isExpanded ? "Expanded" : "Collapsed")
                .accessibilityHint("Shows this \(noun.lowercased())'s timing, wording, and answer")

                if isExpanded {
                    Divider()

                    HStack {
                        Text("\(noun) \(index + 1) settings")
                            .font(AgoraTheme.footnoteFont.weight(.semibold))
                            .foregroundStyle(AgoraTheme.ink)
                        Spacer()
                        Button(role: .destructive) {
                            showDeleteConfirmation = true
                        } label: {
                            Label("Delete", systemImage: "trash")
                        }
                        .buttonStyle(AgoraOutlineButtonStyle(role: .destructive))
                        .accessibilityLabel("Delete \(noun.lowercased()) \(index + 1)")
                        .confirmationDialog(
                            "Delete \(noun) \(index + 1)?",
                            isPresented: $showDeleteConfirmation,
                            titleVisibility: .visible
                        ) {
                            Button("Delete \(noun)", role: .destructive) {
                                commitTask?.cancel()
                                hasPendingEdits = false
                                AgoraHaptics.warning()
                                onDelete()
                            }
                            Button("Cancel", role: .cancel) {}
                        } message: {
                            Text("This question and its expected answer are removed from this episode.")
                        }
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("Answer heard by \(formatEpisodeClock(timestampSeconds))")
                                .font(AgoraTheme.footnoteFont)
                                .foregroundStyle(AgoraTheme.inkMuted)
                                .monospacedDigit()
                            Spacer()
                            Menu {
                                ForEach(quickSelectTimestamps, id: \.self) { value in
                                    Button(formatEpisodeClock(value)) {
                                        timestampSeconds = value
                                        commitNow(animated: true)
                                    }
                                }
                            } label: {
                                Text("Quick Select")
                            }
                            .buttonStyle(AgoraOutlineButtonStyle())
                        }
                        // Saved when the drag ends: committing every tick would re-sort the
                        // list under the listener's finger.
                        Slider(value: $timestampSeconds, in: timestampRange, step: timestampStep) { editing in
                            isDraggingSlider = editing
                            if !editing { commitNow(animated: true) }
                        }
                        .accessibilityLabel("Answer heard by")
                        .accessibilityValue(formatEpisodeClock(timestampSeconds))
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("Extra delay: \(Int(leadTimeSeconds))s after answer")
                                .font(AgoraTheme.footnoteFont)
                                .foregroundStyle(AgoraTheme.inkMuted)
                            Spacer()
                            Menu {
                                ForEach([0, 5, 10, 15, 20, 30], id: \.self) { step in
                                    Button("\(step)s") {
                                        leadTimeSeconds = Double(step)
                                        commitNow(animated: false)
                                    }
                                }
                            } label: {
                                Text("Quick Select")
                            }
                            .buttonStyle(AgoraOutlineButtonStyle())
                        }
                        Slider(value: $leadTimeSeconds, in: 0...60, step: 5) { editing in
                            isDraggingSlider = editing
                            if !editing { commitNow(animated: false) }
                        }
                        .accessibilityLabel("Extra delay")
                        .accessibilityValue("\(Int(leadTimeSeconds)) seconds")
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        Text("Question")
                            .font(AgoraTheme.footnoteFont.weight(.semibold))
                            .foregroundStyle(AgoraTheme.ink)
                        TextField("Question", text: $question, axis: .vertical)
                            .lineLimit(1...8)
                            .focused($focusedField, equals: .question)
                            .agoraFieldStyle()
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        Text("Expected Answer")
                            .font(AgoraTheme.footnoteFont.weight(.semibold))
                            .foregroundStyle(AgoraTheme.ink)
                        TextField("Expected answer", text: $expectedAnswer, axis: .vertical)
                            .lineLimit(1...8)
                            .focused($focusedField, equals: .answer)
                            .agoraFieldStyle()
                    }

                    HStack(spacing: 6) {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(AgoraTheme.accentText)
                            .accessibilityHidden(true)
                        Text("Changes save automatically")
                            .font(AgoraTheme.footnoteFont)
                            .foregroundStyle(AgoraTheme.inkMuted)
                    }
                }
            }
        }
        // Text edits save after a short pause or when the field loses focus; slider
        // changes from VoiceOver adjustments (which have no drag) save the same way.
        .onValueChange(of: question) { _ in scheduleCommit() }
        .onValueChange(of: expectedAnswer) { _ in scheduleCommit() }
        .onValueChange(of: timestampSeconds) { _ in if !isDraggingSlider { scheduleCommit(animated: true) } else { hasPendingEdits = true } }
        .onValueChange(of: leadTimeSeconds) { _ in if !isDraggingSlider { scheduleCommit() } else { hasPendingEdits = true } }
        .onValueChange(of: focusedField) { field in
            if field == nil { commitNow(animated: false) }
        }
        .onDisappear { commitNow(animated: false) }
    }

    private func scheduleCommit(animated: Bool = false) {
        hasPendingEdits = true
        commitTask?.cancel()
        commitTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard !Task.isCancelled else { return }
            commitNow(animated: animated)
        }
    }

    private func commitNow(animated: Bool) {
        commitTask?.cancel()
        commitTask = nil
        guard hasPendingEdits else { return }
        hasPendingEdits = false
        let updated = Prompt(
            id: prompt.id,
            timestampSeconds: min(max(timestampSeconds, 1), max(episodeDuration, 60)),
            question: question.trimmingCharacters(in: .whitespacesAndNewlines),
            expectedAnswer: expectedAnswer.trimmingCharacters(in: .whitespacesAndNewlines),
            leadTimeSeconds: leadTimeSeconds,
            timingVerified: prompt.timingVerified
        )
        onUpdate(updated, animated)
    }

    private var positionLabel: String {
        let progress = timestampSeconds / max(episodeDuration, 1)
        switch progress {
        case ..<0.34: return "Beginning"
        case ..<0.67: return "Middle"
        default: return "Late"
        }
    }

    private var timestampRange: ClosedRange<Double> {
        1...max(episodeDuration, 60)
    }

    private var timestampStep: Double {
        let duration = max(episodeDuration, 1)
        if duration >= 10_800 { return 60 } // 3h+
        if duration >= 3_600 { return 30 }  // 1h+
        if duration >= 1_200 { return 15 }  // 20m+
        return 5
    }

    private var quickSelectTimestamps: [Double] {
        let r = timestampRange
        let span = r.upperBound - r.lowerBound
        guard span > 1 else { return [r.lowerBound] }
        let step = span / 4
        return (0...4).map { i in
            (r.lowerBound + (Double(i) * step)).rounded()
        }
    }
}

/// "m:ss", or "h:mm:ss" past an hour.
private func formatEpisodeClock(_ seconds: Double) -> String {
    guard seconds.isFinite else { return "0:00" }
    let total = max(Int(seconds.rounded()), 0)
    let hours = total / 3600
    let minutes = (total % 3600) / 60
    let remainder = total % 60
    if hours > 0 { return String(format: "%d:%02d:%02d", hours, minutes, remainder) }
    return String(format: "%d:%02d", minutes, remainder)
}

/// Accepts "1880", "1880.5", "31:20" or "1:02:03".
private func parseEpisodeTimestamp(_ text: String) -> Double? {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return nil }
    let parts = trimmed.split(separator: ":", omittingEmptySubsequences: false)
    guard (1...3).contains(parts.count) else { return nil }
    if parts.count == 1 {
        guard let seconds = Double(trimmed), seconds.isFinite else { return nil }
        return seconds
    }
    var total = 0.0
    for (offset, part) in parts.enumerated() {
        guard let value = Double(part), value.isFinite, value >= 0 else { return nil }
        // Minutes and seconds after the first field must stay under 60.
        if offset > 0, value >= 60 { return nil }
        total = total * 60 + value
    }
    return total
}
