import Foundation
import Security

/// Where the synced settings live: iCloud in the app, a fake in tests and
/// `--testing-window`. `AppState` touches it only while the sync is on.
@MainActor
protocol SettingsSyncStoring: AnyObject {
    func object(forKey key: String) -> Any?
    func set(_ value: Any, forKey key: String)
    /// Starts reporting; `onChange` runs after another Mac changed something,
    /// or the Mac's iCloud account changed.
    func start(onChange: @escaping @MainActor () -> Void)
    func stop()
}

/// Apple's iCloud key-value store. The system keeps the values on disk and
/// sends and fetches them by itself, also after a time without a connection
/// or an iCloud account.
@MainActor
final class ICloudSettingsSyncStore: SettingsSyncStoring {
    private static let entitlement = "com.apple.developer.ubiquity-kvstore-identifier"

    private let store = NSUbiquitousKeyValueStore.default
    private var observer: (any NSObjectProtocol)?

    /// Nil in a build signed without the iCloud entitlement (CI and unsigned
    /// builds), where nothing would ever sync: Settings then has no switch.
    init?() {
        guard let task = SecTaskCreateFromSelf(nil),
              SecTaskCopyValueForEntitlement(task, Self.entitlement as CFString, nil) != nil
        else { return nil }
    }

    func object(forKey key: String) -> Any? {
        store.object(forKey: key)
    }

    func set(_ value: Any, forKey key: String) {
        store.set(value, forKey: key)
    }

    func start(onChange: @escaping @MainActor () -> Void) {
        stop()
        observer = NotificationCenter.default.addObserver(
            forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification,
            object: store,
            queue: .main
        ) { _ in
            MainActor.assumeIsolated { onChange() }
        }
        // Fetches what changed while TaskMenu wasn't running.
        store.synchronize()
    }

    func stop() {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
    }
}
