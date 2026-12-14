import Foundation

// STUB: API only, so the tests compile and fail. Implemented in the next commit.

struct AppSettings: Codable, Sendable, Equatable {
    var primarySortOrder: TaskSortOrder?
    var secondarySortOrder: TaskSortOrder?
    var menuBarCounter: MenuBarCounterMode?
    var sideBySideLists: Bool?
    var primaryListId: String?
    var secondaryListId: String?
    var dueDateNotifications: Bool?
    var reduceTransparency: Bool?
    var automaticUpdateChecks: Bool?
}

struct SettingsDocument: Codable, Sendable, Equatable {
    var format: String
    var version: Int
    var exportedAt: String
    var app: AppSettings?
}

enum SettingsTransferError: Error, Equatable, Sendable {
    case invalidJSON
    case wrongFormat
    case invalidVersion

    var message: String { "" }
}

struct SettingsImport: Sendable, Equatable {
    var version: Int
    var app: AppSettings
    var skipped: [String]
}

struct SettingChange: Sendable, Equatable {
    var setting: String
    var oldValue: String
    var newValue: String
}

struct SettingsImportPreview: Sendable, Equatable {
    var changes: [SettingChange]
    var skipped: [String]
    var settingsToApply: AppSettings
    var text: String { "" }
}

@MainActor
protocol SettingsTransferStore: AnyObject {
    var currentAppSettings: AppSettings { get }
    func applyAppSettings(_ settings: AppSettings)
}

@MainActor
final class UserDefaultsSettingsStore: SettingsTransferStore {
    private let userDefaults: UserDefaults

    init(userDefaults: UserDefaults) {
        self.userDefaults = userDefaults
    }

    var currentAppSettings: AppSettings { AppSettings() }
    func applyAppSettings(_ settings: AppSettings) {}
}

enum SettingsTransfer {
    static let formatName = "TaskMenu settings"
    static let currentVersion = 1

    static func exportJSON(_ settings: AppSettings, now: Date) -> String { "" }

    static func parse(_ text: String) throws -> SettingsImport {
        throw SettingsTransferError.invalidJSON
    }

    static func preview(_ imported: SettingsImport, current: AppSettings) -> SettingsImportPreview {
        SettingsImportPreview(changes: [], skipped: [], settingsToApply: AppSettings())
    }

    @MainActor
    static func preview(_ text: String, against store: any SettingsTransferStore) throws -> SettingsImportPreview {
        try preview(parse(text), current: store.currentAppSettings)
    }

    @MainActor
    @discardableResult
    static func apply(_ preview: SettingsImportPreview, to store: any SettingsTransferStore) -> Int { 0 }
}
