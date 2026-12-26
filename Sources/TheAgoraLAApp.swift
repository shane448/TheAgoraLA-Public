import SwiftUI
import UserNotifications

@main
struct TheAgoraLAApp: App {
    @StateObject private var pointsStore = PointsStore()
    @StateObject private var episodeStore = EpisodeStore()
    @StateObject private var aiAccount = AIAccountStore()
    @StateObject private var updates = AppUpdates.shared

    init() {
        // Set before launch finishes, so tapping the notification that opened the app goes to the App Store.
        UNUserNotificationCenter.current().delegate = AppUpdates.shared
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(pointsStore)
                .environmentObject(episodeStore)
                .environmentObject(aiAccount)
                .environmentObject(updates)
        }
        // iOS wakes the app from time to time to look for a new version on the App Store.
        .backgroundTask(.appRefresh(AppUpdates.refreshTaskID)) {
            await AppUpdates.shared.scheduleBackgroundCheck()
            await AppUpdates.shared.checkInBackground()
        }
    }
}
