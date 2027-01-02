import Foundation

/// How one Google account looks wherever TaskMenu shows two or more: a
/// color and an optional short name. Settings only, kept in preferences and
/// keyed by the account's Google ID.
struct AccountAppearance: Codable, Sendable, Equatable {
    /// `#RRGGBB`.
    var colorHex: String
    /// Up to `AccountShortName.maxLength` characters; nil shows the email.
    var shortName: String?
    /// One of `AccountIcon.presets`; nil (and older saves) show the person.
    var iconName: String? = nil
}

/// The symbols an account can show, tinted with its color.
enum AccountIcon {
    static let presets: [String] = [
        "person", "briefcase", "house", "building.2", "graduationcap", "heart",
        "star", "cart", "airplane", "hammer", "leaf", "sparkles",
    ]
    static let defaultName = "person"

    /// A preset name, else the default.
    static func resolved(_ name: String?) -> String {
        guard let name, presets.contains(name) else { return defaultName }
        return name
    }
}

/// The colors new accounts get, chosen to stay apart from one another in
/// light and dark mode.
enum AccountPalette {
    /// Blue, orange, green, purple, pink, teal, yellow, brown.
    static let colors: [String] = [
        "#0A84FF", "#FF9F0A", "#30D158", "#BF5AF2", "#FF375F", "#40C8E0", "#FFD60A", "#AC8E68",
    ]

    /// `#RRGGBB` in capitals, with or without the `#`; nil for anything else.
    static func normalized(_ text: String) -> String? {
        let digits = text.hasPrefix("#") ? String(text.dropFirst()) : text
        guard digits.count == 6, digits.allSatisfy({ $0.isASCII && $0.isHexDigit }) else { return nil }
        return "#" + digits.uppercased()
    }

    /// The first palette color not in `used`; once all are taken, the
    /// palette starts over.
    static func nextColor(used: [String]) -> String {
        let taken = Set(used.map { $0.uppercased() })
        return colors.first { !taken.contains($0) } ?? colors[0]
    }
}

enum AccountShortName {
    static let maxLength = 12

    /// Trimmed and cut to `maxLength`; nil when empty.
    static func normalized(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return String(trimmed.prefix(maxLength)).trimmingCharacters(in: .whitespaces)
    }
}

/// The appearances in preferences, as one JSON value.
enum AccountAppearanceStore {
    static func load(from userDefaults: UserDefaults) -> [String: AccountAppearance] {
        guard let data = userDefaults.data(forKey: Constants.UserDefaults.accountAppearancesKey),
              let appearances = try? JSONDecoder().decode([String: AccountAppearance].self, from: data)
        else { return [:] }
        return appearances
    }

    static func save(_ appearances: [String: AccountAppearance], to userDefaults: UserDefaults) {
        guard let data = try? JSONEncoder().encode(appearances) else { return }
        userDefaults.set(data, forKey: Constants.UserDefaults.accountAppearancesKey)
    }
}
