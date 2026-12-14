import Foundation

// Settings export and import: the JSON format, parsing and validation, the
// "Will change / Skipped" preview, and applying through a small store
// protocol (`UserDefaultsSettingsStore` for the command line, `AppState` for
// the running app). Pure logic only: no AppKit, no Keychain, no network.
//
// File format:
//
//     {"format": "TaskMenu settings", "version": 1,
//      "exportedAt": "<ISO 8601>", "app": {...}}
//
// Every section is optional, so later versions can add their own
// ("accounts", "views", "window") without changing the format; a reader
// imports the sections and keys it knows and lists the rest as skipped.
// Never part of the file: sign-in tokens, task data, the offline cache or
// queue, update-check history, or anything from the Keychain.

/// The "app" section: preferences from Settings and the popover. Every field
/// is optional: an export writes the current value of each, an import
/// applies only the fields present.
struct AppSettings: Codable, Sendable, Equatable {
    var primarySortOrder: TaskSortOrder?
    var secondarySortOrder: TaskSortOrder?
    var menuBarCounter: MenuBarCounterMode?
    var sideBySideLists: Bool?
    var primaryListId: String?
    var secondaryListId: String?
    var dueDateNotifications: Bool?
    var reduceTransparency: Bool?
    /// Always nil in Mac App Store builds, which have no update checker.
    var automaticUpdateChecks: Bool?
    var primarySortReversed: Bool?
    var secondarySortReversed: Bool?
    var windowKeepsOnTop: Bool?
    var globalShortcut: GlobalShortcutSetting?
    var windowEditorFraction: Double?
    var notesPreviewEnabled: Bool?
}

/// The window shortcut in a settings file: a shortcut, or none (JSON null)
/// when the user cleared it.
enum GlobalShortcutSetting: Codable, Sendable, Equatable {
    case none
    case shortcut(GlobalShortcut)

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        self = container.decodeNil() ? .none : .shortcut(try container.decode(GlobalShortcut.self))
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .none: try container.encodeNil()
        case let .shortcut(shortcut): try container.encode(shortcut)
        }
    }
}

/// The whole exported file.
struct SettingsDocument: Codable, Sendable, Equatable {
    var format: String
    var version: Int
    var exportedAt: String
    var app: AppSettings?
}

/// Why a text cannot be imported at all. Nothing is applied in these cases.
enum SettingsTransferError: Error, Equatable, Sendable {
    case invalidJSON
    case wrongFormat
    case invalidVersion

    var message: String {
        switch self {
        case .invalidJSON:
            "This is not valid JSON."
        case .wrongFormat:
            "This is not a TaskMenu settings file (\"format\" must be \"\(SettingsTransfer.formatName)\")."
        case .invalidVersion:
            "This settings file has no valid \"version\"."
        }
    }
}

/// A parsed file: the valid known settings, and a description of every
/// part that was skipped (unknown or newer sections and keys, invalid values).
struct SettingsImport: Sendable, Equatable {
    var version: Int
    var app: AppSettings
    var skipped: [String]
}

/// One "Will change" line.
struct SettingChange: Sendable, Equatable {
    var setting: String
    var oldValue: String
    var newValue: String
}

/// What an import would do against the current settings.
struct SettingsImportPreview: Sendable, Equatable {
    var changes: [SettingChange]
    var skipped: [String]
    /// Only the settings whose value differs from the current one.
    var settingsToApply: AppSettings

    /// The preview shown in the Settings sheet and printed by
    /// `--import-settings`.
    var text: String {
        var lines = changes.map { "Will change: \($0.setting): \($0.oldValue) → \($0.newValue)" }
        if lines.isEmpty {
            lines.append("No changes.")
        }
        lines += skipped.map { "Skipped: \($0)" }
        return lines.joined(separator: "\n")
    }
}

/// Where settings are read from and written to.
@MainActor
protocol SettingsTransferStore: AnyObject {
    /// The current value of every exportable setting (list selections only
    /// when one is set).
    var currentAppSettings: AppSettings { get }
    /// Writes every non-nil field; nil fields are left alone.
    func applyAppSettings(_ settings: AppSettings)
}

/// Reads and writes the app's settings directly in a UserDefaults domain,
/// with the same keys and defaults `AppState` uses. For the command line,
/// where no `AppState` exists.
@MainActor
final class UserDefaultsSettingsStore: SettingsTransferStore {
    private let userDefaults: UserDefaults

    init(userDefaults: UserDefaults) {
        self.userDefaults = userDefaults
    }

