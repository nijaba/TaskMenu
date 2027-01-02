import Foundation

/// Starts TaskMenu with the desktop, by the file desktops look for at login.
struct LoginItem {
    let file: URL
    let program: String

    init(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        program: String = LoginItem.program
    ) {
        file = Self.configFolder(environment).appendingPathComponent("autostart/dev.nijaba.TaskMenu.desktop")
        self.program = program
    }

    /// Where the running program is.
    static var program: String { URL(fileURLWithPath: "/proc/self/exe").resolvingSymlinksInPath().path }

    static func configFolder(_ environment: [String: String] = ProcessInfo.processInfo.environment) -> URL {
        environment["XDG_CONFIG_HOME"].flatMap { $0.hasPrefix("/") ? URL(fileURLWithPath: $0) : nil }
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".config")
    }

    var isOn: Bool { FileManager.default.fileExists(atPath: file.path) }

    func set(_ isOn: Bool) throws {
        guard isOn else {
            if self.isOn { try FileManager.default.removeItem(at: file) }
            return
        }
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try contents.write(to: file, atomically: true, encoding: .utf8)
    }

    var contents: String {
        // The escapes of the desktop entry format, for a folder with odd characters.
        var path = program
        path = path.replacingOccurrences(of: "\\", with: "\\\\\\\\")
        for character in ["\"", "`", "$"] { path = path.replacingOccurrences(of: character, with: "\\\\" + character) }
        path = path.replacingOccurrences(of: "%", with: "%%")
        return """
            [Desktop Entry]
            Type=Application
            Name=TaskMenu
            Exec="\(path)" --background
            Icon=dev.nijaba.TaskMenu
            Terminal=false

            """
    }
}
