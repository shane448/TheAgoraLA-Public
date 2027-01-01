import AVFoundation
import Network
import XCTest
@testable import TheAgoraLA

/// Serves only audio generated inside these tests. Stopping it proves that later
/// playback and reopening use the durable local file, rather than a stream/cache.
private final class AudioFixtureServer: @unchecked Sendable {
    private let listener: NWListener
    private let queue = DispatchQueue(label: "Agora.downloadFixture")
    private let body: Data
    private let status: Int
    private let extraHeaders: String

    init(body: Data, status: Int = 200, extraHeaders: String = "") throws {
        listener = try NWListener(using: .tcp, on: .any)
        self.body = body
        self.status = status
        self.extraHeaders = extraHeaders
    }

    func start() async throws -> URL {
        listener.newConnectionHandler = { [body, status, extraHeaders, queue] connection in
            connection.start(queue: queue)
            connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { request, _, _, _ in
                var content = body, responseStatus = status, headers = extraHeaders
                let requestText = String(data: request ?? Data(), encoding: .utf8) ?? ""
                if status == 200, let line = requestText.components(separatedBy: "\r\n").first(where: { $0.lowercased().hasPrefix("range: bytes=") }) {
                    let range = line.dropFirst("Range: bytes=".count).split(separator: "-", omittingEmptySubsequences: false)
                    let start = Int(range.first ?? "0") ?? 0
                    let end = min(Int(range.count > 1 ? range[1] : "") ?? (body.count - 1), body.count - 1)
                    if start <= end, start >= 0 {
                        content = body.subdata(in: start..<(end + 1))
                        responseStatus = 206
                        headers += "Content-Range: bytes \(start)-\(end)/\(body.count)\r\n"
                    }
                }
                var response = Data("HTTP/1.1 \(responseStatus) Response\r\nContent-Type: audio/wav\r\nAccept-Ranges: bytes\r\nContent-Length: \(content.count)\r\n\(headers)Connection: close\r\n\r\n".utf8)
                response.append(content)
                connection.send(content: response, completion: .contentProcessed { _ in connection.cancel() })
            }
        }
        return try await withCheckedThrowingContinuation { continuation in
            listener.stateUpdateHandler = { [listener] state in
                switch state {
                case .ready:
                    listener.stateUpdateHandler = nil
                    continuation.resume(returning: URL(string: "http://localhost:\(listener.port!.rawValue)/episode.wav")!)
                case .failed(let error):
                    listener.stateUpdateHandler = nil
                    continuation.resume(throwing: error)
                default: break
                }
            }
            listener.start(queue: queue)
        }
    }

    func stop() { listener.cancel() }
}

private actor PendingAudioDownload {
    private var waiter: CheckedContinuation<(URL, URLResponse), Error>?
    var isWaiting: Bool { waiter != nil }
    func fetch() async throws -> (URL, URLResponse) {
        try await withCheckedThrowingContinuation { waiter = $0 }
    }
    func finish(_ result: (URL, URLResponse)) { waiter?.resume(returning: result); waiter = nil }
}

@MainActor
final class EpisodeDownloadTests: XCTestCase {
    private var directories: [URL] = []
    private var players: [PlayerViewModel] = []

    override func tearDown() async throws {
        for player in players {
            player.audioManager.pause()
            UserDefaults.standard.removeObject(forKey: "TheAgoraLA.PlaybackPosition.\(player.episode.id.uuidString)")
            UserDefaults.standard.removeObject(forKey: "TheAgoraLA.PromptHistory.\(player.episode.id.uuidString)")
        }
        players = []
        for directory in directories { try? FileManager.default.removeItem(at: directory) }
        directories = []
        try await super.tearDown()
    }

    private func directory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("agora-download-test-\(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        directories.append(url)
        return url
    }

