import Foundation

/// Last known audio duration in seconds, shared with the editor. Updated by
/// ContentView when AudioPlayerManager posts `.audioDurationUpdated`.
/// Lock-protected so any thread can read it safely.
final class PlayerDurationCache: @unchecked Sendable {
    static let shared = PlayerDurationCache()
    private init() {}

    private let lock = NSLock()
    private var storedDuration: Double = 0

    var duration: Double {
        get {
            lock.lock()
            defer { lock.unlock() }
            return storedDuration
        }
        set {
            lock.lock()
            storedDuration = newValue
            lock.unlock()
        }
    }
}
