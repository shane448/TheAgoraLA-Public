import Foundation

@main
struct AppUpdateRegression {
    static func main() {
        func newer(_ a: String, _ b: String) -> Bool { AppUpdateCheck.isNewer(a, than: b) }
        precondition(newer("1.0.7", "1.0.6"))
        precondition(newer("3.10", "3.9"), "Compared as numbers, not letters")
        precondition(newer("2.0", "1.9.9"))
        precondition(newer("3.2.1", "3.2"))
        precondition(!newer("3.2", "3.2.0") && !newer("3.2.0", "3.2"), "A trailing zero is the same version")
        precondition(!newer("1.0.6", "1.0.6"))
        precondition(!newer("1.0.5", "1.0.6"), "TestFlight can be ahead of the App Store")

        // Shaped like Apple's answer, with the fields we don't use left in.
        let answer = Data("""
        {"resultCount":1,"results":[{"trackId":1234567890,"trackName":"Agora","bundleId":"com.example","version":"1.0.7",
        "minimumOsVersion":"16.0","currentVersionReleaseDate":"2026-12-20T08:00:00Z","price":0.00,"screenshotUrls":[]}]}
        """.utf8)
        guard let release = AppUpdateCheck.release(from: answer) else { preconditionFailure("Apple's answer should be read") }
        precondition(release.version == "1.0.7" && release.minimumOS == "16.0")
        precondition(release.storeURL.absoluteString == "itms-apps://apps.apple.com/app/id1234567890")
        guard let released = release.released else { preconditionFailure("The release date should be read") }

        precondition(AppUpdateCheck.release(from: Data(#"{"resultCount":0,"results":[]}"#.utf8)) == nil, "Not on the App Store")
        precondition(AppUpdateCheck.release(from: Data("<html>Busy</html>".utf8)) == nil)
        precondition(AppUpdateCheck.release(from: Data(#"{"results":[{"trackId":1,"version":"beta"}]}"#.utf8)) == nil)

        func offered(installed: String = "1.0.6", system: String = "26.1", after hours: Double = 24) -> Bool {
            AppUpdateCheck.offer(release, installed: installed, system: system, now: released.addingTimeInterval(hours * 3600)) != nil
        }
        precondition(offered())
        precondition(!offered(installed: "1.0.7"), "Already updated")
        precondition(!offered(system: "15.8"), "This phone can't run it")
        precondition(offered(system: "16.0"))
        precondition(!offered(after: 1), "Just out: not every phone can download it yet")
        precondition(offered(after: 4))
        precondition(offered(after: -48), "A phone with the wrong date still hears about it")
        precondition(AppUpdateCheck.offer(nil, installed: "1.0", system: "26.0", now: released) == nil)

        // What was found is kept on the phone between launches.
        let saved = try? JSONDecoder().decode(AppRelease.self, from: JSONEncoder().encode(release))
        precondition(saved == release)

        let now = Date(timeIntervalSince1970: 2_000_000_000)
        precondition(AppUpdateCheck.isDue(lastCheck: nil, now: now))
        precondition(!AppUpdateCheck.isDue(lastCheck: now.addingTimeInterval(-3600), now: now))
        precondition(AppUpdateCheck.isDue(lastCheck: now.addingTimeInterval(-7 * 3600), now: now))
        precondition(AppUpdateCheck.isDue(lastCheck: now.addingTimeInterval(86_400), now: now), "The clock was changed")

        precondition(AppUpdateCheck.lookupURL(bundleID: "com.theagora.la").absoluteString == "https://itunes.apple.com/lookup?bundleId=com.theagora.la")
        print("App update checks passed.")
    }
}