    private func audio(in directory: URL) throws -> URL {
        let url = directory.appendingPathComponent("fixture-\(UUID()).wav")
        let format = AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1)!
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 320_000)!
        buffer.frameLength = buffer.frameCapacity
        buffer.floatChannelData![0].initialize(repeating: 0, count: Int(buffer.frameLength))
        let file = try AVAudioFile(forWriting: url, settings: format.settings)
        try file.write(from: buffer)
        return url
    }

    private func episode(_ url: URL, id: UUID = UUID()) -> Episode {
        Episode(id: id, title: "Download regression", audioURL: url, prompts: [], transcript: "Saved transcript", summary: "Saved brief", durationSeconds: 20)
    }

    private func eventually(_ predicate: () -> Bool, file: StaticString = #filePath, line: UInt = #line) async {
        let deadline = Date().addingTimeInterval(8)
        while !predicate(), Date() < deadline { try? await Task.sleep(nanoseconds: 20_000_000) }
        XCTAssertTrue(predicate(), file: file, line: line)
    }

    private func waitForDownload(_ downloads: EpisodeDownloads, _ episode: Episode) async {
        await eventually {
            switch downloads.status(for: episode) {
            case .downloaded, .failed: return true
            default: return false
            }
        }
    }

    func testFullHTTPDownloadSurvivesReopeningAndPlaysWithServerStopped() async throws {
        let root = try directory()
        let fixture = try audio(in: root)
        let body = try Data(contentsOf: fixture)
        let server = try AudioFixtureServer(body: body)
        defer { server.stop() }
        let remote = try await server.start()
        let original = episode(remote)
        let downloadsDirectory = root.appendingPathComponent("downloads")
        let downloads = EpisodeDownloads(directory: downloadsDirectory)
        downloads.startDownload(original)
        downloads.startDownload(original) // A second tap must not start a second transfer.
        await waitForDownload(downloads, original)
        XCTAssertEqual(downloads.status(for: original), .downloaded)
        let local = try XCTUnwrap(downloads.localURL(for: original))
        XCTAssertEqual(try Data(contentsOf: local), body)
        XCTAssertTrue(try downloadsDirectory.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true)

        let library = EpisodeStore(storageDirectory: root)
        await library.loadLibraryIfNeeded()
        try await library.saveEpisode(original, makeActive: true)
        server.stop()
        let reopenedLibrary = EpisodeStore(storageDirectory: root)
        await reopenedLibrary.loadLibraryIfNeeded()
        let reopened = EpisodeDownloads(directory: downloadsDirectory)
        let restoredEpisode = reopenedLibrary.episode
        XCTAssertEqual(restoredEpisode.audioURL, remote, "Keep the publisher URL and episode identity intact")
        XCTAssertEqual(restoredEpisode.transcript, original.transcript)
        XCTAssertEqual(restoredEpisode.summary, original.summary)
        XCTAssertEqual(reopened.status(for: restoredEpisode), .downloaded)
        UserDefaults.standard.set(6.0, forKey: "TheAgoraLA.PlaybackPosition.\(original.id.uuidString)")
        let player = PlayerViewModel(downloads: reopened)
        players.append(player)
        player.updateEpisode(restoredEpisode)
        await eventually { player.audioManager.duration > 1 && player.currentTime >= 5.5 }
        XCTAssertEqual(player.audioManager.loadedURL, local)
        player.play()
        await eventually { player.currentTime > 6.4 }
        XCTAssertNil(player.audioManager.playbackError)
        player.audioManager.pause()
        player.appDidEnterBackground()
        XCTAssertGreaterThan(UserDefaults.standard.double(forKey: "TheAgoraLA.PlaybackPosition.\(original.id.uuidString)"), 6)
    }

    func testFinishingDownloadSwapsPlayingStreamWithoutResettingPosition() async throws {
        let root = try directory()
        let server = try AudioFixtureServer(body: Data(contentsOf: audio(in: root)))
        defer { server.stop() }
        let original = episode(try await server.start())
        let downloads = EpisodeDownloads(directory: root.appendingPathComponent("downloads"))
        let player = PlayerViewModel(downloads: downloads)
        players.append(player)
        player.updateEpisode(original)
        player.audioManager.seek(to: 6)
        await eventually { player.audioManager.duration > 1 && player.currentTime >= 5.5 }
        player.play()
        downloads.startDownload(original)
        await waitForDownload(downloads, original)
        XCTAssertEqual(downloads.status(for: original), .downloaded)
        await eventually { player.audioManager.loadedURL?.isFileURL == true }
        XCTAssertGreaterThan(player.currentTime, 5.5)
        server.stop()
        await eventually { player.currentTime > 6.5 }
        XCTAssertTrue(player.audioManager.isPlaying)
        XCTAssertNil(player.audioManager.playbackError)
    }

    func testSourceSwapKeepsActiveCheckInHeld() async throws {
        let root = try directory()
        let fixture = try audio(in: root)
        let player = AudioPlayerManager()
        player.load(url: fixture)
        await eventually { player.duration > 1 }
        player.seek(to: 7)
        player.setPlaybackHeld(true)
        player.replaceSource(url: fixture)
        await eventually { player.duration > 1 }
        XCTAssertTrue(player.playbackIsHeld)
        XCTAssertFalse(player.isPlaying)
        XCTAssertEqual(player.currentTime, 7, accuracy: 0.5)
    }

    func testPartialAndInvalidResponsesNeverBecomeOfflineReady() async throws {
        let root = try directory()
        let body = try Data(contentsOf: audio(in: root))
        for (status, data, headers) in [(206, body, "Content-Range: bytes 0-999/9999\r\n"),
                                      (200, Data("not audio".utf8), ""),
                                      (404, body, "")] {
            let server = try AudioFixtureServer(body: data, status: status, extraHeaders: headers)
            let original = episode(try await server.start())
            let downloads = EpisodeDownloads(directory: root.appendingPathComponent(UUID().uuidString))
            downloads.startDownload(original)
            await waitForDownload(downloads, original)
            server.stop()
            guard case .failed = downloads.status(for: original) else { XCTFail("Invalid response became downloaded"); continue }
            XCTAssertNil(downloads.localURL(for: original))
            XCTAssertEqual(downloads.playbackURL(for: original), original.audioURL)
        }
    }

    func testCancellationIgnoresLateCompletionAndRetrySucceeds() async throws {
        let root = try directory()
        let pending = PendingAudioDownload()
        let downloads = EpisodeDownloads(directory: root.appendingPathComponent("downloads"), downloader: { _, _ in try await pending.fetch() })
        let original = episode(URL(string: "https://example.invalid/episode.wav")!)
        let body = try Data(contentsOf: audio(in: root))
        let response = HTTPURLResponse(url: original.audioURL, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "audio/wav", "Content-Length": String(body.count)])!
        downloads.startDownload(original)
        while !(await pending.isWaiting) { await Task.yield() }
        downloads.cancelDownload(for: original.id)
        let cancelled = root.appendingPathComponent("cancelled.wav")
        try body.write(to: cancelled)
        await pending.finish((cancelled, response))
        await eventually { !FileManager.default.fileExists(atPath: cancelled.path) }
        XCTAssertEqual(downloads.status(for: original), .notDownloaded)
        XCTAssertNil(downloads.localURL(for: original))

        downloads.startDownload(original)
        while !(await pending.isWaiting) { await Task.yield() }
        let retried = root.appendingPathComponent("retry.wav")
        try body.write(to: retried)
        await pending.finish((retried, response))
        await waitForDownload(downloads, original)
        XCTAssertEqual(downloads.status(for: original), .downloaded)
        let local = try XCTUnwrap(downloads.localURL(for: original))
        downloads.removeDownload(for: original.id)
        XCTAssertFalse(FileManager.default.fileExists(atPath: local.path))
        XCTAssertEqual(downloads.status(for: original), .notDownloaded)
        XCTAssertNil(EpisodeDownloads(directory: root.appendingPathComponent("downloads")).localURL(for: original))
    }

    func testTruncatedOrMissingLocalFileAndChangedSourceAreNotOfflineReady() async throws {
        let root = try directory()
        let source = try audio(in: root)
        let downloadsDirectory = root.appendingPathComponent("downloads")
        let downloads = EpisodeDownloads(directory: downloadsDirectory, downloader: { request, _ in
            let temporary = root.appendingPathComponent("download.wav")
            try FileManager.default.copyItem(at: source, to: temporary)
            let bytes = try temporary.resourceValues(forKeys: [.fileSizeKey]).fileSize!
            return (temporary, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "audio/wav", "Content-Length": String(bytes)])!)
        })
        let original = episode(URL(string: "https://example.invalid/episode.wav")!)
        downloads.startDownload(original)
        await waitForDownload(downloads, original)
        let local = try XCTUnwrap(downloads.localURL(for: original))
        let changed = episode(URL(string: "https://example.invalid/different.wav")!, id: original.id)
        XCTAssertNil(downloads.localURL(for: changed))
        try Data("truncated".utf8).write(to: local)
        XCTAssertNil(downloads.localURL(for: original))
        XCTAssertNil(EpisodeDownloads(directory: downloadsDirectory).localURL(for: original))
        try FileManager.default.removeItem(at: local)
        XCTAssertEqual(downloads.playbackURL(for: original), original.audioURL)
    }
}
