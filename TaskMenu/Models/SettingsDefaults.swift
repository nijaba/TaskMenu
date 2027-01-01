import Foundation

/// What TaskMenu comes with. The views are lines of text in
/// `Resources/DefaultViews.txt`. The settings list holds only the settings and
/// views someone changed: an update brings new defaults to everyone else, and
/// leaves the changed ones alone.
enum SettingsDefaults {
    /// Raise it when a default or a view in the file changes, so that the
    /// "Defaults" task is written again.
    static let version = 1

    static let settings = AppSettings(
        menuBarCounter: .off, reduceTransparency: false, automaticUpdateChecks: true, windowKeepsOnTop: true,
        globalShortcut: .shortcut(.defaultShortcut), notesPreviewEnabled: true, markdownNotesEnabled: true,
        windowTextScale: WindowTextScale.defaultScale
    )

    static let viewsText: String = {
        #if os(Linux)
        // Built into the program, see Package.swift.
        return String(decoding: PackageResources.DefaultViews_txt, as: UTF8.self)
        #else
        guard let url = Bundle.main.url(forResource: "DefaultViews", withExtension: "txt"),
              let text = try? String(contentsOf: url, encoding: .utf8)
        else {
            assertionFailure("DefaultViews.txt is missing from the app")
            return ""
        }
        return text
        #endif
    }()

    static let views: [SavedView] = SettingsText.parsePage(
        viewsText, keys: [], current: AppSettings(), names: SettingsNames(), viewID: nil
    ).settings.views ?? []

    static func view(withID id: UUID) -> SavedView? { views.first { $0.id == id } }

    /// The default a task means that names a view but not its ID.
    static func view(named name: String) -> SavedView? {
        views.first { SettingsText.folded($0.name) == SettingsText.folded(name) }
    }

    // MARK: The "Defaults" task of the settings list

    static let taskTitle = "Defaults"

    /// Every line is a comment: it only shows people what they can change.
    /// The same in every build, or two of them would keep rewriting it.
    static let taskNotes: String = {
        let views = viewsText.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).map(String.init)
            .filter { !SettingsText.isComment($0) && SettingsSyncNotes.name(of: $0) != "id" }
            .joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        let settings = [SettingsSyncPage.allDevices, .macs].map { page in
            ([page.title] + SettingsText.lines(of: Self.settings, in: page)).joined(separator: "\n")
        }
        let text = """
            Version \(version)
            TaskMenu writes this task and ignores what it says.

            These are the views it comes with, on iPhone and iPad and in their widgets. To change one, copy its lines \
            to a new task in this list, without the #. Your view then stays as it is when TaskMenu is updated. Delete \
            that task to get the default back.

            \(views)

            These are the settings it comes with. To change one here, copy its line to a task with the name above it, \
            without the #. The settings you change in TaskMenu get there by themselves.

            \(settings.joined(separator: "\n\n"))
            """
        return text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
            .map { $0.isEmpty ? "#" : "# \($0)" }.joined(separator: "\n")
    }()

    /// The version a "Defaults" task was written by; nil for any other task,
    /// also one of that name that someone made.
    static func version(of task: TaskItem) -> Int? {
        guard SettingsText.folded(task.title) == SettingsText.folded(taskTitle),
              let first = SettingsSyncNotes.lines(of: task.notes ?? "").first
        else { return nil }
        let words = first.split(whereSeparator: \.isWhitespace)
        guard words.count == 3, words[0] == "#", words[1] == "Version" else { return nil }
        return Int(words[2])
    }
}
