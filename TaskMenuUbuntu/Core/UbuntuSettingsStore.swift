import Foundation

/// The settings as copied and pasted here: `AppState`'s, but with the number
/// beside the top bar icon, which Ubuntu keeps apart, and without those that
/// only the Mac has, whose values here would reset a Mac's.
@MainActor
final class UbuntuSettingsStore: SettingsTransferStore {
    /// By the name the import preview gives them.
    private static let macOnly: [(name: String, clear: @MainActor (inout AppSettings) -> Void)] = [
        ("Reduce transparency", { $0.reduceTransparency = nil }),
        ("Keep on Top", { $0.windowKeepsOnTop = nil }),
        ("Window shortcut", { $0.globalShortcut = nil }),
        ("Editor width", { $0.windowEditorFraction = nil }),
    ]

    private let state: AppState
    private let iconCount: @MainActor () -> MenuBarCounterMode
    private let setIconCount: @MainActor (MenuBarCounterMode) -> Void

    init(
        state: AppState,
        iconCount: @escaping @MainActor () -> MenuBarCounterMode,
        setIconCount: @escaping @MainActor (MenuBarCounterMode) -> Void
    ) {
        self.state = state
        self.iconCount = iconCount
        self.setIconCount = setIconCount
    }

    var settingsNames: SettingsNames { state.settingsNames }
    var takesAccountsAndViews: Bool { state.takesAccountsAndViews }

    var currentAppSettings: AppSettings {
        var settings = state.currentAppSettings
        settings.menuBarCounter = iconCount()
        for setting in Self.macOnly { setting.clear(&settings) }
        return settings
    }

    func applyAppSettings(_ settings: AppSettings) {
        var settings = settings
        if let count = settings.menuBarCounter { setIconCount(count) }
        settings.menuBarCounter = nil
        state.applyAppSettings(settings)
    }

    func exportText(now: Date = Date()) -> String {
        SettingsText.export(currentAppSettings, names: settingsNames, now: now)
    }

    /// What `text` would change; what only the Mac has is named as skipped.
    func preview(_ text: String) throws -> SettingsImportPreview {
        var preview = try SettingsTransfer.preview(text, against: self)
        for setting in Self.macOnly where preview.changes.contains(where: { $0.setting == setting.name }) {
            preview.changes.removeAll { $0.setting == setting.name }
            setting.clear(&preview.settingsToApply)
            preview.skipped.append("\(setting.name) (only for the Mac app)")
        }
        return preview
    }
}
