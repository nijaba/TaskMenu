import Foundation

// The synced settings as plain text, one `Name: value` per line, so they can
// be read and changed by hand in Google Tasks, also on a phone: no quotes, no
// indentation, and capital letters and extra spaces don't matter.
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
//     View: Today
//     Show: due today
//     All accounts: on
//     Sort: Due date
//
// An `Account:` or `View:` line starts a block that runs to the next one. A
// missing line leaves its setting alone, a line that starts with # is a
// remark and not read, and a line that can't be read is
// skipped, with its number, without touching the others. A view's `List:`
// lines are the exception: together they are the view's lists, unless one of
// them can't be read; then the view keeps the lists it has.
//
// The names and values are a file format, shared with devices that run other
// versions: "Due date" and "Due today" stay here although the app now says
// "Scheduled".

/// The settings that sync between devices. Nil is a setting this build
/// doesn't have, or that a change leaves alone.
struct AppSettings: Sendable, Equatable {
    var menuBarCounter: MenuBarCounterMode?
    var reduceTransparency: Bool?
    /// Only in the direct download, the one build that updates itself.
    var automaticUpdateChecks: Bool?
    var windowKeepsOnTop: Bool?
    var globalShortcut: GlobalShortcutSetting?
    var notesPreviewEnabled: Bool?
    var markdownNotesEnabled: Bool?
    /// One of `WindowTextScale.steps`.
    var windowTextScale: Double?

    // Nil rather than empty.

    /// Account colors, short names and icons, keyed by account ID.
    var accounts: [String: AccountAppearance]?
    var views: [SavedView]?

