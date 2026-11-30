import Foundation

/// Whose Chordy this is: the Apple account signed in to iCloud. Settings,
/// favorites and song order live in that account's iCloud key-value store,
/// so each account has its own, shared by its devices; and the song server
/// keeps a separate song list per profile ID. Signed out of iCloud, the
/// store just stays on this device.
enum Profile {
    static let cloud = NSUbiquitousKeyValueStore.default

    #if DEBUG
    /// `-localProfile`: keep the profile in this device's UserDefaults
    /// instead of iCloud, so a script can set it up (`defaults write`,
    /// including `profileID`) and start each run from the same state.
    static let local = ProcessInfo.processInfo.arguments.contains("-localProfile")
    #else
    static let local = false
    #endif

    /// Made once per account, the first time the app runs on it. (Two
    /// devices on one account starting at once before iCloud syncs could
    /// each make one; the later sync wins.)
    static let id: String = {
        if local, let id = UserDefaults.standard.string(forKey: "profileID"), !id.isEmpty { return id }
        cloud.synchronize()
        if let id = cloud.string(forKey: "profileID"), !id.isEmpty { return id }
        let id = UUID().uuidString.lowercased()
        cloud.set(id, forKey: "profileID")
        cloud.synchronize()
        return id
    }()

    /// A saved value. Builds before profiles kept it in this device's
    /// UserDefaults; the first read moves it over.
    static func object(_ key: String) -> Any? {
        if local { return UserDefaults.standard.object(forKey: key) }
        if let v = cloud.object(forKey: key) { return v }
        guard let v = UserDefaults.standard.object(forKey: key) else { return nil }
        cloud.set(v, forKey: key)
        return v
    }

    static func set(_ value: Any?, _ key: String) {
        if local { UserDefaults.standard.set(value, forKey: key); return }
        cloud.set(value, forKey: key)
    }

    /// Calls `changed` on the main actor when another device on the account
    /// changes the store.
    static func onExternalChange(_ changed: @escaping @MainActor () -> Void) {
        NotificationCenter.default.addObserver(forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification,
                                               object: cloud, queue: .main) { _ in
            MainActor.assumeIsolated { changed() }
        }
        cloud.synchronize()
    }
}
