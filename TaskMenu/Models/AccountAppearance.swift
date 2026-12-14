import Foundation

/// How one Google account looks wherever TaskMenu shows two or more: a
/// color and an optional short name. Settings only, kept in preferences and
/// keyed by the account's Google ID.
struct AccountAppearance: Codable, Sendable, Equatable {
    /// `#RRGGBB`.
    var colorHex: String
    /// Up to `AccountShortName.maxLength` characters; nil shows the email.
    var shortName: String?
}

/// The colors new accounts get, chosen to stay apart from one another in
/// light and dark mode.
enum AccountPalette {
    static let colors: [String] = []

    /// The first palette color not in `used`; once all are taken, the
    /// palette starts over.
    static func nextColor(used: [String]) -> String {
        ""
    }
}

enum AccountShortName {
    static let maxLength = 0

    /// Trimmed and cut to `maxLength`; nil when empty.
    static func normalized(_ text: String) -> String? {
        nil
    }
}

/// The appearances in preferences, as one JSON value.
enum AccountAppearanceStore {
    static func load(from userDefaults: UserDefaults) -> [String: AccountAppearance] {
        [:]
    }

    static func save(_ appearances: [String: AccountAppearance], to userDefaults: UserDefaults) {}
}
