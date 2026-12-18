import AVFoundation
import Foundation

enum AudioPartEncoderError: Error {
    case noAudioTrack
    case unsupportedFormat
    case failed(Error?)
}

/// Re-encodes one stretch of an episode as small mono AAC for transcription.
///
/// Speech models listen at 16 kHz mono, so a 16 kHz, 32 kbps part carries everything
/// they use at a fraction of the original bytes: about 2 MB per 8 minutes instead
/// of 8 to 15 MB for the stereo export.
enum AudioPartEncoder {
    private static let settingsLadder: [(sampleRate: Double, bitRate: Int)] = [
        (16_000, 32_000),
        (22_050, 40_000),
        (44_100, 64_000),
    ]

    static func encode(sourceURL: URL, start: Double, duration: Double, to outputURL: URL) async throws {
        let asset = AVURLAsset(url: sourceURL, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        guard let track = try await asset.loadTracks(withMediaType: .audio).first else {
            throw AudioPartEncoderError.noAudioTrack
        }
        var lastError: Error = AudioPartEncoderError.unsupportedFormat
        for settings in settingsLadder {
            try Task.checkCancellation()
            do {
                try await encode(
                    asset: asset,
                    track: track,
                    range: CMTimeRange(
                        start: CMTime(seconds: start, preferredTimescale: 600),
                        duration: CMTime(seconds: duration, preferredTimescale: 600)
                    ),
                    sampleRate: settings.sampleRate,
                    bitRate: settings.bitRate,
                    outputURL: outputURL
                )
                return
            } catch AudioPartEncoderError.unsupportedFormat {
                lastError = AudioPartEncoderError.unsupportedFormat
                continue
            }
        }
        throw lastError
    }

    private static func encode(
        asset: AVAsset,
        track: AVAssetTrack,
        range: CMTimeRange,
        sampleRate: Double,
        bitRate: Int,
        outputURL: URL
    ) async throws {
        try? FileManager.default.removeItem(at: outputURL)
        let reader = try AVAssetReader(asset: asset)
        reader.timeRange = range
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
        ])
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { throw AudioPartEncoderError.unsupportedFormat }
        reader.add(output)

        let writer = try AVAssetWriter(outputURL: outputURL, fileType: .m4a)
        let aacSettings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: 1,
            AVEncoderBitRateKey: bitRate,
        ]
        guard writer.canApply(outputSettings: aacSettings, forMediaType: .audio) else {
            throw AudioPartEncoderError.unsupportedFormat
        }
        let input = AVAssetWriterInput(mediaType: .audio, outputSettings: aacSettings)
        input.expectsMediaDataInRealTime = false
        guard writer.canAdd(input) else { throw AudioPartEncoderError.unsupportedFormat }
        writer.add(input)

        guard reader.startReading() else { throw AudioPartEncoderError.failed(reader.error) }
        guard writer.startWriting() else {
            reader.cancelReading()
            throw AudioPartEncoderError.failed(writer.error)
        }

        let session = EncodingSession(reader: reader, output: output, writer: writer, input: input)
        try await withTaskCancellationHandler {
            try await session.run()
        } onCancel: {
            session.cancel()
        }
    }
}

/// Owns the reader and writer for one part. AVFoundation drives it from a private
/// queue, so every access to the AVFoundation objects happens on that queue.
private final class EncodingSession: @unchecked Sendable {
    private let reader: AVAssetReader
    private let output: AVAssetReaderTrackOutput
    private let writer: AVAssetWriter
    private let input: AVAssetWriterInput
    private let queue = DispatchQueue(label: "org.theagorala.audio-part-encoder")
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Void, Error>?
    private var didStartSession = false
    private var isCancelled = false

    init(reader: AVAssetReader, output: AVAssetReaderTrackOutput, writer: AVAssetWriter, input: AVAssetWriterInput) {
        self.reader = reader
        self.output = output
        self.writer = writer
        self.input = input
    }

    func run() async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            lock.lock()
            if isCancelled {
                lock.unlock()
                continuation.resume(throwing: CancellationError())
                return
            }
            self.continuation = continuation
            lock.unlock()
            input.requestMediaDataWhenReady(on: queue) { [self] in
                pump()
            }
        }
    }

    func cancel() {
        lock.lock()
        isCancelled = true
        lock.unlock()
        queue.async { [self] in
            reader.cancelReading()
            writer.cancelWriting()
            finish(.failure(CancellationError()))
        }
    }

    private func pump() {
        while input.isReadyForMoreMediaData {
            guard let buffer = output.copyNextSampleBuffer() else {
                input.markAsFinished()
                if reader.status == .failed {
                    writer.cancelWriting()
                    finish(.failure(AudioPartEncoderError.failed(reader.error)))
                } else {
                    writer.finishWriting { [self] in
                        if writer.status == .completed {
                            finish(.success(()))
                        } else {
                            finish(.failure(AudioPartEncoderError.failed(writer.error)))
                        }
                    }
                }
                return
            }
            if !didStartSession {
                writer.startSession(atSourceTime: CMSampleBufferGetPresentationTimeStamp(buffer))
                didStartSession = true
            }
            guard input.append(buffer) else {
                reader.cancelReading()
                writer.cancelWriting()
                finish(.failure(AudioPartEncoderError.failed(writer.error)))
                return
            }
        }
    }

    private func finish(_ result: Result<Void, Error>) {
        lock.lock()
        let continuation = self.continuation
        self.continuation = nil
        lock.unlock()
        continuation?.resume(with: result)
    }
}
