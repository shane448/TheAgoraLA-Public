import Foundation

/// Reads the transcript formats podcasts publish (Podcasting 2.0 JSON, WebVTT and
/// SRT) into timed segments. Keeping the publisher's timing lets an episode with a
/// published transcript schedule its questions without re-transcribing the audio.
enum PublishedTranscriptFormat {
    /// Lower ranks are preferred: timed formats first, then readable text.
    static func rank(type: String?, url: URL) -> Int {
        let value = (type ?? "").lowercased()
        let pathExtension = url.pathExtension.lowercased()
        if value.contains("json") || pathExtension == "json" { return 0 }
        if value.contains("vtt") || pathExtension == "vtt" { return 1 }
        if value.contains("srt") || value.contains("subrip") || pathExtension == "srt" { return 2 }
        if value.contains("html") || pathExtension == "html" || pathExtension == "htm" { return 3 }
        return 4
    }

    /// Podcasting 2.0 JSON (`segments[].startTime/endTime/body`) and the common
    /// `start/end/text` shape. Returns an empty array when the data has no timing.
    static func timedSegments(fromJSON data: Data) -> [TimedTranscriptSegment] {
        guard let root = try? JSONSerialization.jsonObject(with: data) else { return [] }
        let rows: [[String: Any]]
        if let object = root as? [String: Any] {
            rows = (object["segments"] as? [[String: Any]])
                ?? (object["transcript"] as? [[String: Any]])
                ?? (object["cues"] as? [[String: Any]])
                ?? []
        } else {
            rows = root as? [[String: Any]] ?? []
        }
        let segments = rows.compactMap { row -> TimedTranscriptSegment? in
            guard let start = seconds(from: row["startTime"] ?? row["start"] ?? row["start_time"]),
                  let end = seconds(from: row["endTime"] ?? row["end"] ?? row["end_time"]),
                  let rawText = (row["body"] ?? row["text"]) as? String else { return nil }
            let text = cleanCueText(rawText)
            guard !text.isEmpty, start >= 0, end > start else { return nil }
            return TimedTranscriptSegment(start: start, end: end, text: text)
        }
        return merged(segments)
    }

    /// WebVTT and SRT cues, with tags, notes and rolling-caption repeats removed.
    static func timedSegments(fromCaptions captions: String) -> [TimedTranscriptSegment] {
        let lines = captions
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n")
        var segments: [TimedTranscriptSegment] = []
        var previousLines: Set<String> = []
        var index = 0
        while index < lines.count {
            let line = lines[index].trimmingCharacters(in: .whitespaces)
            index += 1
            guard line.contains("-->") else { continue }
            let sides = line.components(separatedBy: "-->")
            guard sides.count == 2,
                  let start = timestamp(sides[0]),
                  let endToken = sides[1].trimmingCharacters(in: .whitespaces).split(separator: " ").first,
                  let end = timestamp(String(endToken)),
                  end > start else { continue }

            var cueLines: [String] = []
            while index < lines.count {
                let textLine = lines[index].trimmingCharacters(in: .whitespaces)
                if textLine.isEmpty || textLine.contains("-->") { break }
                index += 1
                let cleaned = cleanCueText(textLine)
                if !cleaned.isEmpty { cueLines.append(cleaned) }
            }
            // Rolling captions repeat the previous cue's line above the new one.
            let fresh = cueLines.filter { !previousLines.contains($0) }
            if !cueLines.isEmpty { previousLines = Set(cueLines) }
            let text = fresh.joined(separator: " ")
            guard !text.isEmpty else { continue }
            segments.append(TimedTranscriptSegment(start: start, end: end, text: text))
        }
        return merged(segments)
    }

    /// Joins short cues into passages of roughly sentence length, keeping timing
    /// markers sparse while every passage still ends where its last word was spoken.
    static func merged(
        _ segments: [TimedTranscriptSegment],
        maximumSeconds: Double = 12,
        maximumWords: Int = 45
    ) -> [TimedTranscriptSegment] {
        let ordered = segments.sorted { $0.start < $1.start }
        var result: [TimedTranscriptSegment] = []
        var start = 0.0
        var end = 0.0
        var words: [String] = []
        func flush() {
            guard !words.isEmpty else { return }
            result.append(TimedTranscriptSegment(start: start, end: end, text: words.joined(separator: " ")))
            words.removeAll()
        }
        for segment in ordered {
            if words.isEmpty { start = segment.start }
            words.append(segment.text)
            end = max(end, segment.end)
            let wordCount = words.reduce(0) { $0 + $1.split(whereSeparator: { $0.isWhitespace }).count }
            if end - start >= maximumSeconds || wordCount >= maximumWords {
                flush()
            }
        }
        flush()
        return result
    }

    /// Parses `hh:mm:ss.mmm`, `mm:ss.mmm` and SRT's `hh:mm:ss,mmm`.
    static func timestamp(_ value: String) -> Double? {
        let trimmed = value.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        let parts = trimmed.split(separator: ":")
        guard (2...3).contains(parts.count) else { return nil }
        let numbers = parts.compactMap { Double($0) }
        guard numbers.count == parts.count else { return nil }
        let total = numbers.count == 3
            ? numbers[0] * 3_600 + numbers[1] * 60 + numbers[2]
            : numbers[0] * 60 + numbers[1]
        return total.isFinite && total >= 0 ? total : nil
    }

    private static func seconds(from value: Any?) -> Double? {
        if let number = value as? NSNumber {
            let seconds = number.doubleValue
            return seconds.isFinite ? seconds : nil
        }
        guard let string = value as? String else { return nil }
        if let seconds = Double(string.trimmingCharacters(in: .whitespaces)), seconds.isFinite { return seconds }
        return timestamp(string)
    }

    private static func cleanCueText(_ value: String) -> String {
        value
            .replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&apos;", with: "'")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&nbsp;", with: " ")
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
