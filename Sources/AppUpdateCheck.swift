import Foundation

// Asks the App Store whether a newer version of this app is out. No server or key is needed: Apple's public
// lookup lists the current version of every app. The same file is in each of The Agora LA's iPhone apps.

/// A version of this app on the App Store.
struct AppRelease: Codable, Equatable, Sendable {
    let version: String
    /// The app's number on the App Store.
    let storeID: Int
    /// The oldest iOS it runs on.
    let minimumOS: String
    let released: Date?

    /// Its page in the App Store app, with the Update button.
    var storeURL: URL { URL(string: "itms-apps://apps.apple.com/app/id\(storeID)")! }
}

enum AppUpdateCheck {
    /// The App Store is asked at most this often.
    static let interval: TimeInterval = 6 * 60 * 60
    /// A new version can be listed before every phone can download it, so it's offered a little later.
    static let settlingTime: TimeInterval = 3 * 60 * 60

    /// Whether to look again. A last look in the future means the clock was changed, so it doesn't count.
    static func isDue(lastCheck: Date?, now: Date) -> Bool {
        guard let lastCheck else { return true }
        let elapsed = now.timeIntervalSince(lastCheck)
        return elapsed < 0 || elapsed >= interval
    }

    /// Compares versions number by number, so 3.10 is newer than 3.9, and 3.2.0 is the same as 3.2.
    static func isNewer(_ version: String, than other: String) -> Bool {
        let left = numbers(in: version), right = numbers(in: other)
        for index in 0..<max(left.count, right.count) {
            let a = index < left.count ? left[index] : 0
            let b = index < right.count ? right[index] : 0
            if a != b { return a > b }
        }
        return false
    }

    /// The release to offer on this device, or nil when it has it already, can't run it, or it only just came out.
    static func offer(_ release: AppRelease?, installed: String, system: String, now: Date) -> AppRelease? {
        guard let release, isNewer(release.version, than: installed), !isNewer(release.minimumOS, than: system) else { return nil }
        if let released = release.released, released <= now, now.timeIntervalSince(released) < settlingTime { return nil }
        return release
    }

    /// Reads Apple's answer. Nil when the app isn't on the App Store, or the answer isn't one we know.
    static func release(from data: Data) -> AppRelease? {
        struct Answer: Decodable {
            struct App: Decodable {
                let version: String
                let trackId: Int
                let minimumOsVersion: String?
                let currentVersionReleaseDate: String?
            }

            let results: [App]
        }
        guard let app = (try? JSONDecoder().decode(Answer.self, from: data))?.results.first, !numbers(in: app.version).isEmpty else { return nil }
        return AppRelease(version: app.version, storeID: app.trackId, minimumOS: app.minimumOsVersion ?? "0",
                          released: app.currentVersionReleaseDate.flatMap { ISO8601DateFormatter().date(from: $0) })
    }

    static func lookupURL(bundleID: String) -> URL {
        var components = URLComponents(string: "https://itunes.apple.com/lookup")!
        components.queryItems = [URLQueryItem(name: "bundleId", value: bundleID)]
        return components.url!
    }

    private static func numbers(in version: String) -> [Int] {
        version.split(separator: ".").compactMap { Int($0.prefix { $0.isASCII && $0.isNumber }) }
    }
}
