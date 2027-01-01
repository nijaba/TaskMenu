import Foundation

/// Saved views in the app's preferences.
enum SavedViewStore {
    static func load(
        from userDefaults: UserDefaults, key: String = Constants.UserDefaults.savedViewsKey
    ) -> [SavedView] {
        guard let data = userDefaults.data(forKey: key) else { return [] }
        return (try? JSONDecoder().decode([SavedView].self, from: data)) ?? []
    }

    static func save(
        _ views: [SavedView], to userDefaults: UserDefaults, key: String = Constants.UserDefaults.savedViewsKey
    ) {
        guard let data = try? JSONEncoder().encode(views) else { return }
        userDefaults.set(data, forKey: key)
    }
}
