import Foundation

// Offline checks for published-transcript parsing, the evidence index, the streamed
// completion reader and the retry rules. Compiled with Models.swift,
// TranscriptFormats.swift and AIRequestSupport.swift only.
@main struct AIRequestAndTranscriptRegression {
    static func main() {
        // WebVTT with a cue identifier, styling tags, a NOTE block and a rolling repeat.
        let vtt = """
        WEBVTT

        NOTE This note should never appear.

        intro
        00:00:01.000 --> 00:00:04.500 align:start position:0%
        <v Host>Welcome back to the show about memory.

        00:00:04.500 --> 00:00:09.000
        Welcome back to the show about memory.
        Today we test retrieval practice.

        01:02:03.250 --> 01:02:07.750
        The &amp; final <c.yellow>point</c> lands here.
        """
        let vttSegments = PublishedTranscriptFormat.timedSegments(fromCaptions: vtt)
        let vttText = vttSegments.map(\.text).joined(separator: " ")
        precondition(!vttText.contains("NOTE") && !vttText.contains("<"), "Caption markup leaked into the transcript.")
        precondition(vttText.components(separatedBy: "Welcome back").count == 2, "A rolling caption repeat was kept.")
        precondition(vttText.contains("Today we test retrieval practice"))
        precondition(vttText.contains("The & final point lands here."))
        precondition(vttSegments.first?.start == 1, "The first cue start was lost.")
        precondition(vttSegments.last?.end == 3_727.75, "Hour-long cue timing was misread.")

        // SRT uses commas before milliseconds.
        let srt = "1\n00:00:02,000 --> 00:00:05,250\nFirst line of speech.\n\n2\n00:00:05,250 --> 00:00:08,000\nSecond line of speech.\n"
        let srtSegments = PublishedTranscriptFormat.timedSegments(fromCaptions: srt)
        precondition(srtSegments.count == 1 && srtSegments[0].start == 2 && srtSegments[0].end == 8, "SRT cues were not merged with timing.")

        // Podcasting 2.0 JSON with numeric and string times.
        let json = Data(#"{"version":"1.0.0","segments":[{"speaker":"A","startTime":0.5,"endTime":2.0,"body":"Hello there."},{"startTime":"2.0","endTime":"00:00:14.5","body":"A longer passage follows."}]}"#.utf8)
        let jsonSegments = PublishedTranscriptFormat.timedSegments(fromJSON: json)
        precondition(jsonSegments.count == 1 && jsonSegments[0].end == 14.5 && jsonSegments[0].text == "Hello there. A longer passage follows.", "Podcasting 2.0 JSON was misread.")
        precondition(PublishedTranscriptFormat.timedSegments(fromJSON: Data(#"{"text":"untimed"}"#.utf8)).isEmpty)

        // Format preference: timed formats win.
        let url = URL(string: "https://example.com/t")!
        precondition(PublishedTranscriptFormat.rank(type: "application/json", url: url) < PublishedTranscriptFormat.rank(type: "text/vtt", url: url))
        precondition(PublishedTranscriptFormat.rank(type: "application/x-subrip", url: url) < PublishedTranscriptFormat.rank(type: "text/html", url: url))

        // The evidence index finds the end of the passage that finishes a quote.
        let annotated = TranscriptTiming.annotate([
            TimedTranscriptSegment(start: 10, end: 20, text: "Spaced practice beats cramming because forgetting"),
            TimedTranscriptSegment(start: 20, end: 31, text: "makes the next recall stronger, the researcher said."),
            TimedTranscriptSegment(start: 31, end: 40, text: "Spaced practice beats cramming because forgetting makes the next recall stronger."),
        ])
        let index = TranscriptEvidenceIndex(transcript: annotated)
        precondition(index.evidenceEnd(quote: "forgetting makes the next recall stronger") == 40, "The latest occurrence should set the prompt time.")
        precondition(index.evidenceEnd(quote: "the researcher denied every word of it") == nil)
        precondition(index.evidenceEnd(quote: "cramming because forgetting makes the next recall stronger, the researcher") == 31)
        precondition(TranscriptTiming.evidenceEnd(quote: "makes the next recall stronger, the researcher said", transcript: annotated) == 31)

        // Streamed completions: comments, split deltas, finish reasons and mid-stream errors.
        var stream = ChatCompletionStreamAccumulator()
        for line in [
            ": OPENROUTER PROCESSING",
            "",
            #"data: {"choices":[{"delta":{"role":"assistant","content":""},"finish_reason":null}]}"#,
            #"data: {"choices":[{"delta":{"reasoning":"thinking"},"finish_reason":null}]}"#,
            #"data: {"choices":[{"delta":{"content":"{\"summary\":"},"finish_reason":null}]}"#,
            #"data: {"choices":[{"delta":{"content":"\"ok\"}"},"finish_reason":"stop"}]}"#,
            "data: [DONE]",
        ] { stream.consume(line: line) }
        precondition(stream.content == #"{"summary":"ok"}"# && stream.finishReason == "stop" && stream.isDone && stream.errorPayload == nil)

        var failed = ChatCompletionStreamAccumulator()
        failed.consume(line: #"data: {"error":{"code":502,"message":"Provider disconnected"},"choices":[{"delta":{"content":""},"finish_reason":"error"}]}"#)
        precondition(failed.errorCode == 502 && failed.errorMessage == "Provider disconnected" && failed.finishReason == "error")

        // Retry timing honors Retry-After in seconds or as a date, capped at a minute.
        let now = Date(timeIntervalSince1970: 1_000_000)
        precondition(AIRequestRetryPolicy.delay(forAttempt: 0, retryAfter: "20", now: now) == 20)
        precondition(AIRequestRetryPolicy.delay(forAttempt: 0, retryAfter: "600", now: now) == 60)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "GMT")
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        let httpDate = formatter.string(from: now.addingTimeInterval(30))
        precondition(abs(AIRequestRetryPolicy.delay(forAttempt: 0, retryAfter: httpDate, now: now) - 30) < 1, "An HTTP-date Retry-After was ignored.")
        precondition(AIRequestRetryPolicy.delay(forAttempt: 3, retryAfter: nil, now: now, jitter: 1) == 8)
        precondition(AIRequestRetryPolicy.delay(forAttempt: 1, retryAfter: nil, now: now, jitter: 0) == 0.5)
        precondition(AIRequestRetryPolicy.retryableStatusCodes.isSuperset(of: [408, 429, 500, 502, 503, 504]))
        precondition(!AIRequestRetryPolicy.isConnectionSetupFailure(URLError(.timedOut)), "A timed-out AI request must never be re-sent.")
        precondition(!AIRequestRetryPolicy.isConnectionSetupFailure(URLError(.networkConnectionLost)))
        precondition(AIRequestRetryPolicy.isConnectionSetupFailure(URLError(.cannotConnectToHost)))

        // Provider failures read as plain language.
        precondition(AIProviderErrorMessage.message(statusCode: 404, providerMessage: "No endpoints found matching your data policy").contains("privacy settings"))
        precondition(AIProviderErrorMessage.message(statusCode: 502, providerMessage: "Provider returned error").contains("temporary problem"))
        // Transcription parts: a short closing remainder joins the previous part.
        let folded = TranscriptionPlan.parts(duration: 1_000)
        precondition(folded.count == 2 && folded[1].start == 480 && folded[1].length == 520 && folded[1].isFinal)
        let kept = TranscriptionPlan.parts(duration: 1_200)
        precondition(kept.count == 3 && kept[2].length == 240)
        precondition(TranscriptionPlan.parts(duration: 90).count == 1)
        precondition(abs(TranscriptionPlan.parts(duration: 3_725.5).reduce(0) { $0 + $1.length } - 3_725.5) < 0.001)
        let early = [TimedTranscriptSegment(start: 0, end: 200, text: "speech")]
        precondition(!TranscriptionPlan.partIsComplete(segments: early, reportedDuration: nil, partLength: 480, isFinalPart: false))
        precondition(TranscriptionPlan.partIsComplete(segments: early, reportedDuration: 479, partLength: 480, isFinalPart: false))
        precondition(!TranscriptionPlan.partIsComplete(segments: early, reportedDuration: 300, partLength: 480, isFinalPart: false))
        precondition(TranscriptionPlan.partIsComplete(segments: early, reportedDuration: nil, partLength: 520, isFinalPart: true))
        precondition(TranscriptionPlan.partIsComplete(segments: [], reportedDuration: nil, partLength: 150, isFinalPart: true), "A silent final part must be allowed.")
        precondition(!TranscriptionPlan.partIsComplete(segments: [], reportedDuration: nil, partLength: 480, isFinalPart: false))

        print("PASS: VTT/SRT/JSON transcript timing; evidence index; streamed completions; retry timing; plain-language errors; transcription parts.")
    }
}
