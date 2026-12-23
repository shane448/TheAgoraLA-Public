import Foundation

// Foundation-only harness for the production models and storage code.
protocol ObservableObject: AnyObject {}
@propertyWrapper struct Published<Value> { var wrappedValue: Value }
enum CloudAnalysisError: Error { case service(String) }
struct EpisodeAnalysisResult {
    let transcript: String
    let duration: Double
    let summary: String
    let prompts: [Prompt]
}

@main struct StorageAndTimingRegression {
    @MainActor static func main() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("agora-regression-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = EpisodeStore(storageDirectory: directory)
        let analysis = EpisodeAnalysisResult(transcript: "Prepared transcript", duration: 3600, summary: "Prepared summary", prompts: [])
        for name in ["first", "second"] {
            let url = URL(string: "https://example.com/\(name).mp3")!
            store.importEpisode(title: name, audioURL: url, sourceURL: url, feedURL: nil, episodeGUID: nil, transcript: nil, summary: nil, durationSeconds: 3600)
            try await store.saveAnalysis(analysis, expectedAudioURL: url)
        }
        let reopened = EpisodeStore(storageDirectory: directory)
        await reopened.loadLibraryIfNeeded()
        precondition(Set(reopened.savedEpisodes.map(\.title)).isSuperset(of: ["first", "second"]), "An import disappeared before the library was opened.")
        precondition(reopened.episode.title == "second", "The active episode was not restored.")

        let text = TranscriptTiming.annotate([
            TimedTranscriptSegment(start: 2100, end: 2103, text: "Attention lets another person's reasoning"),
            TimedTranscriptSegment(start: 2103, end: 2107, text: "change your view of the argument."),
        ])
        precondition(TranscriptTiming.evidenceEnd(quote: "Attention lets another person's reasoning change your view of the argument", transcript: text) == 2107)
        precondition(TranscriptTiming.evidenceEnd(quote: "An invented passage that was never spoken in this episode", transcript: text) == nil)
        let legacy = Data(#"{"id":"11111111-1111-1111-1111-111111111111","timestampSeconds":42,"question":"Question","expectedAnswer":"Answer"}"#.utf8)
        let legacyPrompt = try JSONDecoder().decode(Prompt.self, from: legacy)
        precondition(legacyPrompt.timingVerified == false)

        let libraryURL = directory.appendingPathComponent("episode-library.json")

        // A burst of edits is coalesced, and the newest one is what reaches disk.
        for index in 1...25 { reopened.updateTitle("edit \(index)") }
        try await reopened.saveAnalysis(analysis, expectedAudioURL: reopened.episode.audioURL)
        let afterBurst = EpisodeStore(storageDirectory: directory)
        await afterBurst.loadLibraryIfNeeded()
        precondition(afterBurst.episode.title == "edit 25", "The newest edit was not the one saved.")
        precondition(afterBurst.savedEpisodes.contains { $0.title == "edit 25" }, "The library missed the newest edit.")

        // Deleting the episode in the player moves on to another one, and it stays deleted.
        let removedID = afterBurst.episode.id
        afterBurst.deleteSavedEpisode(id: removedID)
        precondition(afterBurst.episode.id != removedID, "The deleted episode is still in the player.")
        precondition(afterBurst.savedEpisodes.contains { $0.id == afterBurst.episode.id }, "The player skipped the remaining episodes.")
        try await afterBurst.saveAnalysis(analysis, expectedAudioURL: afterBurst.episode.audioURL)
        let afterDelete = EpisodeStore(storageDirectory: directory)
        await afterDelete.loadLibraryIfNeeded()
        precondition(!afterDelete.savedEpisodes.contains { $0.id == removedID }, "A deleted episode came back.")
        for episode in afterDelete.savedEpisodes { afterDelete.deleteSavedEpisode(id: episode.id) }
        precondition(afterDelete.savedEpisodes.isEmpty && afterDelete.episode.audioURL.isFileURL, "Deleting everything must leave the player empty.")

        // The deletions above save in the background; wait for them before reading the file.
        try await afterDelete.saveAnalysis(analysis, expectedAudioURL: afterDelete.episode.audioURL)
        try await checkArchiving()

        // One unreadable episode no longer hides the rest, and the original file is kept.
        let intact = try Data(contentsOf: libraryURL)
        var entries = try JSONSerialization.jsonObject(with: intact) as! [Any]
        let readableCount = entries.count
        entries.append(["id": "not-a-uuid", "title": 7])
        let partlyDamaged = try JSONSerialization.data(withJSONObject: entries)
        try partlyDamaged.write(to: libraryURL)
        let tolerant = EpisodeStore(storageDirectory: directory)
        await tolerant.loadLibraryIfNeeded()
        precondition(tolerant.isLibraryLoaded && tolerant.saveError == nil, "One damaged episode blocked the library.")
        precondition(tolerant.savedEpisodes.count == readableCount, "Readable episodes were lost.")
        let backups = EpisodeLibraryFile.backupURLs(beside: libraryURL)
        precondition(backups.count == 1 && (try? Data(contentsOf: backups[0])) == partlyDamaged, "The original library was not backed up.")
        _ = try EpisodeLibraryFile.read(from: libraryURL)
        precondition(EpisodeLibraryFile.backupURLs(beside: libraryURL).count == 1, "The same file was backed up twice.")
        try intact.write(to: libraryURL)
        backups.forEach { try? FileManager.default.removeItem(at: $0) }

        let damaged = Data("intentionally damaged test data".utf8)
        try damaged.write(to: libraryURL)
        let damagedStore = EpisodeStore(storageDirectory: directory)
        await damagedStore.loadLibraryIfNeeded()
        precondition(!damagedStore.isLibraryLoaded && damagedStore.saveError != nil)
        do {
            try await damagedStore.saveAnalysis(analysis, expectedAudioURL: damagedStore.episode.audioURL)
            preconditionFailure("A damaged library was silently replaced.")
        } catch { }
        let retained = try Data(contentsOf: libraryURL)
        precondition(retained == damaged)
        print("PASS: multiple imports survive relaunch; caption evidence timing; legacy decoding; damaged library preservation; coalesced saves; tolerant library loading with backup; archiving to the Backlog and back.")
    }

    /// Archived podcasts leave the player and the list but keep everything, across relaunches.
    @MainActor static func checkArchiving() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("agora-archive-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        func episode(_ title: String) -> Episode {
            Episode(id: UUID(), title: title, audioURL: URL(string: "https://example.com/\(title).mp3")!, sourceURL: nil, prompts: [],
                    feedURL: nil, episodeGUID: nil, transcript: "Words of \(title)", summary: nil, durationSeconds: 3600)
        }
        func reopen() async -> EpisodeStore {
            let store = EpisodeStore(storageDirectory: directory)
            await store.loadLibraryIfNeeded()
            return store
        }
        let one = episode("one"), two = episode("two"), three = episode("three")
        let store = await reopen()
        for saved in [one, two] { try await store.saveEpisode(saved) }
        try await store.saveEpisode(three, makeActive: true)

        // Archiving what's in the player moves on to a podcast that isn't archived.
        store.archive(id: two.id)
        store.archive(id: three.id)
        store.archive(id: three.id)
        precondition(store.archivedIDs == [three.id, two.id], "The Backlog must list each podcast once, newest first.")
        precondition(store.episode.id == one.id, "The player must move to a podcast that isn't archived.")
        precondition(store.savedEpisodes.count == 3, "Archiving must not delete anything.")
        store.deleteSavedEpisode(id: one.id)
        precondition(store.episode.audioURL.isFileURL, "Deleting the last podcast on the home screen must not play an archived one.")

        // New questions for an archived podcast don't bring it back.
        try await store.saveEpisode(two)
        let relaunched = await reopen()
        precondition(relaunched.archivedIDs == [three.id, two.id], "The Backlog was lost on relaunch.")
        precondition(relaunched.savedEpisodes.first { $0.id == three.id }?.transcript == "Words of three", "An archived podcast lost its contents.")

        // Moving one back puts it first; playing one moves it back too.
        relaunched.restore(id: two.id)
        precondition(relaunched.savedEpisodes.first?.id == two.id && relaunched.archivedIDs == [three.id], "Moving a podcast back failed.")
        precondition(relaunched.episode.audioURL.isFileURL, "Moving a podcast back must not change the player.")
        precondition(relaunched.selectEpisode(id: three.id) && relaunched.archivedIDs.isEmpty, "A podcast in the player is still in the Backlog.")

        // Deleting from the Backlog removes it for good.
        relaunched.archive(id: two.id)
        relaunched.deleteSavedEpisode(id: two.id)
        precondition(relaunched.archivedIDs.isEmpty && relaunched.episode.id == three.id, "Deleting from the Backlog changed the player.")
        try await relaunched.saveEpisode(three)
        let final = await reopen()
        precondition(final.archivedIDs.isEmpty && final.savedEpisodes.map(\.id) == [three.id], "The Backlog wasn't saved.")
    }
}
