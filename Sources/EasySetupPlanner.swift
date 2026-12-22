import Foundation

/// Easy Mode is the default: one guided setup, a short home screen, and no choices that
/// have a sensible default. Turning it off in Settings brings back every control.
enum EasyMode {
    static let storageKey = "TheAgoraLA.EasyMode.v1"
}

/// The decisions setup makes on the listener's behalf.
enum EasySetupPlanner {
    /// Free credits cover an estimated two or three hour-long episodes with the strongest
    /// AI, so a listener using them starts with fewer.
    static func maximumPodcasts(onFreeCredits: Bool) -> Int {
        onFreeCredits ? 2 : 3
    }

    private static let recentEpisodeCount = 10
    /// Shorter items are usually trailers, clips or announcements.
    private static let shortestEpisode: Double = 10 * 60
    /// Longer episodes take many minutes to prepare and use most of the free credits.
    private static let longestSuggestedEpisode: Double = 2 * 60 * 60

    static func isLong(_ episode: PodcastCatalogEpisode) -> Bool {
        (episode.durationSeconds ?? 0) > longestSuggestedEpisode
    }

    /// Newest first. Feeds usually arrive that way, but some list their oldest episode first.
    static func newestFirst(_ episodes: [PodcastCatalogEpisode]) -> [PodcastCatalogEpisode] {
        episodes.enumerated().sorted { lhs, rhs in
            switch (lhs.element.releaseDate, rhs.element.releaseDate) {
            case let (left?, right?) where left != right: return left > right
            case (.some, nil): return true
            case (nil, .some): return false
            default: return lhs.offset < rhs.offset
            }
        }.map(\.element)
    }

    /// The newest of the recent episodes that is full length but not very long. A show with
    /// no such episode gets its newest long one, or its longest short one.
    static func suggestedEpisode(in episodes: [PodcastCatalogEpisode]) -> PodcastCatalogEpisode? {
        let recent = newestFirst(episodes).prefix(recentEpisodeCount)
        let full = recent.filter { ($0.durationSeconds ?? shortestEpisode) >= shortestEpisode }
        return full.first { !isLong($0) }
            ?? full.first
            ?? recent.max { ($0.durationSeconds ?? 0) < ($1.durationSeconds ?? 0) }
    }

    /// The show a pasted Apple Podcasts link points at, or nil when the link names one
    /// episode (`?i=`) or isn't Apple's. A show link becomes a normal pick, so the
    /// listener sees which episode they're getting.
    static func appleShowID(in link: URL) -> String? {
        guard link.host?.lowercased() == "podcasts.apple.com",
              let last = link.pathComponents.last, last.hasPrefix("id"),
              Int64(last.dropFirst(2)) != nil,
              URLComponents(url: link, resolvingAgainstBaseURL: false)?
                  .queryItems?.contains(where: { $0.name == "i" }) != true else { return nil }
        return String(last.dropFirst(2))
    }

    /// Turns the analysis pipeline's detailed status into one of three plain steps,
    /// keeping its percentage when there is one.
    static func progressText(for detail: String?) -> String {
        let detail = (detail ?? "").lowercased()
        let step: String
        if detail.contains("finding") || detail.contains("download") {
            step = "Getting the episode"
        } else if detail.contains("transcribing") || detail.contains("reading the complete episode") {
            step = "Listening to the episode"
        } else {
            step = "Writing your questions"
        }
        guard let percent = detail.range(of: #"\d{1,3}%"#, options: .regularExpression) else { return step }
        return "\(step) · \(detail[percent])"
    }

    /// "Dec 21 · 45 min", with whichever parts the feed provides.
    static func episodeDetail(date: Date?, duration: Double?, questionCount: Int? = nil) -> String {
        var parts: [String] = []
        if let questionCount, questionCount > 0 {
            parts.append("\(questionCount) question\(questionCount == 1 ? "" : "s")")
        }
        if let date { parts.append(date.formatted(.dateTime.month(.abbreviated).day())) }
        if let duration, duration.isFinite, duration >= 60 {
            let minutes = Int((duration / 60).rounded())
            let (hours, remainder) = minutes.quotientAndRemainder(dividingBy: 60)
            let units = [hours > 0 ? "\(hours) hr" : nil, remainder > 0 ? "\(remainder) min" : nil]
            parts.append(units.compactMap { $0 }.joined(separator: " "))
        }
        return parts.joined(separator: " · ")
    }
}
