import Foundation

// The settings as plain text, one `Name: value` per line, so they can be
// read and changed by hand, also on a phone: no quotes, no indentation, and
// capital letters and extra spaces don't matter.
//
//     TaskMenu settings
//     Version: 1
//     Exported: 2026-12-23T17:40:00Z
//
//     Keep on Top: on
//     Text size: 115%
//
//     Account: 1234567890
//     Name: Work
//
//     View: This week
//     Sort: Due date
//     List: Groceries (id abc, account 1234567890)
//
// An `Account:` or `View:` line starts a block that runs to the next one. A
// missing line leaves its setting alone, and a line that can't be read is
// skipped, with its number, without touching the others. A view's `List:`
// lines are the exception: together they are the view's lists, unless one of
// them can't be read; then the view keeps the lists it has.
//
// The names and values are a file format, also shared with synced devices
// that run older versions: "Due date" and "Due today" stay here although the
// app now says "Scheduled".

private extension SavedViewSort {
    var textName: String { self == .dueDate ? "Due date" : displayName }
}

private extension TaskSortOrder {
    var textName: String { self == .dueDate ? "Due date" : displayName }
}

private extension MenuBarCounterMode {
    var textName: String { self == .dueToday ? "Due today" : title }
}

/// Names shown beside the IDs in the text and in the import preview.
struct SettingsNames: Sendable, Equatable {
    var listTitles: [String: String] = [:]
    /// Short name or email, keyed by account ID.
    var accountNames: [String: String] = [:]
    /// The account of each known list, for a line that leaves it out.
    var listAccounts: [String: String] = [:]
}

enum SettingsText {
    // MARK: Writing

    static func export(_ settings: AppSettings, names: SettingsNames, now: Date) -> String {
        let settings = settings.forTransfer
        var blocks = [[
            SettingsTransfer.formatName,
            "Version: \(SettingsTransfer.currentVersion)",
            "Exported: \(ISO8601DateFormatter().string(from: now))"
        ]]
        blocks.append(fields.compactMap { field in
            field.write(settings, names).map { "\(field.name): \($0)" }
        })
        for (accountID, look) in (settings.accounts ?? [:]).sorted(by: { $0.key < $1.key }) {
            blocks.append([
                "Account: \(accountID)",
                "Name: \(oneLine(look.shortName ?? ""))",
                "Color: \(look.colorHex)",
                "Icon: \(AccountIcon.resolved(look.iconName))"
            ])
        }
        for view in settings.views ?? [] {
            blocks.append(lines(of: view, names: names))
        }
        return blocks.filter { !$0.isEmpty }
            .map { $0.map { $0.trimmingCharacters(in: .whitespaces) }.joined(separator: "\n") }
            .joined(separator: "\n\n")
    }

    static func lines(of view: SavedView, names: SettingsNames) -> [String] {
        var lines = [
            "View: \(oneLine(view.name))",
            "ID: \(view.id.uuidString)",
            "Sort: \(view.sort.textName)",
            "Reverse order: \(onOff(view.isSortReversed))",
            "Show completed: \(onOff(view.showsCompleted))",
            "Search: \(oneLine(view.searchText))"
        ]
        for member in view.members {
            if member.includesAllLists {
                lines.append("All lists of account: \(member.accountID ?? "none")")
            }
            for listID in member.listIDs {
                lines.append("List: \(reference(listID, accountID: member.accountID, names: names))")
            }
        }
        let defaultList = view.defaultListID.map { reference($0, accountID: nil, names: names) }
        lines.append("New tasks go to: \(defaultList ?? "")")
        return lines
    }

    /// "Groceries (id abc, account 123)"
    private static func reference(_ listID: String, accountID: String?, names: SettingsNames) -> String {
        let account = accountID.map { ", account \($0)" } ?? ""
        return "\(oneLine(names.listTitles[listID] ?? "List")) (id \(listID)\(account))"
    }

    private static func oneLine(_ text: String) -> String {
        text.components(separatedBy: .newlines).joined(separator: " ")
    }

    // MARK: Reading

    /// Whether `text` starts like settings text; anything else is read as JSON.
    static func looksLikeText(_ text: String) -> Bool {
        let heading = text.split(whereSeparator: \.isNewline).first { !folded(String($0)).isEmpty }
        // A quoted heading is a JSON string, not settings text.
        return heading?.contains("\"") == false
            && heading.map { folded(String($0)) } == folded(SettingsTransfer.formatName)
    }

