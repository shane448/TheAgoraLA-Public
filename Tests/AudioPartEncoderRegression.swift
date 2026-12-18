import AVFoundation
import Foundation

// Encodes a stretch of a generated stereo tone and checks the part is mono,
// correctly timed and far smaller than the source.
@main struct AudioPartEncoderRegression {
    static func main() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("agora-encoder-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let sourceURL = directory.appendingPathComponent("source.caf")
        let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 2)!
        let file = try AVAudioFile(forWriting: sourceURL, settings: format.settings)
        let frames: AVAudioFrameCount = 44_100 * 60
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames)!
        buffer.frameLength = frames
        for channel in 0..<2 {
            let samples = buffer.floatChannelData![channel]
            for frame in 0..<Int(frames) {
                samples[frame] = Float(sin(Double(frame) * 2 * .pi * 440 / 44_100) * 0.4)
            }
        }
        try file.write(from: buffer)

        let partURL = directory.appendingPathComponent("part.m4a")
        try await AudioPartEncoder.encode(sourceURL: sourceURL, start: 20, duration: 25, to: partURL)

        let part = AVURLAsset(url: partURL, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        let duration = try await part.load(.duration).seconds
        precondition(abs(duration - 25) < 0.5, "The encoded part is \(duration) seconds, not 25.")
        let track = try await part.loadTracks(withMediaType: .audio).first!
        let descriptions = try await track.load(.formatDescriptions)
        let basic = CMAudioFormatDescriptionGetStreamBasicDescription(descriptions.first!)!.pointee
        precondition(basic.mChannelsPerFrame == 1, "The part is not mono.")
        precondition(basic.mSampleRate <= 22_050, "The part was not downsampled.")
        let bytes = try FileManager.default.attributesOfItem(atPath: partURL.path)[.size] as! Int
        precondition(bytes < 160_000, "The 25-second part is \(bytes) bytes; expected a small speech encoding.")

        // A range that starts past the end must fail cleanly rather than hang.
        do {
            try await AudioPartEncoder.encode(sourceURL: sourceURL, start: 120, duration: 10, to: directory.appendingPathComponent("empty.m4a"))
            preconditionFailure("Encoding beyond the audio should fail.")
        } catch { }
        print("PASS: transcription parts are mono, downsampled, correctly timed and \(bytes / 1_000) KB for 25 seconds.")
    }
}