    /// As written to the list: without lists Google hasn't given an ID yet,
    /// and without the settings this platform doesn't have.
    var forTransfer: AppSettings {
        var settings = self
        #if os(iOS)
        // Their values here are only defaults, and would reset a Mac's.
        settings.menuBarCounter = nil
        settings.reduceTransparency = nil
        settings.automaticUpdateChecks = nil
        settings.windowKeepsOnTop = nil
        settings.globalShortcut = nil
        settings.windowTextScale = nil
        #endif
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

    /// With the lists of `current` that still wait for a Google ID, which the
    /// synced one can't name.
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

/// The window shortcut: one, or none when the user cleared it.
enum GlobalShortcutSetting: Sendable, Equatable {
    case none
    case shortcut(GlobalShortcut)
}

private extension SavedViewSort {
    var textName: String { self == .dueDate ? "Due date" : displayName }
}

private extension MenuBarCounterMode {
    var textName: String { self == .dueToday ? "Due today" : title }
}

private extension SavedViewFilter {
    var textName: String {
        switch self {
        case .all: "all"
        case .dueToday: "due today"
        case .scheduled: "scheduled"
        case .open: "open"
        case .completed: "completed"
        }
    }
}

/// Names shown beside the IDs in the text.
struct SettingsNames: Sendable, Equatable {
    var listTitles: [String: String] = [:]
    /// The account of each known list, for a line that leaves it out.
    var listAccounts: [String: String] = [:]
}

enum SettingsText {
    /// The name of the list that holds the settings.
    static let listTitle = "TaskMenu settings"

    // MARK: Writing

    /// The lines of one settings task.
    static func lines(of settings: AppSettings, in page: SettingsSyncPage) -> [String] {
        fields.filter { SettingsSyncPage(key: "setting/\($0.key)") == page }
            .compactMap { field in field.write(settings).map { "\(field.name): \($0)" } }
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
        // Only where they say something: most views don't need them.
        if view.show != .all { lines.append("Show: \(view.show.textName)") }
        if view.includesEveryAccount { lines.append("All accounts: on") }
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

    /// People's own remarks, and the "Defaults" task: not read.
    static func isComment(_ line: String) -> Bool {
        line.trimmingCharacters(in: .whitespaces).hasPrefix("#")
    }

    /// Reads one task of the synced settings list: one setting per line,
    /// counted from the first. Only settings whose key is in `keys`
    /// belong there. `viewID` is for a view written without its ID line.
    static func parsePage(
        _ text: String, keys: Set<String>, current: AppSettings, names: SettingsNames, viewID: UUID?
    ) -> (settings: AppSettings, skipped: [String]) {
        var reader = Reader(current: current, names: names, keys: keys, pageViewID: viewID)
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
            var includesEveryAccount = false
        }

        let current: AppSettings
        let names: SettingsNames
        let keys: Set<String>
        let pageViewID: UUID?
        var settings = AppSettings()
        var skipped: [String] = []
        private var block = Block.settings

        init(current: AppSettings, names: SettingsNames, keys: Set<String>, pageViewID: UUID?) {
            self.current = current
            self.names = names
            self.keys = keys
            self.pageViewID = pageViewID
        }

        mutating func read(_ line: String, number: Int) {
            guard !line.isEmpty, !SettingsText.isComment(line) else { return }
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
            }
        }

        private mutating func refuse(_ name: String, _ value: String, _ number: Int) {
            skipped.append("line \(number): \(name) (\(quoted(value)) is not a valid value)")
        }

        private mutating func readSetting(_ key: String, _ value: String) -> LineResult {
            guard let field = SettingsText.fields.first(where: { folded($0.name) == key }), keys.contains(field.key) else {
                return .unknown
            }
            // Another device uses it; nothing is wrong with the line.
            guard isAvailable(field.key) else { return .read }
            return field.read(value, &settings) ? .read : .invalid
        }

        private mutating func startAccount(_ value: String, number: Int) {
            guard let id = identifier(value) else {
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
            case "show":
                guard let show = SavedViewFilter.allCases.first(where: { $0.textName == folded(value) })
                else { return .invalid }
                view.changes.append { $0.show = show }
            case "all accounts":
                guard let isOn = boolean(value) else { return .invalid }
                view.includesEveryAccount = isOn
                view.changes.append { $0.includesEveryAccount = isOn }
            case "search":
                view.changes.append { $0.searchText = value }
            case "all lists of account":
                let value = unquoted(value)
                let isNone = folded(value) == "none"
                guard isNone || identifier(value) != nil else { return .invalid }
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
                guard existing != nil || !block.members.isEmpty || block.includesEveryAccount else {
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
    }

    // MARK: Settings, one line each

    struct Field: Sendable {
        var key: String
        var name: String
        var write: @Sendable (AppSettings) -> String?
        /// False when the value can't be read.
        var read: @Sendable (String, inout AppSettings) -> Bool
    }

    static let fields: [Field] = [
        flag("notesPreviewEnabled", "Show notes in the task list", { $0.notesPreviewEnabled }) { $0.notesPreviewEnabled = $1 },
        flag("markdownNotesEnabled", "Format notes as Markdown", { $0.markdownNotesEnabled }) { $0.markdownNotesEnabled = $1 },
        choice("menuBarCounter", "Show in menu bar", MenuBarCounterMode.allCases, { $0.textName }, { $0.menuBarCounter }) { $0.menuBarCounter = $1 },
        flag("reduceTransparency", "Reduce transparency", { $0.reduceTransparency }) { $0.reduceTransparency = $1 },
        flag("windowKeepsOnTop", "Keep on Top", { $0.windowKeepsOnTop }) { $0.windowKeepsOnTop = $1 },
        percent("windowTextScale", "Text size", { $0.windowTextScale }, textScale) { $0.windowTextScale = $1 },
        Field(
            key: "globalShortcut",
            name: "Window shortcut",
            write: { settings in settings.globalShortcut.map(shortcutText) },
            read: { value, settings in
                guard let shortcut = shortcut(from: value) else { return false }
                settings.globalShortcut = shortcut
                return true
            }
        ),
        flag("automaticUpdateChecks", "Automatically check for updates", { $0.automaticUpdateChecks }) { $0.automaticUpdateChecks = $1 }
    ]

    /// False for a setting that only other devices have.
    private static func isAvailable(_ key: String) -> Bool {
        #if os(iOS)
        !SettingsSyncPage.macKeys.contains(key)
        #elseif DIRECT_DOWNLOAD_BUILD
        true
        #else
        // No updater, and no switch for it, outside the direct download.
        key != "automaticUpdateChecks"
        #endif
    }

    private static func flag(
        _ key: String, _ name: String,
        _ get: @escaping @Sendable (AppSettings) -> Bool?,
        set: @escaping @Sendable (inout AppSettings, Bool) -> Void
    ) -> Field {
        Field(key: key, name: name, write: { settings in get(settings).map(onOff) }, read: { value, settings in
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
        Field(key: key, name: name, write: { settings in get(settings).map(title) }, read: { value, settings in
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
        Field(key: key, name: name, write: { settings in
            get(settings).map { "\(Int(($0 * 100).rounded()))%" }
        }, read: { value, settings in
            let digits = unquoted(value).replacingOccurrences(of: "%", with: "").trimmingCharacters(in: .whitespaces)
            guard let number = Double(digits), let scale = valid(number / 100) else { return false }
            set(&settings, scale)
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

    /// The nearest text size, for a value in their range.
    static func textScale(_ value: Double) -> Double? {
        (WindowTextScale.smallest...WindowTextScale.largest).contains(value) ? WindowTextScale.snapped(value) : nil
    }

    /// Reads the IDs at the end of "Groceries (id abc, account 123)"; the
    /// title is only there to be read by people.
    private static func listReference(_ value: String) -> (id: String, accountID: String?)? {
        let value = unquoted(value)
        guard value.hasSuffix(")"), let open = value.range(of: "(id ", options: [.backwards, .caseInsensitive])
        else { return nil }
        let parts = value[open.upperBound...].dropLast().components(separatedBy: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }
        guard parts.count <= 2, let id = identifier(parts[0]) else { return nil }
        guard parts.count == 2 else { return (id, nil) }
        guard parts[1].lowercased().hasPrefix("account "),
              let accountID = identifier(String(parts[1].dropFirst("account ".count)))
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
        return shortcut(keyCode: keyCode, flags: Int(flags), label: words.joined(separator: " "))
    }

    static func shortcut(keyCode: Int, flags: Int, label: String) -> GlobalShortcutSetting? {
        guard (0...0x7F).contains(keyCode), flags >= 0, !label.isEmpty, label.count <= 8,
              label.rangeOfCharacter(from: .controlCharacters) == nil
        else { return nil }
        let shortcut = GlobalShortcut(keyCode: UInt16(keyCode), modifierFlagsRawValue: UInt(flags), keyLabel: label)
        return shortcut.hasRequiredModifier ? .shortcut(shortcut) : nil
    }
}
