import BackgroundTasks
import SwiftUI
import UIKit
import UserNotifications

/// Tells people when a newer version of the app is on the App Store: on screen while the app is open, and with one
/// notification for each version when iOS lets the app look while it's closed. Tapping either opens the App Store.
/// The same file is in each of The Agora LA's iPhone apps.
///
/// To see it in a debug build, launch with `-AppUpdateTest 99.0`: that version counts as released, and the
/// notification arrives as soon as the app closes.
@MainActor
final class AppUpdates: NSObject, ObservableObject {
    static let shared = AppUpdates()
    /// Also in Info.plist, under BGTaskSchedulerPermittedIdentifiers, in apps that use `scheduleBackgroundCheck`.
    nonisolated static let refreshTaskID = (Bundle.main.bundleIdentifier ?? "") + ".updates"
    nonisolated static let notificationID = "app-update"

    /// The newer version to show in the app. Nil when the app is up to date, or after Not Now.
    @Published private(set) var offered: AppRelease?
    /// Whether to also send a notification. On unless it's turned off in the app.
    @Published private(set) var wantsNotifications: Bool
    @Published private(set) var permission: UNAuthorizationStatus = .notDetermined

    private let defaults = UserDefaults.standard

    static let appName = (Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String) ?? "the app"
    private static let installed = (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "0"

    override private init() {
        wantsNotifications = defaults.object(forKey: "AppUpdateNotifications") as? Bool ?? true
        super.init()
        refreshOffer()
    }

    // MARK: While the app is open

    /// Call each time the app comes to the screen. With `quietly`, an app that has never asked about notifications
    /// may send this one without asking: iOS puts it in Notification Center, with no sound or banner.
    func appBecameActive(quietly: Bool) async {
        // What the notification says is on screen now, or done.
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [Self.notificationID])
        await refreshPermission()
        if quietly, wantsNotifications, permission == .notDetermined {
            _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge, .provisional])
            await refreshPermission()
        }
        await lookIfDue()
        refreshOffer()
    }

    /// Hides this version in the app. The next one shows again.
    func notNow() {
        defaults.set(offered?.version, forKey: "AppUpdateDismissed")
        refreshOffer()
    }

    func openAppStore() {
        guard let release = newerRelease else { return }
        UIApplication.shared.open(release.storeURL)
    }

    /// What the switch in the app shows: off while notifications aren't allowed for the app.
    var sendsNotifications: Bool { wantsNotifications && permission != .denied }

    /// Turning it on asks for permission, unless that was answered before.
    func setWantsNotifications(_ on: Bool) async {
        if on {
            await refreshPermission()
            if permission == .notDetermined || permission == .provisional {
                _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])
                await refreshPermission()
            }
        }
        wantsNotifications = on
        defaults.set(on, forKey: "AppUpdateNotifications")
    }

    private func refreshPermission() async {
        permission = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
    }

    // MARK: While the app is closed

    /// Asks iOS to wake the app for a look. iOS picks the time: often for apps used daily, rarely for others.
    func scheduleBackgroundCheck() {
        guard wantsNotifications else { return BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.refreshTaskID) }
        let request = BGAppRefreshTaskRequest(identifier: Self.refreshTaskID)
        request.earliestBeginDate = Date(timeIntervalSinceNow: AppUpdateCheck.interval)
        try? BGTaskScheduler.shared.submit(request)
    }

    /// Runs when iOS wakes the app: one notification for each version.
    func checkInBackground() async {
        await lookIfDue()
        guard wantsNotifications, let release = newerRelease,
              ![defaults.string(forKey: "AppUpdateNotified"), defaults.string(forKey: "AppUpdateDismissed")].contains(release.version) else { return }
        await refreshPermission()
        guard [.authorized, .provisional, .ephemeral].contains(permission) else { return }
        let content = UNMutableNotificationContent()
        content.title = "A new version of \(Self.appName) is ready"
        content.body = "Tap to get version \(release.version) from the App Store."
        let request = UNNotificationRequest(identifier: Self.notificationID, content: content, trigger: nil)
        guard (try? await UNUserNotificationCenter.current().add(request)) != nil else { return }
        defaults.set(release.version, forKey: "AppUpdateNotified")
    }

    #if DEBUG
    /// With `-AppUpdateTest`, the notification that would arrive later arrives now.
    func testNotification() {
        guard testVersion != nil else { return }
        let task = UIApplication.shared.beginBackgroundTask(withName: "App update test", expirationHandler: nil)
        Task {
            await checkInBackground()
            UIApplication.shared.endBackgroundTask(task)
        }
    }

    private var testVersion: String? { defaults.string(forKey: "AppUpdateTest") }
    #endif

    // MARK: The App Store's answer

    /// The newest version found so far, if it's newer than this one and runs on this device.
    private var newerRelease: AppRelease? {
        #if DEBUG
        if let testVersion {
            return AppRelease(version: testVersion, storeID: 0, minimumOS: "0", released: nil)
        }
        #endif
        let saved = defaults.data(forKey: "AppUpdateRelease").flatMap { try? JSONDecoder().decode(AppRelease.self, from: $0) }
        return AppUpdateCheck.offer(saved, installed: Self.installed, system: UIDevice.current.systemVersion, now: Date())
    }

    private func refreshOffer() {
        let release = newerRelease
        let next = release?.version == defaults.string(forKey: "AppUpdateDismissed") ? nil : release
        if next != offered { offered = next }
    }

    private func lookIfDue() async {
        let now = Date()
        guard AppUpdateCheck.isDue(lastCheck: defaults.object(forKey: "AppUpdateLastCheck") as? Date, now: now),
              let bundleID = Bundle.main.bundleIdentifier else { return }
        var request = URLRequest(url: AppUpdateCheck.lookupURL(bundleID: bundleID))
        request.timeoutInterval = 15
        request.cachePolicy = .reloadIgnoringLocalCacheData
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return }
        defaults.set(now, forKey: "AppUpdateLastCheck")
        guard let release = AppUpdateCheck.release(from: data) else { return }
        defaults.set(try? JSONEncoder().encode(release), forKey: "AppUpdateRelease")
    }
}

/// For apps with no other notifications: set `UNUserNotificationCenter.current().delegate = AppUpdates.shared` before
/// launch finishes. Apps that have their own delegate call `openAppStore()` for `notificationID` instead.
extension AppUpdates: UNUserNotificationCenterDelegate {
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions { [.banner, .list] }

    /// Not the `async` version, which answers iOS from a background thread. iOS expects this answer on the main one.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let isAppUpdate = response.notification.request.identifier == Self.notificationID
        nonisolated(unsafe) let done = completionHandler
        Task { @MainActor in
            if isAppUpdate { openAppStore() }
            done()
        }
    }
}