    // Defaults mirror `AppState.init`.
    var currentAppSettings: AppSettings {
        typealias Keys = Constants.UserDefaults
        var settings = AppSettings(
            primarySortOrder: userDefaults.string(forKey: Keys.taskSortOrderKey)
                .flatMap(TaskSortOrder.init(rawValue:)) ?? .myOrder,
            secondarySortOrder: userDefaults.string(forKey: Keys.secondaryTaskSortOrderKey)
                .flatMap(TaskSortOrder.init(rawValue:)) ?? .myOrder,
            menuBarCounter: userDefaults.string(forKey: Keys.menuBarCounterModeKey)
                .flatMap(MenuBarCounterMode.init(rawValue:)) ?? .off,
            sideBySideLists: userDefaults.object(forKey: Keys.sideBySideListsEnabledKey) as? Bool ?? false,
            primaryListId: userDefaults.string(forKey: Keys.primarySelectedListIdKey),
            secondaryListId: userDefaults.string(forKey: Keys.secondarySelectedListIdKey),
            dueDateNotifications: userDefaults.object(forKey: Keys.dueDateNotificationsEnabledKey) as? Bool ?? true,
            reduceTransparency: userDefaults.bool(forKey: Keys.reduceTransparencyKey),
            primarySortReversed: userDefaults.bool(forKey: Keys.taskSortReversedKey),
            secondarySortReversed: userDefaults.bool(forKey: Keys.secondaryTaskSortReversedKey),
            windowKeepsOnTop: userDefaults.object(forKey: Keys.windowKeepsOnTopKey) as? Bool ?? true,
            globalShortcut: GlobalShortcut.load(from: userDefaults).map(GlobalShortcutSetting.shortcut)
                ?? GlobalShortcutSetting.none,
            windowEditorFraction: userDefaults.object(forKey: Keys.windowEditorFractionKey) as? Double ?? 0.5,
            notesPreviewEnabled: userDefaults.object(forKey: Keys.notesPreviewEnabledKey) as? Bool ?? true
        )
        #if !APP_STORE_BUILD
        settings.automaticUpdateChecks = userDefaults.object(
            forKey: Keys.automaticUpdateChecksEnabledKey
        ) as? Bool ?? true
        #endif
        return settings
    }

    func applyAppSettings(_ settings: AppSettings) {
        typealias Keys = Constants.UserDefaults
        if let value = settings.primarySortOrder {
            userDefaults.set(value.rawValue, forKey: Keys.taskSortOrderKey)
        }
        if let value = settings.secondarySortOrder {
            userDefaults.set(value.rawValue, forKey: Keys.secondaryTaskSortOrderKey)
        }
        if let value = settings.menuBarCounter {
            userDefaults.set(value.rawValue, forKey: Keys.menuBarCounterModeKey)
        }
        if let value = settings.sideBySideLists {
            userDefaults.set(value, forKey: Keys.sideBySideListsEnabledKey)
        }
        if let value = settings.primaryListId {
            userDefaults.set(value, forKey: Keys.primarySelectedListIdKey)
        }
        if let value = settings.secondaryListId {
            userDefaults.set(value, forKey: Keys.secondarySelectedListIdKey)
        }
        if let value = settings.dueDateNotifications {
            userDefaults.set(value, forKey: Keys.dueDateNotificationsEnabledKey)
        }
        if let value = settings.reduceTransparency {
            userDefaults.set(value, forKey: Keys.reduceTransparencyKey)
        }
        if let value = settings.primarySortReversed {
            userDefaults.set(value, forKey: Keys.taskSortReversedKey)
        }
        if let value = settings.secondarySortReversed {
            userDefaults.set(value, forKey: Keys.secondaryTaskSortReversedKey)
        }
        if let value = settings.windowKeepsOnTop {
            userDefaults.set(value, forKey: Keys.windowKeepsOnTopKey)
        }
        if let value = settings.notesPreviewEnabled {
            userDefaults.set(value, forKey: Keys.notesPreviewEnabledKey)
        }
        if let value = settings.windowEditorFraction {
            userDefaults.set(value, forKey: Keys.windowEditorFractionKey)
        }
        if let value = settings.globalShortcut {
            let shortcut: GlobalShortcut? = if case let .shortcut(shortcut) = value { shortcut } else { nil }
            if let data = GlobalShortcut.storedData(shortcut) {
                userDefaults.set(data, forKey: Keys.globalShortcutKey)
            }
        }
        #if !APP_STORE_BUILD
        if let value = settings.automaticUpdateChecks {
            userDefaults.set(value, forKey: Keys.automaticUpdateChecksEnabledKey)
        }
        #endif
    }
}

enum SettingsTransfer {
    static let formatName = "TaskMenu settings"
    static let currentVersion = 1

    // MARK: Export

