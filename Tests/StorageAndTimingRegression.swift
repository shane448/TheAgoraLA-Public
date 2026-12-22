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
        print("PASS: multiple imports survive relaunch; caption evidence timing; legacy decoding; damaged library preservation; coalesced saves; tolerant library loading with backup.")
    }
}
