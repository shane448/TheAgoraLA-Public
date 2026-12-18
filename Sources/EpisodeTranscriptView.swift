import SwiftUI

/// The full episode transcript, read-only, pushed from the editor. It is split
/// into short passages off the main thread and rendered lazily, so an hour-long
/// transcript opens and scrolls smoothly. Timed transcripts show where each
/// passage starts in the audio.
struct EpisodeTranscriptView: View {
    let title: String
    let transcript: String
    @State private var passages: [TranscriptPassage]?

    var body: some View {
        ZStack {
            AgoraBackgroundView()

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    Text(title)
                        .font(AgoraTheme.cardValueFont)
                        .foregroundStyle(AgoraTheme.ink)
                        .padding(.bottom, 4)
                        .accessibilityAddTraits(.isHeader)

                    if let passages {
                        if passages.isEmpty {
                            Text("No transcript yet. It appears here after the episode is analyzed.")
                                .font(AgoraTheme.bodyFont)
                                .foregroundStyle(AgoraTheme.inkMuted)
                        } else {
                            ForEach(passages) { passage in
                                TranscriptPassageRow(passage: passage)
                            }
                        }
                    } else {
                        HStack(spacing: 10) {
                            ProgressView()
                                .tint(AgoraTheme.accentText)
                            Text("Preparing transcript...")
                                .font(AgoraTheme.footnoteFont)
                                .foregroundStyle(AgoraTheme.inkMuted)
                        }
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.top, 24)
                    }
                }
                .padding(16)
                .frame(maxWidth: 720)
                .frame(maxWidth: .infinity)
            }
        }
        .navigationTitle("Transcript")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: transcript) {
            let source = transcript
            passages = await Task.detached(priority: .userInitiated) {
                TranscriptPassage.passages(from: source)
            }.value
        }
    }
}

private struct TranscriptPassageRow: View {
    let passage: TranscriptPassage

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let start = passage.startSeconds {
                Text(TranscriptPassage.clock(start))
                    .font(AgoraTheme.tagFont.weight(.semibold))
                    .foregroundStyle(AgoraTheme.accentText)
                    .monospacedDigit()
            }
            Text(passage.text)
                .font(AgoraTheme.bodyFont)
                .foregroundStyle(AgoraTheme.ink)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(AgoraTheme.cardSurface.opacity(0.92))
        )
        .accessibilityElement(children: .combine)
    }
}

struct TranscriptPassage: Identifiable, Sendable {
    let id: Int
    let startSeconds: Double?
    let text: String

    /// Groups timed segments into passages of roughly 45 seconds, or splits an
    /// untimed transcript into paragraphs of about 90 words.
    static func passages(from transcript: String) -> [TranscriptPassage] {
        let trimmed = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        let segments = TranscriptTiming.segments(in: trimmed)
        if !segments.isEmpty {
            var result: [TranscriptPassage] = []
            var start = segments[0].start
            var pieces: [String] = []
            var words = 0
            for segment in segments {
                if pieces.isEmpty { start = segment.start }
                pieces.append(segment.text)
                words += segment.text.split(whereSeparator: { $0.isWhitespace }).count
                if segment.end - start >= 45 || words >= 110 {
                    result.append(TranscriptPassage(id: result.count, startSeconds: start, text: pieces.joined(separator: " ")))
                    pieces.removeAll(keepingCapacity: true)
                    words = 0
                }
            }
            if !pieces.isEmpty {
                result.append(TranscriptPassage(id: result.count, startSeconds: start, text: pieces.joined(separator: " ")))
            }
            return result
        }

        var result: [TranscriptPassage] = []
        let paragraphs = trimmed
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        for paragraph in paragraphs {
            let words = paragraph.split(whereSeparator: { $0.isWhitespace })
            guard words.count > 140 else {
                result.append(TranscriptPassage(id: result.count, startSeconds: nil, text: paragraph))
                continue
            }
            // One long block (common for published plain-text transcripts): break it
            // into readable chunks.
            var index = 0
            while index < words.count {
                let end = min(index + 90, words.count)
                result.append(TranscriptPassage(
                    id: result.count,
                    startSeconds: nil,
                    text: words[index..<end].joined(separator: " ")
                ))
                index = end
            }
        }
        return result
    }

    static func clock(_ seconds: Double) -> String {
        let total = max(Int(seconds.rounded(.down)), 0)
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let remainder = total % 60
        if hours > 0 { return String(format: "%d:%02d:%02d", hours, minutes, remainder) }
        return String(format: "%d:%02d", minutes, remainder)
    }
}
