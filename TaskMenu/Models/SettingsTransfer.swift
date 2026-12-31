import Foundation
#if os(Linux)
import CoreFoundation
#endif

// Settings export and import: the JSON format (the plain text one is in
// `SettingsText.swift`), parsing and validation, the "Will change / Skipped"
// preview, and applying through a small store protocol (`UserDefaultsSettingsStore` for the command line, `AppState` for
// the running app). Pure logic only: no AppKit, no Keychain, no network.
//
// File format:
//
//     {"format": "TaskMenu settings", "version": 1,
//      "exportedAt": "<ISO 8601>", "app": {...},
//      "accounts": {"<account ID>": {"colorHex": …}}, "views": [{…}]}
//
// Every section is optional, so later versions can add their own without
// changing the format; a reader imports the sections and keys it knows and
// lists the rest as skipped. Accounts and views in a file are added or
// changed; those it doesn't name stay.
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
    /// Only in the direct download, the one build that updates itself.
    var automaticUpdateChecks: Bool?
    var primarySortReversed: Bool?
    var secondarySortReversed: Bool?
    var windowKeepsOnTop: Bool?
    var globalShortcut: GlobalShortcutSetting?
    var windowEditorFraction: Double?
    var notesPreviewEnabled: Bool?
    var markdownNotesEnabled: Bool?
    /// One of `WindowTextScale.steps`.
    var windowTextScale: Double?

    // Not in the "app" section: each has its own. Nil rather than empty.

    /// Account colors, short names and icons, keyed by account ID.
    var accounts: [String: AccountAppearance]?
    var views: [SavedView]?

    private enum CodingKeys: String, CodingKey {
        case primarySortOrder, secondarySortOrder, menuBarCounter, sideBySideLists, primaryListId, secondaryListId
        case dueDateNotifications, reduceTransparency, automaticUpdateChecks, primarySortReversed
        case secondarySortReversed, windowKeepsOnTop, globalShortcut, windowEditorFraction, notesPreviewEnabled
        case markdownNotesEnabled, windowTextScale
    }

    /// As written to a file: without lists Google hasn't given an ID yet,
    /// and without the settings this platform doesn't have.
    var forTransfer: AppSettings {
        var settings = self
        #if os(iOS)
        // Their values here are only defaults, and would reset a Mac's.
        settings.secondarySortOrder = nil
        settings.menuBarCounter = nil
        settings.sideBySideLists = nil
        settings.secondaryListId = nil
        settings.reduceTransparency = nil
        settings.automaticUpdateChecks = nil
        settings.secondarySortReversed = nil
        settings.windowKeepsOnTop = nil
        settings.globalShortcut = nil
        settings.windowEditorFraction = nil
        settings.windowTextScale = nil
        #endif
        if let id = settings.primaryListId, PendingEditQueue.isTemporaryID(id) { settings.primaryListId = nil }
        if let id = settings.secondaryListId, PendingEditQueue.isTemporaryID(id) { settings.secondaryListId = nil }
        settings.views = settings.views?.map(\.forTransfer)
        if settings.views?.isEmpty == true { settings.views = nil }
        if settings.accounts?.isEmpty == true { settings.accounts = nil }
        return settings
    }
}

extension SavedView {
    /// Two copies of a view that show the same thing are equal in this form.
    var forTransfer: SavedView {
        var view = self
        view.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        view.searchText = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        view.members = members.compactMap { member in
            var member = member
            member.listIDs = member.includesAllLists ? [] : member.listIDs.filter { !PendingEditQueue.isTemporaryID($0) }
            return member.includesAllLists || !member.listIDs.isEmpty ? member : nil
        }
        if let id = defaultListID, PendingEditQueue.isTemporaryID(id) { view.defaultListID = nil }
        return view
    }