    /// Pretty-printed JSON with sorted keys. `now` is injected so the
    /// `exportedAt` stamp is testable.
    static func exportJSON(_ settings: AppSettings, now: Date) -> String {
        let document = SettingsDocument(
            format: formatName,
            version: currentVersion,
            exportedAt: ISO8601DateFormatter().string(from: now),
            app: settings
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        // Encoding plain strings, bools, and enums cannot fail.
        guard let data = try? encoder.encode(document),
              let text = String(data: data, encoding: .utf8)
        else { return "" }
        return text
    }

    // MARK: Import

    /// Parses and validates `text`. Throws (and nothing may be applied) for
    /// invalid JSON, a wrong or missing "format", or a missing or invalid
    /// "version". Everything else that is not understood ends up in
    /// `skipped`.
    static func parse(_ text: String) throws -> SettingsImport {
        let object: Any
        do {
            object = try JSONSerialization.jsonObject(with: Data(text.utf8))
        } catch {
            throw SettingsTransferError.invalidJSON
        }
        guard let root = object as? [String: Any],
              root["format"] as? String == formatName
        else {
            throw SettingsTransferError.wrongFormat
        }
        guard let version = integer(root["version"]), version >= 1 else {
            throw SettingsTransferError.invalidVersion
        }

        var skipped: [String] = []
        if version > currentVersion {
            skipped.append(
                "version \(version) is newer than this app understands (\(currentVersion)); "
                    + "only known settings are imported"
            )
        }

        let knownTopLevelKeys: Set<String> = ["format", "version", "exportedAt", "app"]
        for key in root.keys.sorted() where !knownTopLevelKeys.contains(key) {
            skipped.append("\(key) (unknown section)")
        }

        var app = AppSettings()
        if let section = root["app"] {
            if let fields = section as? [String: Any] {
                app = parseAppSection(fields, skipped: &skipped)
            } else {
                skipped.append("app (not an object)")
            }
        }
        return SettingsImport(version: version, app: app, skipped: skipped)
    }

    /// The settings that differ from `current`, as display lines, plus the
    /// skipped parts of the file.
    static func preview(_ imported: SettingsImport, current: AppSettings) -> SettingsImportPreview {
        var changes: [SettingChange] = []
        var toApply = AppSettings()

        func compare<Value: Equatable>(
            _ keyPath: WritableKeyPath<AppSettings, Value?>,
            _ name: String,
            _ display: (Value) -> String
        ) {
            guard let new = imported.app[keyPath: keyPath], new != current[keyPath: keyPath] else { return }
            toApply[keyPath: keyPath] = new
            changes.append(SettingChange(
                setting: name,
                oldValue: current[keyPath: keyPath].map(display) ?? "not set",
                newValue: display(new)
            ))
        }

        let onOff: (Bool) -> String = { $0 ? "On" : "Off" }
        let listID: (String) -> String = { $0 }
        compare(\.primarySortOrder, "Sort order") { $0.displayName }
        compare(\.secondarySortOrder, "Second list sort order") { $0.displayName }
        compare(\.menuBarCounter, "Show in menu bar") { $0.title }
        compare(\.sideBySideLists, "Show two lists side by side", onOff)
        compare(\.primaryListId, "Selected list", listID)
        compare(\.secondaryListId, "Second list selection", listID)
        compare(\.dueDateNotifications, "Due date notifications", onOff)
        compare(\.reduceTransparency, "Reduce transparency", onOff)
        compare(\.automaticUpdateChecks, "Automatically check for updates", onOff)
        compare(\.primarySortReversed, "Reverse order", onOff)
        compare(\.secondarySortReversed, "Second list reverse order", onOff)
        compare(\.notesPreviewEnabled, "Notes in the task list", onOff)
        compare(\.windowKeepsOnTop, "Keep on Top", onOff)
        compare(\.windowEditorFraction, "Editor width") { "\(Int(($0 * 100).rounded()))%" }
        compare(\.globalShortcut, "Window shortcut") { setting in
            if case let .shortcut(shortcut) = setting { shortcut.displayString } else { "None" }
        }

        return SettingsImportPreview(changes: changes, skipped: imported.skipped, settingsToApply: toApply)
    }

    @MainActor
    static func preview(_ text: String, against store: any SettingsTransferStore) throws -> SettingsImportPreview {
        try preview(parse(text), current: store.currentAppSettings)
    }

    /// Applies only the previewed changes. Returns how many settings changed.
    @MainActor
    @discardableResult
    static func apply(_ preview: SettingsImportPreview, to store: any SettingsTransferStore) -> Int {
        guard !preview.changes.isEmpty else { return 0 }
        store.applyAppSettings(preview.settingsToApply)
        return preview.changes.count
    }

    // MARK: Validation

    private static func parseAppSection(_ fields: [String: Any], skipped: inout [String]) -> AppSettings {
        var app = AppSettings()
        for key in fields.keys.sorted() {
            guard let value = fields[key] else { continue }
            let isValid: Bool
            switch key {
            case "primarySortOrder":
                app.primarySortOrder = (value as? String).flatMap(TaskSortOrder.init(rawValue:))
                isValid = app.primarySortOrder != nil
            case "secondarySortOrder":
                app.secondarySortOrder = (value as? String).flatMap(TaskSortOrder.init(rawValue:))
                isValid = app.secondarySortOrder != nil
            case "menuBarCounter":
                app.menuBarCounter = (value as? String).flatMap(MenuBarCounterMode.init(rawValue:))
                isValid = app.menuBarCounter != nil
            case "sideBySideLists":
                app.sideBySideLists = boolean(value)
                isValid = app.sideBySideLists != nil
            case "primaryListId":
                app.primaryListId = listIdentifier(value)
                isValid = app.primaryListId != nil
            case "secondaryListId":
                app.secondaryListId = listIdentifier(value)
                isValid = app.secondaryListId != nil
            case "dueDateNotifications":
                app.dueDateNotifications = boolean(value)
                isValid = app.dueDateNotifications != nil
            case "reduceTransparency":
                app.reduceTransparency = boolean(value)
                isValid = app.reduceTransparency != nil
            case "primarySortReversed":
                app.primarySortReversed = boolean(value)
                isValid = app.primarySortReversed != nil
            case "secondarySortReversed":
                app.secondarySortReversed = boolean(value)
                isValid = app.secondarySortReversed != nil
            case "notesPreviewEnabled":
                app.notesPreviewEnabled = boolean(value)
                isValid = app.notesPreviewEnabled != nil
            case "windowKeepsOnTop":
                app.windowKeepsOnTop = boolean(value)
                isValid = app.windowKeepsOnTop != nil
            case "windowEditorFraction":
                // The wide window's divider: the editor's share of the width.
                app.windowEditorFraction = number(value).flatMap { (0.1...0.9).contains($0) ? $0 : nil }
                isValid = app.windowEditorFraction != nil
            case "globalShortcut":
                app.globalShortcut = shortcutSetting(value)
                isValid = app.globalShortcut != nil
            case "automaticUpdateChecks":
                #if APP_STORE_BUILD
                // No update checker, and no toggle, in Mac App Store builds.
                skipped.append("app.\(key) (not available in this build)")
                continue
                #else
                app.automaticUpdateChecks = boolean(value)
                isValid = app.automaticUpdateChecks != nil
                #endif
            default:
                skipped.append("app.\(key) (unknown setting)")
                continue
            }
            if !isValid {
                skipped.append("app.\(key) (\(jsonDescription(value)) is not a valid value)")
            }
        }
        return app
    }

    /// A JSON `true`/`false` only; numbers are not booleans here.
    private static func boolean(_ value: Any) -> Bool? {
        guard let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() else { return nil }
        return number.boolValue
    }

    /// null (no shortcut) or {"keyCode", "modifierFlagsRawValue", "keyLabel"}
    /// with Command, Option or Control.
    private static func shortcutSetting(_ value: Any) -> GlobalShortcutSetting? {
        if value is NSNull { return GlobalShortcutSetting.none }
        guard let fields = value as? [String: Any],
              let keyCode = integer(fields["keyCode"]), (0...0x7F).contains(keyCode),
              let flags = integer(fields["modifierFlagsRawValue"]), flags >= 0,
              let label = fields["keyLabel"] as? String, !label.isEmpty, label.count <= 8,
              label.rangeOfCharacter(from: .controlCharacters) == nil
        else { return nil }
        let shortcut = GlobalShortcut(keyCode: UInt16(keyCode), modifierFlagsRawValue: UInt(flags), keyLabel: label)
        return shortcut.hasRequiredModifier ? .shortcut(shortcut) : nil
    }

    /// A finite JSON number (not a boolean).
    private static func number(_ value: Any) -> Double? {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
        let double = number.doubleValue
        return double.isFinite ? double : nil
    }

    /// A whole JSON number (not a boolean).
    private static func integer(_ value: Any?) -> Int? {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
        let double = number.doubleValue
        guard double.rounded() == double, abs(double) < Double(Int32.max) else { return nil }
        return Int(double)
    }

    /// A Google task-list id: a non-empty, reasonably short string without
    /// whitespace or control characters.
    private static func listIdentifier(_ value: Any) -> String? {
        guard let string = value as? String,
              !string.isEmpty,
              string.count <= 256,
              string.rangeOfCharacter(from: .whitespacesAndNewlines.union(.controlCharacters)) == nil
        else { return nil }
        return string
    }

    private static func jsonDescription(_ value: Any) -> String {
        if value is NSNull { return "null" }
        if let bool = boolean(value) { return bool ? "true" : "false" }
        if let string = value as? String {
            let shown = string.count > 40 ? String(string.prefix(40)) + "…" : string
            return "\"\(shown)\""
        }
        if let number = value as? NSNumber { return number.stringValue }
        if value is [Any] { return "a list" }
        if value is [String: Any] { return "an object" }
        return "this value"
    }
}