    /// `current` supplies what an account's or view's block leaves out.
    static func parse(
        _ text: String,
        current: AppSettings,
        names: SettingsNames = SettingsNames()
    ) throws -> SettingsImport {
        var reader = Reader(current: current, names: names)
        // Not `components(separatedBy: .newlines)`: that counts CRLF twice.
        for (index, line) in text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).enumerated() {
            reader.read(line.trimmingCharacters(in: .whitespaces), number: index + 1)
        }
        reader.finishBlock()
        guard let version = reader.version else { throw SettingsTransferError.invalidVersion }
        var skipped = reader.skipped
        if version > SettingsTransfer.currentVersion {
            skipped.insert(SettingsTransfer.newerVersionNote(version), at: 0)
        }
        return SettingsImport(version: version, app: reader.settings, skipped: skipped)
    }

    /// Reads one task of the synced settings list: the same lines without the
    /// heading, counted from the first. Only settings whose key is in `keys`
    /// belong there. `viewID` is for a view written without its ID line.
    static func parsePage(
        _ text: String, keys: Set<String>, current: AppSettings, names: SettingsNames, viewID: UUID?
    ) -> (settings: AppSettings, skipped: [String]) {
        var reader = Reader(current: current, names: names)
        reader.hasHeader = true
        reader.pageKeys = keys
        reader.pageViewID = viewID
        for (index, line) in text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).enumerated() {
            reader.read(line.trimmingCharacters(in: .whitespaces), number: index + 1)
        }
        reader.finishBlock()
        return (reader.settings, reader.skipped)
    }

    private struct Reader {
        private enum Block {
            case settings
            case account(id: String, look: AccountAppearance)
            case view(ViewBlock)
            /// Its first line was refused, so its other lines say nothing.
            case refused
        }

        private struct ViewBlock {
            var line: Int
            var id: UUID?
            var name: String
            /// Changes in reading order, applied once the ID line is known.
            var changes: [(inout SavedView) -> Void] = []
            var members: [SavedViewAccountMember] = []
            var hasUnreadableList = false
        }

        let current: AppSettings
        let names: SettingsNames
        var settings = AppSettings()
        var version: Int?
        var skipped: [String] = []
        var hasHeader = false
        /// Set for a task of the synced settings list, which only holds these.
        var pageKeys: Set<String>?
        var pageViewID: UUID?
        private var block = Block.settings

        init(current: AppSettings, names: SettingsNames) {
            self.current = current
            self.names = names
        }

        mutating func read(_ line: String, number: Int) {
            guard !line.isEmpty else { return }
            if !hasHeader {
                hasHeader = true
                return
            }
            guard let colon = line.firstIndex(of: ":") else {
                skipped.append("line \(number): \(quoted(line)) (needs \u{201C}name: value\u{201D})")
                return
            }
            let name = String(line[..<colon]).trimmingCharacters(in: .whitespaces)
            let value = String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
            let key = folded(name)

            switch key {
            case "account":
                finishBlock()
                startAccount(unquoted(value), number: number)
                return
            case "view":
                finishBlock()
                if value.isEmpty {
                    refuse(name, value, number)
                    block = .refused
                } else {
                    block = .view(ViewBlock(line: number, name: value))
                }
                return
            default:
                break
            }

            let result: LineResult
            switch block {
            case .settings:
                result = readSetting(key, value)
            case .account(let id, var look):
                result = Self.readLook(key, value, into: &look)
                block = .account(id: id, look: look)
            case .view(var view):
                result = readView(key, value, into: &view)
                if case .invalid = result, key == "list" || key == "all lists of account" {
                    view.hasUnreadableList = true
                }
                block = .view(view)
            case .refused:
                return
            }
            switch result {
            case .read: break
            case .invalid: refuse(name, value, number)
            case .unknown: skipped.append("line \(number): \(quoted(name)) (unknown setting)")
            case .note(let note): skipped.append("line \(number): \(name) (\(note))")
            }
        }

        private mutating func refuse(_ name: String, _ value: String, _ number: Int) {
            skipped.append("line \(number): \(name) (\(quoted(value)) is not a valid value)")
        }

        private mutating func readSetting(_ key: String, _ value: String) -> LineResult {
            switch key {
            case "version":
                guard let number = Int(value), number >= 1 else { return .invalid }
                version = number
                return .read
            case "exported":
                return .read
            default:
                guard let field = SettingsText.fields.first(where: { folded($0.name) == key }) else {
                    return .unknown
                }
                if let pageKeys {
                    guard pageKeys.contains(field.key) else { return .unknown }
                    // Another device uses it; nothing is wrong with the line.
                    if SettingsTransfer.unavailableNote(field.key) != nil { return .read }
                }
                if let note = SettingsTransfer.unavailableNote(field.key) { return .note(note) }
                return field.read(value, &settings) ? .read : .invalid
            }
        }

        private mutating func startAccount(_ value: String, number: Int) {
            guard let id = SettingsTransfer.identifier(value) else {
                refuse("Account", value, number)
                block = .refused
                return
            }
            let used = (current.accounts ?? [:]).merging(settings.accounts ?? [:]) { $1 }.values.map(\.colorHex)
            block = .account(
                id: id,
                look: settings.accounts?[id] ?? current.accounts?[id] ?? AccountAppearance(colorHex: AccountPalette.nextColor(used: used))
            )
        }

        private static func readLook(_ key: String, _ value: String, into look: inout AccountAppearance) -> LineResult {
            switch key {
            case "name":
                look.shortName = AccountShortName.normalized(value)
            case "color", "colour":
                guard let color = AccountPalette.normalized(folded(value)) else { return .invalid }
                look.colorHex = color
            case "icon":
                let icon = folded(value)
                guard AccountIcon.presets.contains(icon) else { return .invalid }
                look.iconName = icon == AccountIcon.defaultName ? nil : icon
            default:
                return .unknown
            }
            return .read
        }

        private func readView(_ key: String, _ value: String, into view: inout ViewBlock) -> LineResult {
            switch key {
            case "id":
                guard let id = UUID(uuidString: unquoted(value)) else { return .invalid }
                view.id = id
            case "sort":
                guard let sort = SavedViewSort.allCases.first(where: { folded($0.textName) == folded(value) })
                else { return .invalid }
                view.changes.append { $0.sort = sort }
            case "reverse order":
                guard let isOn = boolean(value) else { return .invalid }
                view.changes.append { $0.isSortReversed = isOn }
            case "show completed":
                guard let isOn = boolean(value) else { return .invalid }
                view.changes.append { $0.showsCompleted = isOn }
            case "search":
                view.changes.append { $0.searchText = value }
            case "all lists of account":
                let value = unquoted(value)
                let isNone = folded(value) == "none"
                guard isNone || SettingsTransfer.identifier(value) != nil else { return .invalid }
                let accountID = isNone ? nil : value
                if let index = view.members.firstIndex(where: { $0.accountID == accountID }) {
                    view.members[index].includesAllLists = true
                } else {
                    view.members.append(.init(accountID: accountID, includesAllLists: true, listIDs: []))
                }
            case "list":
                guard let list = listReference(value) else { return .invalid }
                let accountID = list.accountID ?? names.listAccounts[list.id]
                if let index = view.members.firstIndex(where: { $0.accountID == accountID }) {
                    view.members[index].listIDs.append(list.id)
                } else {
                    view.members.append(
                        .init(accountID: accountID, includesAllLists: false, listIDs: [list.id])
                    )
                }
            case "new tasks go to":
                if value.isEmpty {
                    view.changes.append { $0.defaultListID = nil }
                } else {
                    guard let list = listReference(value) else { return .invalid }
                    view.changes.append { $0.defaultListID = list.id }
                }
            default:
                return .unknown
            }
            return .read
        }

        mutating func finishBlock() {
            defer { block = .settings }
            switch block {
            case .settings, .refused:
                break
            case let .account(id, look):
                settings.accounts = (settings.accounts ?? [:]).merging([id: look]) { $1 }
            case let .view(block):
                let known = (settings.views ?? []) + (current.views ?? [])
                // A block written without its ID means the view of that name.
                let blockID = block.id ?? pageViewID
                let existing = blockID.map { id in known.first { $0.id == id } }
                    ?? known.first { $0.name == block.name }
                    ?? known.first { folded($0.name) == folded(block.name) }
                guard existing != nil || !block.members.isEmpty else {
                    skipped.append("line \(block.line): View \(quoted(block.name)) (a new view needs its lists)")
                    return
                }
                var view = existing ?? SavedView(
                    id: blockID ?? UUID(), name: block.name, members: [], searchText: "",
                    showsCompleted: false, sort: .dueDate, defaultListID: nil
                )
                view.name = block.name
                for change in block.changes { change(&view) }
                if !block.members.isEmpty, existing == nil || !block.hasUnreadableList {
                    view.members = block.members
                }
                settings.views = (settings.views ?? []).filter { $0.id != view.id } + [view.forTransfer]
            }
        }
    }

    private enum LineResult {
        case read
        case invalid
        case unknown
        case note(String)
    }

    // MARK: Settings, one line each

    struct Field: Sendable {
        /// The JSON key, for the notes about settings this build lacks.
        var key: String
        var name: String
        var write: @Sendable (AppSettings, SettingsNames) -> String?
        /// False when the value can't be read.
        var read: @Sendable (String, inout AppSettings) -> Bool
    }

    static let fields: [Field] = [
        flag("notesPreviewEnabled", "Show notes in the task list", { $0.notesPreviewEnabled }) { $0.notesPreviewEnabled = $1 },
        flag("markdownNotesEnabled", "Format notes as Markdown", { $0.markdownNotesEnabled }) { $0.markdownNotesEnabled = $1 },
        flag("dueDateNotifications", "Due date notifications", { $0.dueDateNotifications }) { $0.dueDateNotifications = $1 },
        choice("primarySortOrder", "Sort order", TaskSortOrder.allCases, { $0.textName }, { $0.primarySortOrder }) { $0.primarySortOrder = $1 },
        flag("primarySortReversed", "Reverse order", { $0.primarySortReversed }) { $0.primarySortReversed = $1 },
        list("primaryListId", "Selected list", { $0.primaryListId }) { $0.primaryListId = $1 },
        choice("menuBarCounter", "Show in menu bar", MenuBarCounterMode.allCases, { $0.textName }, { $0.menuBarCounter }) { $0.menuBarCounter = $1 },
        flag("reduceTransparency", "Reduce transparency", { $0.reduceTransparency }) { $0.reduceTransparency = $1 },
        flag("windowKeepsOnTop", "Keep on Top", { $0.windowKeepsOnTop }) { $0.windowKeepsOnTop = $1 },
        percent("windowTextScale", "Text size", { $0.windowTextScale }, SettingsTransfer.textScale) { $0.windowTextScale = $1 },
        Field(
            key: "globalShortcut",
            name: "Window shortcut",
            write: { settings, _ in settings.globalShortcut.map(shortcutText) },
            read: { value, settings in
                guard let shortcut = shortcut(from: value) else { return false }
                settings.globalShortcut = shortcut
                return true
            }
        ),
        flag("automaticUpdateChecks", "Automatically check for updates", { $0.automaticUpdateChecks }) { $0.automaticUpdateChecks = $1 },
        flag("sideBySideLists", "Show two lists side by side", { $0.sideBySideLists }) { $0.sideBySideLists = $1 },
        percent("windowEditorFraction", "Editor width", { $0.windowEditorFraction }, SettingsTransfer.editorFraction) { $0.windowEditorFraction = $1 },
        choice("secondarySortOrder", "Second list sort order", TaskSortOrder.allCases, { $0.textName }, { $0.secondarySortOrder }) { $0.secondarySortOrder = $1 },
        flag("secondarySortReversed", "Second list reverse order", { $0.secondarySortReversed }) { $0.secondarySortReversed = $1 },
        list("secondaryListId", "Second list selection", { $0.secondaryListId }) { $0.secondaryListId = $1 }
    ]

    private static func flag(
        _ key: String, _ name: String,
        _ get: @escaping @Sendable (AppSettings) -> Bool?,
        set: @escaping @Sendable (inout AppSettings, Bool) -> Void
    ) -> Field {
        Field(key: key, name: name, write: { settings, _ in get(settings).map(onOff) }, read: { value, settings in
            guard let isOn = boolean(value) else { return false }
            set(&settings, isOn)
            return true
        })
    }

    private static func choice<Value: Sendable>(
        _ key: String, _ name: String, _ values: [Value],
        _ title: @escaping @Sendable (Value) -> String,
        _ get: @escaping @Sendable (AppSettings) -> Value?,
        set: @escaping @Sendable (inout AppSettings, Value) -> Void
    ) -> Field {
        Field(key: key, name: name, write: { settings, _ in get(settings).map(title) }, read: { value, settings in
            guard let match = values.first(where: { folded(title($0)) == folded(value) }) else { return false }
            set(&settings, match)
            return true
        })
    }

    private static func percent(
        _ key: String, _ name: String,
        _ get: @escaping @Sendable (AppSettings) -> Double?,
        _ valid: @escaping @Sendable (Double) -> Double?,
        set: @escaping @Sendable (inout AppSettings, Double) -> Void
    ) -> Field {
        Field(key: key, name: name, write: { settings, _ in
            get(settings).map { "\(Int(($0 * 100).rounded()))%" }
        }, read: { value, settings in
            let digits = unquoted(value).replacingOccurrences(of: "%", with: "").trimmingCharacters(in: .whitespaces)
            guard let number = Double(digits), let scale = valid(number / 100) else { return false }
            set(&settings, scale)
            return true
        })
    }

    private static func list(
        _ key: String, _ name: String,
        _ get: @escaping @Sendable (AppSettings) -> String?,
        set: @escaping @Sendable (inout AppSettings, String) -> Void
    ) -> Field {
        Field(key: key, name: name, write: { settings, names in
            get(settings).map { reference($0, accountID: nil, names: names) }
        }, read: { value, settings in
            guard let list = listReference(value) else { return false }
            set(&settings, list.id)
            return true
        })
    }

    // MARK: Values

    private static func onOff(_ isOn: Bool) -> String { isOn ? "on" : "off" }

    private static func boolean(_ value: String) -> Bool? {
        switch folded(value) {
        case "on", "yes", "true": true
        case "off", "no", "false": false
        default: nil
        }
    }

    /// Phones put curly quotes around things by themselves.
    static func unquoted(_ text: String) -> String {
        text.trimmingCharacters(in: CharacterSet(charactersIn: "\"'\u{201C}\u{201D}\u{2018}\u{2019}").union(.whitespaces))
    }

    /// Lowercased with single spaces and without surrounding quotes, straight
    /// or curly.
    static func folded(_ text: String) -> String {
        unquoted(text)
            .lowercased()
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
    }

    static func quoted(_ text: String) -> String {
        "\u{201C}\(text.count > 40 ? String(text.prefix(40)) + "…" : text)\u{201D}"
    }

    /// Reads the IDs at the end of "Groceries (id abc, account 123)"; the
    /// title is only there to be read by people.
    private static func listReference(_ value: String) -> (id: String, accountID: String?)? {
        let value = unquoted(value)
        guard value.hasSuffix(")"), let open = value.range(of: "(id ", options: [.backwards, .caseInsensitive])
        else { return nil }
        let parts = value[open.upperBound...].dropLast().components(separatedBy: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }
        guard parts.count <= 2, let id = SettingsTransfer.identifier(parts[0]) else { return nil }
        guard parts.count == 2 else { return (id, nil) }
        guard parts[1].lowercased().hasPrefix("account "),
              let accountID = SettingsTransfer.identifier(String(parts[1].dropFirst("account ".count)))
        else { return nil }
        return (id, accountID)
    }

    /// "Option Shift Command T (key 17)". The number is the physical key,
    /// which the letter alone doesn't tell on every keyboard layout.
    private static func shortcutText(_ setting: GlobalShortcutSetting) -> String {
        guard case let .shortcut(shortcut) = setting else { return "none" }
        let names = GlobalShortcut.modifierNames
            .filter { shortcut.modifierFlagsRawValue & $0.flag != 0 }
            .map(\.name)
        return (names + [shortcut.keyLabel]).joined(separator: " ") + " (key \(shortcut.keyCode))"
    }

    private static func shortcut(from value: String) -> GlobalShortcutSetting? {
        if folded(value) == "none" { return GlobalShortcutSetting.none }
        let value = unquoted(value)
        guard value.hasSuffix(")"), let open = value.range(of: "(key ", options: [.backwards, .caseInsensitive]),
              let keyCode = Int(value[open.upperBound...].dropLast().trimmingCharacters(in: .whitespaces))
        else { return nil }
        var words = value[..<open.lowerBound].split(whereSeparator: \.isWhitespace).map(String.init)
        var flags: UInt = 0
        while words.count > 1,
              let modifier = GlobalShortcut.modifierNames.first(where: { $0.name.lowercased() == words[0].lowercased() }) {
            flags |= modifier.flag
            words.removeFirst()
        }
        return SettingsTransfer.shortcut(keyCode: keyCode, flags: Int(flags), label: words.joined(separator: " "))
    }
}
