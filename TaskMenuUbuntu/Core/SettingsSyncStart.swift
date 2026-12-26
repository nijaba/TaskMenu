import Foundation

/// The first Ubuntu version had no settings sync and noted, in the place of
/// the user's answer, that it stays off. Nobody chose that: takes the note
/// back once, so this device joins or asks like any new one.
enum SettingsSyncStart {
    private static let doneKey = "ubuntuSettingsSyncStart"

    /// Call before the `AppState` reads `defaults`.
    static func forgetAnswerNobodyGave(in defaults: UserDefaults) {
        guard !defaults.bool(forKey: doneKey) else { return }
        defaults.set(true, forKey: doneKey)
        guard defaults.object(forKey: Constants.UserDefaults.settingsSyncDecidedKey) != nil,
              defaults.data(forKey: Constants.UserDefaults.settingsSyncKey) == nil
        else { return }
        defaults.set(false, forKey: Constants.UserDefaults.settingsSyncDecidedKey)
    }
}
