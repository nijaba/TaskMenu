import Foundation

/// The Google sign-in values of `Config.xcconfig`, which the Mac app finds in
/// its Info.plist.
struct InstalledConfig: Sendable {
    static let shared = InstalledConfig(files: candidateFiles(environment: ProcessInfo.processInfo.environment))

    private let values: [String: String]

    /// The first file that exists counts.
    init(files: [URL]) {
        let text = files.lazy.compactMap { try? String(contentsOf: $0, encoding: .utf8) }.first
        values = Self.parse(text ?? "")
    }

    /// A value left as in `Config.xcconfig.example`, or empty, counts as absent.
    subscript(_ key: String) -> String? {
        guard let value = values[key], !value.isEmpty, !value.hasPrefix("$("), !value.hasPrefix("your-"),
              !value.contains("YOUR_")
        else { return nil }
        return value
    }

    var canSignIn: Bool { self["GOOGLE_CLIENT_ID"]?.hasSuffix(".apps.googleusercontent.com") == true }

    /// `TASKMENU_CONFIG`, then `~/.config/taskmenu`, then beside the
    /// installed app (`<prefix>/share/taskmenu`).
    static func candidateFiles(environment: [String: String]) -> [URL] {
        if let path = environment["TASKMENU_CONFIG"], !path.isEmpty { return [URL(fileURLWithPath: path)] }
        let home = URL(fileURLWithPath: NSHomeDirectory())
        let config = environment["XDG_CONFIG_HOME"].flatMap { $0.hasPrefix("/") ? URL(fileURLWithPath: $0) : nil }
            ?? home.appendingPathComponent(".config")
        let program = URL(fileURLWithPath: "/proc/self/exe").resolvingSymlinksInPath()
        let prefix = program.deletingLastPathComponent().deletingLastPathComponent()
        return [
            config.appendingPathComponent("taskmenu/Config.xcconfig"),
            prefix.appendingPathComponent("share/taskmenu/Config.xcconfig"),
        ]
    }

    /// `KEY = value` lines; `//` starts a comment.
    static func parse(_ text: String) -> [String: String] {
        var values: [String: String] = [:]
        for line in text.split(whereSeparator: \.isNewline) {
            let code = line.range(of: "//").map { line[..<$0.lowerBound] } ?? line
            guard let equals = code.firstIndex(of: "=") else { continue }
            let key = code[..<equals].trimmingCharacters(in: .whitespaces)
            values[key] = code[code.index(after: equals)...].trimmingCharacters(in: .whitespaces)
        }
        return values
    }
}
