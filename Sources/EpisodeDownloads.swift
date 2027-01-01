import AVFoundation
import Combine
import Foundation

/// Full audio files live in Application Support, alongside (but separate from) the
/// library. Keep publisher URLs in Episode so imports, analysis and identity still work.
@MainActor
final class EpisodeDownloads: ObservableObject {
    static let shared = EpisodeDownloads()

    enum Status: Equatable {
        case notDownloaded
        case downloading(Double?)
        case downloaded
        case failed(String)
    }

    private struct SavedAudio: Codable {
        let sourceURL: URL
        let filename: String
        let bytes: Int64
    }

    typealias Downloader = @Sendable (URLRequest, @escaping @Sendable (Double?) -> Void) async throws -> (URL, URLResponse)

    @Published private(set) var revision = 0
    @Published private var transfers: [UUID: Status] = [:]
    private var saved: [UUID: SavedAudio] = [:]
    private var tasks: [UUID: (id: UUID, task: Task<Void, Never>)] = [:]
    private let directory: URL
    private let downloader: Downloader
    private var indexURL: URL { directory.appendingPathComponent("downloads.json") }

    init(directory: URL? = nil, downloader: @escaping Downloader = { request, progress in
        try await EpisodeDownloads.fetchAudio(request, progress: progress)
    }) {
        self.directory = directory ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("TheAgoraLA/DownloadedEpisodes", isDirectory: true)
        self.downloader = downloader
        if let data = try? Data(contentsOf: indexURL),
           let entries = try? JSONDecoder().decode([UUID: SavedAudio].self, from: data) {
            saved = entries
        }
    }

    func localURL(for episode: Episode) -> URL? {
        guard let entry = saved[episode.id], entry.sourceURL == episode.audioURL,
              entry.filename == (entry.filename as NSString).lastPathComponent else { return nil }
        let url = directory.appendingPathComponent(entry.filename)
        guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
              Int64(size) == entry.bytes, size > 0 else { return nil }
        return url
    }

    func playbackURL(for episode: Episode) -> URL { localURL(for: episode) ?? episode.audioURL }

    func status(for episode: Episode) -> Status {
        if localURL(for: episode) != nil { return .downloaded }
        return transfers[episode.id] ?? .notDownloaded
    }