    /// With the lists of `current` that still wait for a Google ID, which an
    /// import can't name.
    func keepingListsWithoutID(of current: SavedView) -> SavedView {
        var view = self
        for member in current.members where !member.includesAllLists {
            let waiting = member.listIDs.filter(PendingEditQueue.isTemporaryID)
            guard !waiting.isEmpty else { continue }
            if let index = view.members.firstIndex(where: { $0.accountID == member.accountID }) {
                if !view.members[index].includesAllLists { view.members[index].listIDs += waiting }
            } else {
                view.members.append(
                    SavedViewAccountMember(accountID: member.accountID, includesAllLists: false, listIDs: waiting)
                )
            }
        }
        if view.defaultListID == nil, let id = current.defaultListID, PendingEditQueue.isTemporaryID(id) {
            view.defaultListID = id
        }
        return view
    }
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
    var accounts: [String: AccountAppearance]?
    var views: [SavedView]?
}

/// Why a text cannot be imported at all. Nothing is applied in these cases.
enum SettingsTransferError: Error, Equatable, Sendable {
    case invalidJSON
    case wrongFormat
    case invalidVersion

    var message: String {
        switch self {
        case .invalidJSON:
            "This is not TaskMenu settings, or it is not valid JSON."
        case .wrongFormat:
            "This is not a TaskMenu settings file (\"format\" must be \"\(SettingsTransfer.formatName)\")."
        case .invalidVersion:
            "This settings file has no valid version."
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
    /// Accounts and views are added or changed, never removed.
    func applyAppSettings(_ settings: AppSettings)
    /// List titles and account names, for the text and the preview.
    var settingsNames: SettingsNames { get }
    /// False in the demo, which would hide that real ones get replaced.
    var takesAccountsAndViews: Bool { get }
}

extension SettingsTransferStore {
    var settingsNames: SettingsNames { SettingsNames() }
    var takesAccountsAndViews: Bool { true }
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
            notesPreviewEnabled: userDefaults.object(forKey: Keys.notesPreviewEnabledKey) as? Bool ?? true,
            markdownNotesEnabled: userDefaults.object(forKey: Keys.markdownNotesEnabledKey) as? Bool ?? true,
            windowTextScale: WindowTextScale.snapped(
                userDefaults.object(forKey: Keys.windowTextScaleKey) as? Double ?? WindowTextScale.defaultScale
            )
        )
        let accounts = AccountAppearanceStore.load(from: userDefaults)
        settings.accounts = accounts.isEmpty ? nil : accounts
        let views = SavedViewStore.load(from: userDefaults)
        settings.views = views.isEmpty ? nil : views
        #if DIRECT_DOWNLOAD_BUILD || os(Linux)
        settings.automaticUpdateChecks = userDefaults.object(
            forKey: Keys.sparkleAutomaticChecksKey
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
        if let value = settings.markdownNotesEnabled {
            userDefaults.set(value, forKey: Keys.markdownNotesEnabledKey)
        }
        if let value = settings.windowTextScale {
            userDefaults.set(value, forKey: Keys.windowTextScaleKey)
        }
        if let value = settings.accounts {
            let accounts = AccountAppearanceStore.load(from: userDefaults).merging(value) { $1 }
            AccountAppearanceStore.save(accounts, to: userDefaults)
        }
        if let value = settings.views {
            var views = SavedViewStore.load(from: userDefaults)
            for view in value {
                if let index = views.firstIndex(where: { $0.id == view.id }) {
                    views[index] = view
                } else {
                    views.append(view)
                }
            }
            SavedViewStore.save(views, to: userDefaults)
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
        #if DIRECT_DOWNLOAD_BUILD || os(Linux)
        if let value = settings.automaticUpdateChecks {
            userDefaults.set(value, forKey: Keys.sparkleAutomaticChecksKey)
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
        let settings = settings.forTransfer
        let document = SettingsDocument(
            format: formatName,
            version: currentVersion,
            exportedAt: ISO8601DateFormatter().string(from: now),
            app: settings,
            accounts: settings.accounts,
            views: settings.views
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

    /// Reads settings text (`SettingsText`) or JSON. `current` fills in what
    /// a view or account in the text leaves out.
    static func parse(
        _ text: String,
        current: AppSettings = AppSettings(),
        names: SettingsNames = SettingsNames()
    ) throws -> SettingsImport {
        SettingsText.looksLikeText(text)
            ? try SettingsText.parse(text, current: current, names: names)
            : try parseJSON(text)
    }

    static func newerVersionNote(_ version: Int) -> String {
        "version \(version) is newer than this app understands (\(currentVersion)); "
            + "only known settings are imported"
    }

    /// Parses and validates JSON. Throws (and nothing may be applied) for
    /// invalid JSON, a wrong or missing "format", or a missing or invalid
    /// "version". Everything else that is not understood ends up in
    /// `skipped`.
    private static func parseJSON(_ text: String) throws -> SettingsImport {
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
            skipped.append(newerVersionNote(version))
        }

        let knownTopLevelKeys: Set<String> = ["format", "version", "exportedAt", "app", "accounts", "views"]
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
        if let section = root["accounts"] {
            app.accounts = parseAccounts(section, skipped: &skipped)
        }
        if let section = root["views"] {
            app.views = parseViews(section, skipped: &skipped)
        }
        return SettingsImport(version: version, app: app, skipped: skipped)
    }

    /// The settings that differ from `current`, as display lines, plus the
    /// skipped parts of the file.
    static func preview(
        _ imported: SettingsImport,
        current: AppSettings,
        names: SettingsNames = SettingsNames()
    ) -> SettingsImportPreview {
        var changes: [SettingChange] = []
        var toApply = AppSettings()

        func compare<Value: Equatable>(
            _ keyPath: WritableKeyPath<AppSettings, Value?>,
            _ name: String,
            _ display: (Value) -> String,
            isSame: (Value, Value) -> Bool = { $0 == $1 }
        ) {
            guard let new = imported.app[keyPath: keyPath] else { return }
            if let old = current[keyPath: keyPath], isSame(old, new) { return }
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
        compare(\.dueDateNotifications, "Scheduled task notifications", onOff)
        compare(\.reduceTransparency, "Reduce transparency", onOff)
        compare(\.automaticUpdateChecks, "Automatically check for updates", onOff)
        compare(\.primarySortReversed, "Reverse order", onOff)
        compare(\.secondarySortReversed, "Second list reverse order", onOff)
        compare(\.markdownNotesEnabled, "Format notes as Markdown", onOff)
        compare(\.notesPreviewEnabled, "Notes in the task list", onOff)
        compare(\.windowKeepsOnTop, "Keep on Top", onOff)
        compare(\.windowTextScale, "Text size", WindowTextScale.percentLabel)
        let percent: (Double) -> String = { "\(Int(($0 * 100).rounded()))%" }
        // The text holds whole percents, and a drag any fraction.
        compare(\.windowEditorFraction, "Editor width", percent) { percent($0) == percent($1) }
        compare(\.globalShortcut, "Window shortcut") { setting in
            if case let .shortcut(shortcut) = setting { shortcut.displayString } else { "None" }
        }

        for (id, look) in (imported.app.accounts ?? [:]).sorted(by: { $0.key < $1.key }) {
            let old = current.accounts?[id]
            guard look != old else { continue }
            toApply.accounts = (toApply.accounts ?? [:]).merging([id: look]) { $1 }
            changes.append(SettingChange(
                setting: "Account \(old?.shortName ?? names.accountNames[id] ?? look.shortName ?? id)",
                oldValue: old.map { describe($0, against: look) } ?? "not set",
                newValue: describe(look, against: old)
            ))
        }
        for view in imported.app.views ?? [] {
            let new = view.forTransfer
            let currentView = current.views?.first { $0.id == view.id }
            let old = currentView?.forTransfer
            guard new != old else { continue }
            toApply.views = (toApply.views ?? []) + [currentView.map(new.keepingListsWithoutID) ?? new]
            changes.append(SettingChange(
                setting: "View \(old?.name ?? new.name)",
                oldValue: old.map { describe($0, against: new) } ?? "not set",
                newValue: describe(new, against: old)
            ))
        }

        return SettingsImportPreview(changes: changes, skipped: imported.skipped, settingsToApply: toApply)
    }

    @MainActor
    static func preview(_ text: String, against store: any SettingsTransferStore) throws -> SettingsImportPreview {
        let current = store.currentAppSettings
        let names = store.settingsNames
        var imported = try parse(text, current: current, names: names)
        if !store.takesAccountsAndViews, imported.app.accounts != nil || imported.app.views != nil {
            imported.app.accounts = nil
            imported.app.views = nil
            imported.skipped.append("accounts and views (not in the demo)")
        }
        return preview(imported, current: current, names: names)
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
            if let note = unavailableNote(key) {
                skipped.append("app.\(key) (\(note))")
                continue
            }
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
                app.primaryListId = identifier(value)
                isValid = app.primaryListId != nil
            case "secondaryListId":
                app.secondaryListId = identifier(value)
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
                app.windowEditorFraction = number(value).flatMap(editorFraction)
                isValid = app.windowEditorFraction != nil
            case "markdownNotesEnabled":
                app.markdownNotesEnabled = boolean(value)
                isValid = app.markdownNotesEnabled != nil
            case "windowTextScale":
                app.windowTextScale = number(value).flatMap(textScale)
                isValid = app.windowTextScale != nil
            case "globalShortcut":
                app.globalShortcut = shortcutSetting(value)
                isValid = app.globalShortcut != nil
            case "automaticUpdateChecks":
                app.automaticUpdateChecks = boolean(value)
                isValid = app.automaticUpdateChecks != nil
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

    /// Why this build can't use the setting with that JSON key; nil when it can.
    static func unavailableNote(_ key: String) -> String? {
        #if os(iOS)
        let macOnly: Set<String> = [
            "secondarySortOrder", "menuBarCounter", "sideBySideLists", "secondaryListId", "reduceTransparency",
            "automaticUpdateChecks", "secondarySortReversed", "windowKeepsOnTop", "globalShortcut",
            "windowEditorFraction", "windowTextScale"
        ]
        return macOnly.contains(key) ? "only for the Mac app" : nil
        #elseif DIRECT_DOWNLOAD_BUILD || os(Linux)
        return nil
        #else
        // No updater, and no switch for it, outside the direct download.
        return key == "automaticUpdateChecks" ? "not available in this build" : nil
        #endif
    }

    private static func parseAccounts(_ section: Any, skipped: inout [String]) -> [String: AccountAppearance]? {
        guard let entries = section as? [String: Any] else {
            skipped.append("accounts (not an object)")
            return nil
        }
        var accounts: [String: AccountAppearance] = [:]
        for key in entries.keys.sorted() {
            guard let id = identifier(key), let fields = entries[key] as? [String: Any],
                  let color = (fields["colorHex"] as? String).flatMap(AccountPalette.normalized)
            else {
                skipped.append("accounts.\(key) (not a valid account)")
                continue
            }
            // An icon from a newer version shows as the default one.
            let icon = AccountIcon.resolved(fields["iconName"] as? String)
            accounts[id] = AccountAppearance(
                colorHex: color,
                shortName: (fields["shortName"] as? String).flatMap(AccountShortName.normalized),
                iconName: icon == AccountIcon.defaultName ? nil : icon
            )
        }
        return accounts.isEmpty ? nil : accounts
    }

    private static func parseViews(_ section: Any, skipped: inout [String]) -> [SavedView]? {
        guard let entries = section as? [Any] else {
            skipped.append("views (not a list)")
            return nil
        }
        var views: [SavedView] = []
        for (index, entry) in entries.enumerated() {
            guard let fields = entry as? [String: Any],
                  let data = try? JSONSerialization.data(withJSONObject: fields),
                  let view = (try? JSONDecoder().decode(SavedView.self, from: data))?.forTransfer,
                  !view.name.isEmpty, !view.members.isEmpty,
                  view.members.allSatisfy({ member in
                      member.accountID.map { identifier($0) != nil } ?? true
                          && member.listIDs.allSatisfy { identifier($0) != nil }
                  })
            else {
                skipped.append("views[\(index)] (not a valid view)")
                continue
            }
            views = views.filter { $0.id != view.id } + [view]
        }
        return views.isEmpty ? nil : views
    }

    /// What `look` shows, or only what differs from `other`.
    private static func describe(_ look: AccountAppearance, against other: AccountAppearance?) -> String {
        var parts: [String] = []
        if look.shortName != other?.shortName || other == nil, let name = look.shortName ?? other.map({ _ in "no name" }) {
            parts.append(name)
        }
        if look.colorHex != other?.colorHex { parts.append(look.colorHex) }
        if let other, look.iconName != other.iconName { parts.append(AccountIcon.resolved(look.iconName)) }
        if other == nil, let icon = look.iconName { parts.append(icon) }
        return parts.joined(separator: ", ")
    }

    /// The same for a view.
    private static func describe(_ view: SavedView, against other: SavedView?) -> String {
        var parts: [String] = []
        if let other, view.name != other.name { parts.append(view.name) }
        if view.members != other?.members {
            let accounts = view.members.filter(\.includesAllLists).count
            let lists = view.members.map(\.listIDs.count).reduce(0, +)
            if accounts > 0 { parts.append(accounts == 1 ? "all lists of 1 account" : "all lists of \(accounts) accounts") }
            if lists > 0 { parts.append(lists == 1 ? "1 list" : "\(lists) lists") }
        }
        if view.sort != other?.sort { parts.append("sorted by \(view.sort.displayName)") }
        if view.isSortReversed != (other?.isSortReversed ?? false) {
            parts.append(view.isSortReversed ? "reversed" : "not reversed")
        }
        if view.showsCompleted != (other?.showsCompleted ?? false) {
            parts.append(view.showsCompleted ? "completed shown" : "completed hidden")
        }
        if view.searchText != (other?.searchText ?? "") {
            parts.append(view.searchText.isEmpty ? "no search" : "search \u{201C}\(view.searchText)\u{201D}")
        }
        if let other, view.defaultListID != other.defaultListID {
            parts.append(view.defaultListID == nil ? "no list for new tasks" : "list for new tasks")
        }
        return parts.joined(separator: ", ")
    }

    /// The wide window's divider: the editor's share of the width.
    static func editorFraction(_ value: Double) -> Double? {
        (0.1...0.9).contains(value) ? value : nil
    }

    /// The nearest text size, for a value in their range.
    static func textScale(_ value: Double) -> Double? {
        (WindowTextScale.smallest...WindowTextScale.largest).contains(value) ? WindowTextScale.snapped(value) : nil
    }

    /// A JSON `true`/`false` only; numbers are not booleans here.
    private static func boolean(_ value: Any) -> Bool? {
        guard let number = value as? NSNumber, isJSONBoolean(number) else { return nil }
        return number.boolValue
    }

    /// null (no shortcut) or {"keyCode", "modifierFlagsRawValue", "keyLabel"}
    /// with Command, Option or Control.
    private static func shortcutSetting(_ value: Any) -> GlobalShortcutSetting? {
        if value is NSNull { return GlobalShortcutSetting.none }
        guard let fields = value as? [String: Any],
              let keyCode = integer(fields["keyCode"]),
              let flags = integer(fields["modifierFlagsRawValue"]),
              let label = fields["keyLabel"] as? String
        else { return nil }
        return shortcut(keyCode: keyCode, flags: flags, label: label)
    }

    static func shortcut(keyCode: Int, flags: Int, label: String) -> GlobalShortcutSetting? {
        guard (0...0x7F).contains(keyCode), flags >= 0, !label.isEmpty, label.count <= 8,
              label.rangeOfCharacter(from: .controlCharacters) == nil
        else { return nil }
        let shortcut = GlobalShortcut(keyCode: UInt16(keyCode), modifierFlagsRawValue: UInt(flags), keyLabel: label)
        return shortcut.hasRequiredModifier ? .shortcut(shortcut) : nil
    }

    /// A finite JSON number (not a boolean).
    private static func number(_ value: Any) -> Double? {
        guard let number = value as? NSNumber, !isJSONBoolean(number) else { return nil }
        let double = number.doubleValue
        return double.isFinite ? double : nil
    }

    /// A whole JSON number (not a boolean).
    private static func integer(_ value: Any?) -> Int? {
        guard let number = value as? NSNumber, !isJSONBoolean(number) else { return nil }
        let double = number.doubleValue
        guard double.rounded() == double, abs(double) < Double(Int32.max) else { return nil }
        return Int(double)
    }

    /// A Google list or account ID: a non-empty, reasonably short string without
    /// whitespace or control characters.
    static func identifier(_ value: Any) -> String? {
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

private func isJSONBoolean(_ number: NSNumber) -> Bool {
    #if os(Linux)
    CFGetTypeID(unsafeBitCast(number, to: CFTypeRef.self)) == CFBooleanGetTypeID()
    #else
    CFGetTypeID(number) == CFBooleanGetTypeID()
    #endif
}
