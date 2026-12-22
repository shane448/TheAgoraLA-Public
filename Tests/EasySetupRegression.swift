import Foundation

@main
struct EasySetupRegression {
    static func main() {
        let day: Double = 86_400
        func episode(_ title: String, daysAgo: Double?, minutes: Double?) -> PodcastCatalogEpisode {
            PodcastCatalogEpisode(
                id: title,
                title: title,
                summary: nil,
                releaseDate: daysAgo.map { Date(timeIntervalSince1970: 2_000_000_000 - $0 * day) },
                durationSeconds: minutes.map { $0 * 60 },
                guid: title
            )
        }
        func suggestion(_ episodes: [PodcastCatalogEpisode]) -> String? {
            EasySetupPlanner.suggestedEpisode(in: episodes)?.title
        }

        precondition(EasySetupPlanner.maximumPodcasts(onFreeCredits: true) < EasySetupPlanner.maximumPodcasts(onFreeCredits: false),
                     "Free credits run out sooner, so setup starts smaller")

        func showID(_ link: String) -> String? { EasySetupPlanner.appleShowID(in: URL(string: link)!) }
        precondition(showID("https://podcasts.apple.com/us/podcast/planet-money/id290783428") == "290783428")
        precondition(showID("https://podcasts.apple.com/podcast/id290783428?uo=4") == "290783428")
        precondition(showID("https://podcasts.apple.com/us/podcast/x/id290783428?i=1000700000000") == nil, "An episode link stays that episode")
        precondition(showID("https://podcasts.apple.com/us/charts") == nil)
        precondition(showID("https://example.com/podcast/id290783428") == nil)

        precondition(suggestion([]) == nil)
        precondition(suggestion([
            episode("Trailer", daysAgo: 0, minutes: 2),
            episode("Newest", daysAgo: 1, minutes: 45),
            episode("Older", daysAgo: 2, minutes: 50),
        ]) == "Newest", "Trailers are skipped")
        precondition(suggestion([
            episode("First ever", daysAgo: 900, minutes: 40),
            episode("Newest", daysAgo: 1, minutes: 40),
        ]) == "Newest", "Feeds that list their oldest episode first still suggest the newest")
        precondition(suggestion([
            episode("Three hours", daysAgo: 0, minutes: 180),
            episode("One hour", daysAgo: 1, minutes: 60),
        ]) == "One hour", "A comfortable length is preferred over a very long episode")
        precondition(suggestion([
            episode("Long new", daysAgo: 0, minutes: 180),
            episode("Long old", daysAgo: 7, minutes: 200),
        ]) == "Long new", "A show with only long episodes still gets one")
        precondition(suggestion([
            episode("Clip", daysAgo: 0, minutes: 1),
            episode("Daily brief", daysAgo: 1, minutes: 7),
        ]) == "Daily brief", "A show with only short episodes gets its longest recent one")
        precondition(suggestion([episode("No details", daysAgo: nil, minutes: nil)]) == "No details")

        var daily = (0..<12).map { episode("Brief \($0)", daysAgo: Double($0), minutes: 5) }
        daily.append(episode("Years ago", daysAgo: 1_000, minutes: 45))
        precondition(suggestion(daily) != "Years ago", "Only recent episodes are suggested")

        precondition(EasySetupPlanner.isLong(episode("Long", daysAgo: 0, minutes: 173)))
        precondition(!EasySetupPlanner.isLong(episode("Unknown", daysAgo: 0, minutes: nil)))

        // The exact messages the analysis pipeline reports today.
        let steps = [
            "Finding the episode and its published transcript...": "Getting the episode",
            "Downloading the episode audio... 40%": "Getting the episode · 40%",
            "Reading the complete episode...": "Listening to the episode",
            "Transcribing the episode... 3 of 10 parts (30%)": "Listening to the episode · 30%",
            "Scanning every section of the transcript in parallel...": "Writing your questions",
            "Verifying evidence and selecting the strongest questions...": "Writing your questions",
            "Strengthening coverage across the complete episode...": "Writing your questions",
        ]
        for (detail, expected) in steps {
            let actual = EasySetupPlanner.progressText(for: detail)
            precondition(actual == expected, "\(detail) became \(actual)")
        }

        precondition(EasySetupPlanner.episodeDetail(date: nil, duration: 173 * 60) == "2 hr 53 min")
        precondition(EasySetupPlanner.episodeDetail(date: nil, duration: 45 * 60, questionCount: 6) == "6 questions · 45 min")
        precondition(EasySetupPlanner.episodeDetail(date: nil, duration: 60 * 60) == "1 hr")
        precondition(EasySetupPlanner.episodeDetail(date: nil, duration: nil, questionCount: 1) == "1 question")

        print("Easy setup regression passed")
    }
}