    func startDownload(_ episode: Episode) {
        guard !episode.audioURL.isFileURL, localURL(for: episode) == nil, tasks[episode.id] == nil else { return }
        let transferID = UUID()
        transfers[episode.id] = .downloading(nil)
        let task = Task { [weak self] in
            guard let self else { return }
            do {
                var request = URLRequest(url: episode.audioURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 60)
                request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
                let (temporaryURL, response) = try await downloader(request) { [weak self] progress in
                    Task { @MainActor in
                        guard let self, self.tasks[episode.id]?.id == transferID else { return }
                        self.transfers[episode.id] = .downloading(progress.map { min(max($0, 0), 0.99) })
                    }
                }
                defer { try? FileManager.default.removeItem(at: temporaryURL) }
                try Task.checkCancellation()
                // Never label a partial response, error page or empty file as offline-ready.
                guard let http = response as? HTTPURLResponse, http.statusCode == 200,
                      http.value(forHTTPHeaderField: "Content-Range") == nil else { throw DownloadError.incomplete }
                let mime = response.mimeType?.lowercased() ?? ""
                guard !mime.contains("html"), !mime.contains("json"), !mime.contains("mpegurl") else { throw DownloadError.invalidAudio }
                let size = try temporaryURL.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
                guard size > 0, response.expectedContentLength <= 0 || Int64(size) == response.expectedContentLength else {
                    throw DownloadError.incomplete
                }
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                var excludedDirectory = directory
                var values = URLResourceValues()
                values.isExcludedFromBackup = true
                try excludedDirectory.setResourceValues(values)
                let suffix = Self.audioExtension(for: response, source: episode.audioURL)
                let filename = "\(episode.id.uuidString)-\(transferID.uuidString).\(suffix)"
                let destination = directory.appendingPathComponent(filename)
                try FileManager.default.moveItem(at: temporaryURL, to: destination)
                // URLSession's temporary file can have an unrecognizable suffix.
                // Validate with the audio extension before publishing it in the index.
                var committed = false
                defer { if !committed { try? FileManager.default.removeItem(at: destination) } }
                try FileManager.default.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication], ofItemAtPath: destination.path)
                let asset = AVURLAsset(url: destination)
                let playable = try await asset.load(.isPlayable)
                let duration = try await asset.load(.duration).seconds
                guard playable, duration.isFinite, duration > 0 else { throw DownloadError.invalidAudio }
                try Task.checkCancellation()
                guard tasks[episode.id]?.id == transferID else { return }
                var updated = saved
                updated[episode.id] = SavedAudio(sourceURL: episode.audioURL, filename: filename, bytes: Int64(size))
                try JSONEncoder().encode(updated).write(to: indexURL, options: .atomic)
                if let old = saved[episode.id] { try? FileManager.default.removeItem(at: directory.appendingPathComponent(old.filename)) }
                saved = updated
                committed = true
                tasks[episode.id] = nil
                transfers[episode.id] = nil
                revision += 1
            } catch {
                guard tasks[episode.id]?.id == transferID else { return }
                tasks[episode.id] = nil
                transfers[episode.id] = .failed(Self.message(for: error))
            }
        }
        tasks[episode.id] = (transferID, task)
    }

    func cancelDownload(for id: UUID) {
        tasks.removeValue(forKey: id)?.task.cancel()
        transfers[id] = nil
    }

    func removeDownload(for id: UUID) {
        cancelDownload(for: id)
        guard let entry = saved[id] else { return }
        do {
            let file = directory.appendingPathComponent(entry.filename)
            if FileManager.default.fileExists(atPath: file.path) { try FileManager.default.removeItem(at: file) }
            saved[id] = nil
            try JSONEncoder().encode(saved).write(to: indexURL, options: .atomic)
            revision += 1
        } catch {
            transfers[id] = .failed("The download could not be removed. Please try again.")
            revision += 1
        }
    }

    private nonisolated static func fetchAudio(_ request: URLRequest, progress: @escaping @Sendable (Double?) -> Void) async throws -> (URL, URLResponse) {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForResource = 60 * 60
        configuration.waitsForConnectivity = false
        let session = URLSession(configuration: configuration)
        defer { session.finishTasksAndInvalidate() }
        return try await session.download(for: request, delegate: DownloadProgress(progress))
    }

    private nonisolated static func audioExtension(for response: URLResponse, source: URL) -> String {
        switch response.mimeType?.lowercased() {
        case "audio/mpeg", "audio/mp3": return "mp3"
        case "audio/mp4", "audio/x-m4a": return "m4a"
        case "audio/wav", "audio/x-wav", "audio/wave": return "wav"
        case "audio/aac": return "aac"
        case "audio/flac", "audio/x-flac": return "flac"
        default:
            let suffix = source.pathExtension.lowercased()
            return ["mp3", "m4a", "mp4", "wav", "aac", "flac", "aiff", "caf"].contains(suffix) ? suffix : "mp3"
        }
    }

    private static func message(for error: Error) -> String {
        if let error = error as? DownloadError { return error.localizedDescription }
        if (error as? URLError)?.code == .notConnectedToInternet {
            return "Connect to the internet to download this episode, then listen offline."
        }
        return "The episode wasn't fully downloaded. Check your connection and available storage, then retry."
    }

    private enum DownloadError: LocalizedError {
        case incomplete, invalidAudio
        var errorDescription: String? {
            switch self {
            case .incomplete: return "The publisher didn't send the full episode. Please retry the download."
            case .invalidAudio: return "This link didn't provide a playable audio file. Try importing the episode again."
            }
        }
    }
}

private final class DownloadProgress: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    let update: @Sendable (Double?) -> Void
    // URLSession delivers delegate calls on its serial queue. Whole percentages
    // keep a long download from scheduling thousands of main-actor updates.
    private var lastPercent = -1
    init(_ update: @escaping @Sendable (Double?) -> Void) { self.update = update }
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {}
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        guard totalBytesExpectedToWrite > 0 else { return }
        let progress = Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)
        let percent = Int(progress * 100)
        guard percent != lastPercent else { return }
        lastPercent = percent
        update(progress)
    }
}
