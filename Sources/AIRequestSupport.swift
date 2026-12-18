import Foundation

/// Collects a streamed chat completion (server-sent events) from OpenRouter.
///
/// Streaming keeps long analysis requests alive (OpenRouter sends keep-alive comments
/// while a model reasons) and lets a cancelled request close the connection so the
/// provider can stop generating.
struct ChatCompletionStreamAccumulator {
    private(set) var content = ""
    private(set) var finishReason: String?
    /// The raw `{"error": ...}` event, when the provider failed mid-stream.
    private(set) var errorPayload: Data?
    private(set) var isDone = false

    var errorMessage: String? {
        guard let errorPayload,
              let object = try? JSONSerialization.jsonObject(with: errorPayload) as? [String: Any],
              let error = object["error"] as? [String: Any] else { return nil }
        return error["message"] as? String
    }

    var errorCode: Int? {
        guard let errorPayload,
              let object = try? JSONSerialization.jsonObject(with: errorPayload) as? [String: Any],
              let error = object["error"] as? [String: Any] else { return nil }
        if let code = error["code"] as? Int { return code }
        if let code = error["code"] as? String { return Int(code) }
        return nil
    }

    mutating func consume(line rawLine: String) {
        let line = rawLine.trimmingCharacters(in: .whitespaces)
        // Blank lines separate events; lines starting with ":" are keep-alive comments.
        guard !line.isEmpty, !line.hasPrefix(":"), line.hasPrefix("data:") else { return }
        let payload = line.dropFirst("data:".count).trimmingCharacters(in: .whitespaces)
        if payload == "[DONE]" {
            isDone = true
            return
        }
        guard let data = payload.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
        if object["error"] != nil {
            errorPayload = data
        }
        guard let choice = (object["choices"] as? [[String: Any]])?.first else { return }
        if let delta = choice["delta"] as? [String: Any] {
            content += Self.text(from: delta["content"])
        } else if let message = choice["message"] as? [String: Any] {
            content += Self.text(from: message["content"])
        }
        if let reason = choice["finish_reason"] as? String, !reason.isEmpty {
            finishReason = reason
        }
    }

    private static func text(from value: Any?) -> String {
        if let text = value as? String { return text }
        guard let parts = value as? [[String: Any]] else { return "" }
        return parts.compactMap { part in
            if let text = part["text"] as? String { return text }
            return (part["text"] as? [String: Any])?["value"] as? String
        }.joined()
    }
}

/// When and how long to wait before retrying an AI request.
enum AIRequestRetryPolicy {
    /// Statuses that mean the provider did not run the request, so retrying cannot double-charge.
    static let retryableStatusCodes: Set<Int> = [408, 429, 500, 502, 503, 504]

    /// Exponential backoff with full jitter (about 1, 2, 4, 8 seconds), unless the
    /// server says how long to wait, which is honored up to a minute.
    static func delay(
        forAttempt attempt: Int,
        retryAfter: String?,
        now: Date = Date(),
        jitter: Double = Double.random(in: 0...1)
    ) -> TimeInterval {
        if let requested = retryAfterSeconds(retryAfter, now: now) {
            return min(max(requested, 0.5), 60)
        }
        let ceiling = min(8, pow(2, Double(max(attempt, 0))))
        return max(0.5, ceiling * min(max(jitter, 0), 1))
    }

    /// Reads `Retry-After` as seconds or as an HTTP date.
    static func retryAfterSeconds(_ value: String?, now: Date = Date()) -> TimeInterval? {
        guard let value = value?.trimmingCharacters(in: .whitespaces), !value.isEmpty else { return nil }
        if let seconds = Double(value), seconds.isFinite, seconds >= 0 { return seconds }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "GMT")
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        guard let date = formatter.date(from: value) else { return nil }
        return max(0, date.timeIntervalSince(now))
    }

    /// Failures where the request never reached the server, so it is safe to send again.
    static func isConnectionSetupFailure(_ error: URLError) -> Bool {
        switch error.code {
        case .cannotConnectToHost, .cannotFindHost, .dnsLookupFailed, .notConnectedToInternet,
             .secureConnectionFailed, .internationalRoamingOff, .dataNotAllowed:
            return true
        default:
            return false
        }
    }
}

/// Plain-language messages for provider failures, so listeners never see raw API text.
enum AIProviderErrorMessage {
    static func message(statusCode: Int, providerMessage: String?) -> String {
        let detail = (providerMessage ?? "").lowercased()
        if detail.contains("data policy") || detail.contains("no endpoints found") {
            return "No AI provider for this AI level matches your OpenRouter privacy settings. Choose another AI level in AI Setup, or adjust your privacy settings on openrouter.ai."
        }
        if detail.contains("context length") || detail.contains("context_length") || detail.contains("too many tokens")
            || detail.contains("maximum context") || detail.contains("prompt is too long") {
            return "This episode is too long for the selected AI level. Choose Balanced or Maximum quality in AI Setup, then try again."
        }
        if detail.contains("moderation") || detail.contains("flagged") {
            return "The AI provider declined to process this episode's content."
        }
        switch statusCode {
        case 400:
            return "The AI provider couldn't process this request. Try again, or choose another AI level in AI Setup."
        case 403:
            return "Your AI account doesn't allow this request. Check your OpenRouter key's limits and settings, then try again."
        case 404:
            return "The selected AI model is unavailable right now. Choose another AI level in AI Setup."
        case 408, 429:
            return "The AI provider is busy right now. Nothing was saved; try again in a minute."
        case 500...599:
            return "The AI provider had a temporary problem. Nothing was saved; please try again."
        default:
            return "The AI request couldn't be completed (code \(statusCode)). Please try again."
        }
    }
}

/// How an episode is split for transcription, and when a transcribed part counts as complete.
enum TranscriptionPlan {
    struct Part: Sendable, Equatable {
        let index: Int
        let start: Double
        let length: Double
        let isFinal: Bool
    }

    /// Eight-minute parts. A short closing remainder joins the previous part, so a
    /// few minutes of outro music never become a part of their own.
    static func parts(duration: Double, partLength: Double = 480, minimumFinalLength: Double = 120) -> [Part] {
        guard duration.isFinite, duration > 0 else { return [] }
        var count = max(1, Int(ceil(duration / partLength)))
        if count > 1, duration - Double(count - 1) * partLength < minimumFinalLength {
            count -= 1
        }
        return (0..<count).map { index in
            let start = Double(index) * partLength
            let isFinal = index == count - 1
            let length = isFinal ? duration - start : partLength
            return Part(index: index, start: start, length: length, isFinal: isFinal)
        }
    }

    /// A part is complete when the provider reports processing all of it. Without
    /// that report, speech must reach the last fifth of a part, except in the final
    /// part, where closing music or silence is normal.
    static func partIsComplete(
        segments: [TimedTranscriptSegment],
        reportedDuration: Double?,
        partLength: Double,
        isFinalPart: Bool
    ) -> Bool {
        guard segments.allSatisfy({ $0.end <= partLength + 2 }) else { return false }
        if let reportedDuration, reportedDuration.isFinite, reportedDuration > 0 {
            return reportedDuration >= partLength - 3
        }
        if isFinalPart { return true }
        guard let last = segments.last else { return false }
        return last.end >= partLength * 0.80
    }
}
