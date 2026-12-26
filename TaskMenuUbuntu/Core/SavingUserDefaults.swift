import Foundation

/// The app's settings, in `~/.config/taskmenu.plist`. Outside Apple's systems
/// `UserDefaults` writes them only when told to: this one does so soon after
/// each change.
final class SavingUserDefaults: UserDefaults {
    /// What `UserDefaults.standard` holds.
    nonisolated(unsafe) static let app: UserDefaults = SavingUserDefaults(suiteName: nil) ?? .standard

    private let lock = NSLock()
    private var isSaving = false

    /// The setters for numbers and switches end up here as well.
    override func set(_ value: Any?, forKey defaultName: String) {
        super.set(value, forKey: defaultName)
        saveSoon()
    }

    override func removeObject(forKey defaultName: String) {
        super.removeObject(forKey: defaultName)
        saveSoon()
    }

    /// Changes made together are written together.
    private func saveSoon() {
        let isFirst = lock.withLock {
            defer { isSaving = true }
            return !isSaving
        }
        guard isFirst else { return }
        // Usable from any thread, as `UserDefaults` is.
        nonisolated(unsafe) let defaults = self
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.2) {
            defaults.lock.withLock { defaults.isSaving = false }
            defaults.synchronize()
        }
    }
}
