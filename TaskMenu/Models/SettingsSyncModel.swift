import CryptoKit
import Foundation

// What the settings sync compares and writes: the shared settings as single
// values, the tasks ("pages") of the Google Tasks list that hold them, and
// the merge of what this device last synced, what it has now and what the
// list says. Pure logic: no network and no app state; `SettingsSync` runs it.

/// Each shared setting under its key ("setting/windowKeepsOnTop",
/// "account/<ID>/color", "accounts/order", "view/<UUID>") as text two
/// devices can compare.
typealias SettingsSyncValues = [String: String]

/// One task of the settings list.
enum SettingsSyncPage: Hashable, Sendable {
    case allDevices
    case macs
    case accounts
    case view(UUID)

    static let allDevicesKeys = ["notesPreviewEnabled", "markdownNotesEnabled"]
    static let macKeys = [
        "menuBarCounter", "reduceTransparency", "windowKeepsOnTop", "windowTextScale", "globalShortcut",
        "automaticUpdateChecks"
    ]

    /// The page holding the value with that key.
    init?(key: String) {
        let parts = key.split(separator: "/", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { return nil }
        switch parts[0] {
        case "setting" where Self.allDevicesKeys.contains(parts[1]): self = .allDevices
        case "setting" where Self.macKeys.contains(parts[1]): self = .macs
        case "account": self = .accounts
        case "accounts" where key == SettingsSyncAccountOrder.key: self = .accounts
        case "view":
            guard let id = UUID(uuidString: parts[1]) else { return nil }
            self = .view(id)
        default: return nil
        }
    }

    /// Stable name, for what this device remembers about the page.
    var id: String {
        switch self {
        case .allDevices: "all"
        case .macs: "macs"
        case .accounts: "accounts"
        case .view(let id): "view/\(id.uuidString)"
        }
    }

    /// The task's title; a view's is `View: <name>`.
    var title: String {
        switch self {
        case .allDevices: "Settings for all devices"
        case .macs: "Settings for Macs"
        case .accounts: "Accounts"
        case .view: "View"
        }
    }

    /// Pages are written in this order; Google puts a new task on top.
    var order: Int {
        switch self {
        case .view: 0
        case .accounts: 1
        case .macs: 2
        case .allDevices: 3
        }
    }

    /// Of its settings, folded.
    fileprivate var lineNames: Set<String> {
        Set(SettingsText.fields.filter { settingKeys.contains($0.key) }.map { SettingsText.folded($0.name) })
    }

    fileprivate var settingKeys: [String] {
        switch self {
        case .allDevices: Self.allDevicesKeys
        case .macs: Self.macKeys
        case .accounts, .view: []
        }
    }
}

/// The order of the accounts, which every device shares. A device may lack
/// some of them: those keep their place in the shared order.
enum SettingsSyncAccountOrder {
    static let key = "accounts/order"
    /// Its line in the Accounts task, before the first account.
    static let lineName = "Account order"

    static func value(_ accountIDs: [String]) -> String {
        accountIDs.joined(separator: ", ")
    }

    /// The IDs in a value or a line written by hand, each once. Nil when one
    /// of them can't be an ID.
    static func accountIDs(in value: String) -> [String]? {
        var accountIDs: [String] = []
        for part in value.split(separator: ",") {
            let text = SettingsText.unquoted(String(part))
            if text.isEmpty { continue }
            guard let id = SettingsText.identifier(text) else { return nil }
            if !accountIDs.contains(id) { accountIDs.append(id) }
        }
        return accountIDs.isEmpty ? nil : accountIDs
    }

    /// What this device says: `here`, its own accounts, in the order last
    /// synced. Nil when there is nothing to say yet.
    static func local(_ here: [String], base: String?) -> String? {
        guard let base = base.flatMap(accountIDs(in:)) else { return here.count > 1 ? value(here) : nil }
        return value(placing(here, in: base))
    }

    /// `order` with the accounts of `here` in the order they have there. An
    /// account only `here` has goes after the one it follows there, or last.
    static func placing(_ here: [String], in order: [String]) -> [String] {
        var known = here.filter(order.contains)[...]
        let placed = order.map { here.contains($0) ? known.removeFirst() : $0 }
        return adding(here, to: placed)
    }

    private static func adding(_ here: [String], to order: [String]) -> [String] {
        var order = order
        for (index, id) in here.enumerated() where !order.contains(id) {
            if !here[index...].contains(where: order.contains) {
                order.append(id)
            } else if index > 0, let previous = order.firstIndex(of: here[index - 1]) {
                order.insert(id, at: previous + 1)
            } else {
                order.insert(id, at: order.firstIndex(where: here.contains) ?? order.endIndex)
            }
        }
        return order
    }

    /// What both sides should have. The list's order counts unless the
    /// accounts were moved here since the last sync; an account that was
    /// only added here is no move.
    static func merged(base: String?, mine: String?, theirs: String?) -> String? {
        guard let shared = theirs.flatMap(accountIDs(in:)) else { return mine ?? base }
        guard let here = mine.flatMap(accountIDs(in:)) else { return theirs }
        if let old = base.flatMap(accountIDs(in:)), here.filter(old.contains) != old {
            return value(placing(here, in: shared))
        }
        return value(adding(here, to: shared))
    }
}

extension SettingsText {
    // MARK: Settings as single values

    /// The shared part of `settings`. A setting this build doesn't have is
    /// left out, which leaves other devices' value alone.
    static func syncValues(of settings: AppSettings, includingMacs: Bool) -> SettingsSyncValues {
        let settings = settings.forTransfer
        var values = SettingsSyncValues()
        let keys = SettingsSyncPage.allDevicesKeys + (includingMacs ? SettingsSyncPage.macKeys : [])
        for field in fields where keys.contains(field.key) {
            values["setting/\(field.key)"] = field.write(settings)
        }
        for (id, look) in settings.accounts ?? [:] {
            values["account/\(id)/name"] = look.shortName ?? ""
            values["account/\(id)/color"] = look.colorHex
            values["account/\(id)/icon"] = AccountIcon.resolved(look.iconName)
        }
        for view in settings.views ?? [] {
            values["view/\(view.id.uuidString)"] = encoded(view)
        }
        return values
    }

    static func settings(from values: SettingsSyncValues) -> AppSettings {
        var settings = AppSettings()
        var accounts: [String: AccountAppearance] = [:]
        for (key, value) in values.sorted(by: { $0.key < $1.key }) {
            switch SettingsSyncPage(key: key) {
            case .allDevices, .macs:
                _ = fields.first { "setting/\($0.key)" == key }?.read(value, &settings)
            case .accounts:
                guard key != SettingsSyncAccountOrder.key else { continue }
                let id = accountID(ofKey: key)
                guard accounts[id] == nil, let color = values["account/\(id)/color"] else { continue }
                let icon = values["account/\(id)/icon"]
                accounts[id] = AccountAppearance(
                    colorHex: color,
                    shortName: values["account/\(id)/name"].flatMap(AccountShortName.normalized),
                    iconName: icon == AccountIcon.defaultName ? nil : icon
                )
            case .view:
                if let view = view(from: value) { settings.views = (settings.views ?? []) + [view] }
            case nil:
                break
            }
        }
        settings.accounts = accounts.isEmpty ? nil : accounts
        return settings
    }

    static func view(from value: String) -> SavedView? {
        try? JSONDecoder().decode(SavedView.self, from: Data(value.utf8))
    }

    static func encoded(_ view: SavedView) -> String? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return (try? encoder.encode(view)).map { String(decoding: $0, as: UTF8.self) }
    }

    /// The ID in "account/<ID>/name"; IDs may hold a slash themselves.
    fileprivate static func accountID(ofKey key: String) -> String {
        let withoutField = key.lastIndex(of: "/").map { key[..<$0] } ?? key[...]
        return String(withoutField.dropFirst("account/".count))
    }
}

/// The settings list as read from Google.
struct SettingsSyncRemote {
    /// Only what could be read: a missing or mistyped line has no value.
    var values = SettingsSyncValues()
    var pages: [SettingsSyncPage: TaskItem] = [:]
    /// Tasks that repeat another one's page, as two devices that start
    /// together make them; the lowest task ID counts on every device.
    var repeated: [(page: SettingsSyncPage, task: TaskItem, isSame: Bool)] = []
    /// View pages without a readable `ID:` line; it is added.
    var pagesWithoutID: Set<SettingsSyncPage> = []
    /// Settings whose line is there but can't be read.
    var unreadable: Set<String> = []
    /// Lines nobody could read, for Settings.
    var mistakes: [String] = []

    /// `lastGood` supplies what a view's or account's lines leave out.
    init(
        tasks: [TaskItem],
        pageTaskIDs: [String: String],
        lastGood: SettingsSyncValues,
        names: SettingsNames,
        includingMacs: Bool
    ) {
        var current = SettingsText.settings(from: lastGood)
        // What a changed default view leaves out is as TaskMenu comes with it.
        let known = Set((current.views ?? []).map(\.id))
        current.views = (current.views ?? []) + SettingsDefaults.views.filter { !known.contains($0.id) }
        for task in tasks.sorted(by: { $0.id < $1.id }) {
            let notes = task.notes ?? ""
            guard let (page, hasID) = Self.page(of: task, notes: notes, pageTaskIDs: pageTaskIDs),
                  page != .macs || includingMacs
            else { continue }
            let (read, skipped) = Self.read(notes, page: page, current: current, names: names, lastGood: lastGood)
            if !hasID, !pageTaskIDs.values.contains(task.id), read.isEmpty || !SettingsSyncNotes.isViewByHand(notes) {
                // Not a view after all, or not yet: only named, never written to.
                mistakes += skipped.map { "\(Self.title(of: task)), \($0)" }
                continue
            }
            if pages[page] != nil {
                let isSame = read.allSatisfy { values[$0.key] == $0.value }
                repeated.append((page, task, isSame))
                if case .view = page, !isSame {
                    mistakes.append("\(Self.title(of: task)): same ID as another view (remove its ID line to keep both)")
                }
                continue
            }
            pages[page] = task
            values.merge(read) { $1 }
            if !hasID { pagesWithoutID.insert(page) }
            let lineNames = Set(SettingsSyncNotes.lines(of: notes).compactMap(SettingsSyncNotes.name(of:)))
            for field in SettingsText.fields where page.settingKeys.contains(field.key) {
                let key = "setting/\(field.key)"
                if read[key] == nil, lineNames.contains(SettingsText.folded(field.name)) { unreadable.insert(key) }
            }
            mistakes += skipped.map { "\(Self.title(of: task)), \($0)" }
        }
    }

    private static func title(of task: TaskItem) -> String {
        SettingsText.quoted(task.title)
    }

    /// What a task holds: a view if its notes say so, else the settings its
    /// title names. Nil for a task someone else put in the list, which is left
    /// alone; that a line of it looks like a setting says nothing. A task this
    /// device knows counts as long as something of a page is left in it.
    private static func page(
        of task: TaskItem, notes: String, pageTaskIDs: [String: String]
    ) -> (SettingsSyncPage, hasID: Bool)? {
        let lines = SettingsSyncNotes.lines(of: notes)
        let lineNames = Set(lines.compactMap(SettingsSyncNotes.name(of:)))
        let known = pageTaskIDs.first { $0.value == task.id }?.key
        var knownView = known.flatMap(SettingsSyncPage.init(key:))
        if SettingsSyncNotes.viewLines.isDisjoint(with: lineNames), SettingsSyncNotes.name(of: task.title) != "view" {
            knownView = nil
        }
        if knownView != nil || lineNames.contains("view") {
            let id = lines.first { SettingsSyncNotes.name(of: $0) == "id" }
                .flatMap { UUID(uuidString: SettingsText.unquoted(SettingsSyncNotes.value(of: $0))) }
            if let id { return (.view(id), true) }
            let name = lines.first { SettingsSyncNotes.name(of: $0) == "view" }.map(SettingsSyncNotes.value(of:))
            if knownView == nil, let name, let view = SettingsDefaults.view(named: name) { return (.view(view.id), false) }
            return (knownView ?? .view(stableID(for: task.id)), false)
        }
        if SettingsSyncNotes.isAccounts(task, isKnown: known == SettingsSyncPage.accounts.id) { return (.accounts, true) }
        let pages: [SettingsSyncPage] = [.allDevices, .macs]
        if let page = pages.first(where: { $0.id == known }), !page.lineNames.isDisjoint(with: lineNames) { return (page, true) }
        return pages.first { SettingsText.folded($0.title) == SettingsText.folded(task.title) }.map { ($0, true) }
    }

    /// The same on every device, so two that see a new view written by hand
    /// at the same time don't make it two views.
    private static func stableID(for taskID: String) -> UUID {
        let hash = Array(SHA256.hash(data: Data(taskID.utf8)))
        return UUID(uuid: (
            hash[0], hash[1], hash[2], hash[3], hash[4], hash[5], hash[6], hash[7],
            hash[8], hash[9], hash[10], hash[11], hash[12], hash[13], hash[14], hash[15]
        ))
    }

    private static func read(
        _ notes: String, page: SettingsSyncPage, current: AppSettings, names: SettingsNames, lastGood: SettingsSyncValues
    ) -> (SettingsSyncValues, skipped: [String]) {
        var viewID: UUID?
        if case .view(let id) = page { viewID = id }
        var notes = notes
        var order: String?
        var orderMistake: String?
        if page == .accounts { (notes, order, orderMistake) = takingAccountOrder(from: notes) }
        var (settings, skipped) = SettingsText.parsePage(
            notes, keys: Set(page.settingKeys), current: current, names: names, viewID: viewID
        )
        guard let viewID else {
            settings.views = nil
            if page != .accounts { settings.accounts = nil }
            var values = SettingsText.syncValues(of: settings, includingMacs: true)
            values[SettingsSyncAccountOrder.key] = order
            return (values, (orderMistake.map { [$0] } ?? []) + skipped)
        }
        let key = "view/\(viewID.uuidString)"
        if (settings.views ?? []).count > 1 { skipped.append("only one view per task is read") }
        let value = SettingsText.syncValues(of: AppSettings(views: settings.views), includingMacs: false)[key]
        guard let value = value ?? lastGood[key] else { return ([:], skipped) }
        if settings.views == nil, !SettingsSyncNotes.lines(of: notes).contains(where: { SettingsSyncNotes.name(of: $0) == "view" }) {
            skipped = ["its \u{201C}View: name\u{201D} line is missing"]
        }
        return ([key: value], skipped)
    }

    /// The Accounts task without its order line, which isn't part of any
    /// account wherever it stands. The other lines keep their numbers.
    private static func takingAccountOrder(from notes: String) -> (notes: String, order: String?, mistake: String?) {
        var lines = SettingsSyncNotes.lines(of: notes)
        guard let index = SettingsSyncNotes.accountOrderLine(in: lines) else { return (notes, nil, nil) }
        let text = SettingsSyncNotes.value(of: lines[index])
        for other in lines.indices where SettingsSyncNotes.isAccountOrder(lines[other]) { lines[other] = "" }
        let order = SettingsSyncAccountOrder.accountIDs(in: text).map(SettingsSyncAccountOrder.value)
        let mistake = "line \(index + 1): \(SettingsSyncAccountOrder.lineName) (\(SettingsText.quoted(text)) is not a valid value)"
        return (lines.joined(separator: "\n"), order, order == nil ? mistake : nil)
    }
}

/// What to change here and in Google so both hold the same.
struct SettingsSyncMerge {
    /// Values this device takes from the list.
    var toApply = SettingsSyncValues()
    var viewsToDelete: [UUID] = []
    /// Values the list takes from this device.
    var toWrite = SettingsSyncValues()
    /// Views deleted here, whose tasks go.
    var pagesToDelete: [SettingsSyncPage] = []
    /// Values both already hold, or will once `toApply` is applied.
    var settled = SettingsSyncValues()
    /// Views gone on both sides.
    var forgotten: [String] = []

    /// - `base`: what this device last synced; empty when it joins, and the
    ///   list then wins where both have a value.
    /// - `refused`: values this device kept although the list says otherwise
    ///   (a shortcut another app holds); not changes made here.
    /// - `local`: without the settings nobody has set here.
    /// - `available`: every setting this build has.
    init(
        base: SettingsSyncValues, local: SettingsSyncValues, remote: SettingsSyncRemote, refused: SettingsSyncValues,
        available: Set<String>
    ) {
        for key in Set(base.keys).union(local.keys).union(remote.values.keys) {
            guard let page = SettingsSyncPage(key: key) else { continue }
            let old = base[key], mine = local[key], theirs = remote.values[key]
            let isKept = mine != nil && refused[key] == mine
            let changedHere = mine != old && !isKept
            let merged: String?

            if case .view(let id) = page {
                let hasPage = remote.pages[page] != nil
                if old == nil {
                    merged = theirs ?? mine
                } else if mine == nil {
                    // Deleted here, unless it was changed elsewhere since.
                    merged = theirs == old ? nil : theirs
                } else if !hasPage {
                    // Deleted elsewhere, unless it was changed here since.
                    merged = changedHere ? mine : nil
                } else {
                    merged = !changedHere ? theirs : theirs == old ? mine : Self.bothChanges(old, mine, theirs)
                }
                guard let merged else {
                    if mine != nil { viewsToDelete.append(id) }
                    if hasPage { pagesToDelete.append(page) } else { forgotten.append(key) }
                    continue
                }
                if merged != mine { toApply[key] = merged }
                if merged != theirs { toWrite[key] = merged } else { settled[key] = merged }
                continue
            }

            // An account's look is kept for when the account is added here;
            // any other value this build lacks is not its business.
            guard page == .accounts || available.contains(key) else { continue }
            if key == SettingsSyncAccountOrder.key {
                merged = isKept
                    ? theirs ?? old
                    : SettingsSyncAccountOrder.merged(base: old, mine: mine, theirs: theirs)
            } else if old == nil || (mine == nil && page == .accounts) {
                merged = theirs ?? old ?? mine
            } else {
                merged = changedHere && mine != nil ? mine : theirs ?? old
            }
            guard let merged else { continue }
            if merged != mine, !(isKept && merged == old) { toApply[key] = merged }
            // A mistyped line, or one someone took out, stays so until its
            // setting changes here. One that was never there is a setting
            // nobody had changed, which a device that joins adds.
            let isLeftAlone = theirs == nil && remote.pages[page] != nil
                && (old == nil ? remote.unreadable.contains(key) : merged == old)
            if merged != theirs, !isLeftAlone { toWrite[key] = merged } else { settled[key] = merged }
        }
    }
}

extension SettingsSyncMerge {
    /// A view changed here and elsewhere: each part changed here, over what
    /// the list has.
    private static func bothChanges(_ old: String?, _ mine: String?, _ theirs: String?) -> String? {
        guard let old = old.flatMap(SettingsText.view(from:)), let mine = mine.flatMap(SettingsText.view(from:)),
              var merged = theirs.flatMap(SettingsText.view(from:))
        else { return mine }
        func take<Value: Equatable>(_ part: WritableKeyPath<SavedView, Value>) {
            if mine[keyPath: part] != old[keyPath: part] { merged[keyPath: part] = mine[keyPath: part] }
        }
        take(\.name)
        take(\.members)
        take(\.searchText)
        take(\.showsCompleted)
        take(\.sort)
        take(\.isSortReversed)
        take(\.defaultListID)
        take(\.show)
        take(\.includesEveryAccount)
        return SettingsText.encoded(merged)
    }
}

/// The notes of a settings task, changed line by line so that what people
/// typed around a setting stays as it is.
enum SettingsSyncNotes {
    /// Google's limit for a task's notes.
    static let maxLength = 8192

    /// A task that tells people who see the list in Google's own apps what it
    /// is and how to write in it. It holds no setting, and every version leaves
    /// it alone; an older one only if no line starts with "View:", "Account:"
    /// or a setting's name.
    static let aboutTitle = "About this list"
    static let about = """
        TaskMenu keeps your settings here so they are the same on all your devices. If you delete this list, the \
        sync turns off. Your settings and tasks stay.

        The list holds only what you changed. The task \u{201C}Defaults\u{201D} shows everything else: what TaskMenu comes with.

        TaskMenu writes this list by itself, but you can also change it by hand:
        - Each line is one setting: its name, a colon and its value, such as Text size: 115%. Capitals and extra \
        spaces don't matter.
        - A line that starts with # is a note for yourself. TaskMenu doesn't read it.
        - To get a default back, type the value that \u{201C}Defaults\u{201D} shows. Removing the line changes nothing.
        - Each view is a task of its own. Its name is what follows View: in the task's notes, such as View: This week. \
        TaskMenu doesn't read the task's title.
        - To rename a view, change that line and leave the ID line as it is. To delete a view, delete its task.
        - Names, colors, icons and the order of your accounts are in the task \u{201C}Accounts\u{201D}.
        - TaskMenu skips a line it can't read, and names it in Settings, under Sync.
        """

    /// What it said before. A list keeps the text it was made with, so add the
    /// old one here when `about` changes.
    static let earlierAbouts = ["""
        TaskMenu keeps your settings here so they are the same on all your devices. If you delete this list, the \
        sync turns off. Your settings and tasks stay.
        """, """
        TaskMenu keeps your settings here so they are the same on all your devices. If you delete this list, the \
        sync turns off. Your settings and tasks stay.

        The list holds only what you changed. The task \u{201C}Defaults\u{201D} shows everything else: what TaskMenu comes with.

        TaskMenu writes this list by itself, but you can also change it by hand:
        - Each line is one setting: its name, a colon and its value, such as Text size: 115%. Capitals and extra \
        spaces don't matter.
        - A line that starts with # is a note for yourself. TaskMenu doesn't read it.
        - To get a default back, type the value that \u{201C}Defaults\u{201D} shows. Removing the line changes nothing.
        - Each view is a task of its own. Delete the task to delete the view.
        - Names, colors, icons and the order of your accounts are in the task \u{201C}Accounts\u{201D}.
        - TaskMenu skips a line it can't read, and names it in Settings, under Sync.
        """]

    static func isAbout(_ task: TaskItem) -> Bool {
        SettingsText.folded(task.title) == SettingsText.folded(aboutTitle)
    }

    /// The notes of a settings task without the lines that only say what
    /// TaskMenu comes with: before version 1 of the "Defaults" task every
    /// setting was written, changed or not. Nil when there are none, or it is
    /// another task.
    static func droppingDefaults(from task: TaskItem, pageTaskIDs: [String: String]) -> String? {
        let pages = [SettingsSyncPage.allDevices, .macs]
        let known = pageTaskIDs.first { $0.value == task.id }?.key
        guard let page = pages.first(where: { $0.id == known })
                ?? pages.first(where: { SettingsText.folded($0.title) == SettingsText.folded(task.title) })
        else { return nil }
        var lines = lines(of: task.notes ?? "")
        let count = lines.count
        for field in SettingsText.fields where page.settingKeys.contains(field.key) {
            let isSame = { (line: String) in name(of: line) == SettingsText.folded(field.name) }
            // The last one counts. One that can't be read stays, for people to see.
            guard let line = lines.last(where: isSame) else { continue }
            var read = AppSettings()
            guard field.read(value(of: line), &read), field.write(read) == field.write(SettingsDefaults.settings) else { continue }
            lines.removeAll(where: isSame)
        }
        return lines.count == count ? nil : joined(lines)
    }

    /// Whether TaskMenu surely wrote `task`, so that it may be deleted with the
    /// list. In doubt it is someone's own: a line of free text in a settings
    /// task is enough.
    static func isSurelyTaskMenus(_ task: TaskItem) -> Bool {
        let lines = contentLines(of: task.notes ?? "")
        if SettingsDefaults.version(of: task) != nil {
            // At first every line of it was a remark.
            return lines.isEmpty || lines == contentLines(of: SettingsDefaults.taskNotes)
        }
        if isAbout(task) { return ([about] + earlierAbouts).contains(joined(Self.lines(of: task.notes ?? ""))) }
        let names = lines.map(name(of:))
        if isAccounts(task) { return names.allSatisfy { accountLines.contains($0 ?? "") } }
        // A newer version's lines are names and values too.
        guard !names.contains(nil) else { return false }
        if names.contains("view") {
            return lines.contains { name(of: $0) == "id" && UUID(uuidString: SettingsText.unquoted(value(of: $0))) != nil }
        }
        return [SettingsSyncPage.allDevices, .macs].contains { page in
            SettingsText.folded(task.title) == SettingsText.folded(page.title)
                && names.contains { page.lineNames.contains($0 ?? "") }
        }
    }

    /// The lines of the Accounts task.
    private static let accountLines: Set<String> = [
        "account", "name", "color", "colour", "icon", SettingsText.folded(SettingsSyncAccountOrder.lineName)
    ]

    /// The task with the looks and the order of the accounts, and not someone's
    /// own with an account number in it: one this device knows, or one with its
    /// title and a line only TaskMenu would write.
    static func isAccounts(_ task: TaskItem, isKnown: Bool = false) -> Bool {
        let lines = contentLines(of: task.notes ?? "")
        if isKnown { return lines.contains { accountLines.contains(name(of: $0) ?? "") } }
        guard SettingsText.folded(task.title) == SettingsText.folded(SettingsSyncPage.accounts.title) else { return false }
        return lines.contains { line in
            let value = value(of: line)
            switch name(of: line) {
            case "account": return value.count >= 15 && value.allSatisfy(\.isNumber)
            case "color", "colour": return value.wholeMatch(of: /#[0-9A-Fa-f]{6}/) != nil
            case "icon": return !value.isEmpty
            default: return isAccountOrder(line)
            }
        }
    }

    /// Whether notes without an ID are a view someone wrote: nothing but the
    /// lines of one, and more than its name.
    static func isViewByHand(_ notes: String) -> Bool {
        let lines = contentLines(of: notes)
        return lines.count > 1 && lines.allSatisfy { viewLines.contains(name(of: $0) ?? "") }
    }

    /// Without empty lines and remarks.
    private static func contentLines(of notes: String) -> [String] {
        lines(of: notes).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty && !SettingsText.isComment($0) }
    }

    static func lines(of notes: String) -> [String] {
        notes.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).map(String.init)
    }

    /// The part before the colon, folded; nil without one.
    static func name(of line: String) -> String? {
        line.firstIndex(of: ":").map { SettingsText.folded(String(line[..<$0])) }
    }

    static func value(of line: String) -> String {
        line.firstIndex(of: ":")
            .map { line[line.index(after: $0)...].trimmingCharacters(in: .whitespaces) } ?? ""
    }

    static func isAccountOrder(_ line: String) -> Bool {
        name(of: line) == SettingsText.folded(SettingsSyncAccountOrder.lineName)
    }

    /// The line with the order of the accounts that counts, the last one.
    static func accountOrderLine(in lines: [String]) -> Int? {
        lines.lastIndex(where: isAccountOrder)
    }

    /// `page`'s title and notes with `changes` in them, or nil when they
    /// don't fit a task. `read` is what the list has now.
    static func write(
        _ changes: SettingsSyncValues, to page: SettingsSyncPage, existing: TaskItem?, read: SettingsSyncValues,
        names: SettingsNames
    ) -> (title: String, notes: String)? {
        var lines = Self.lines(of: existing?.notes ?? "")
        var title = existing?.title ?? page.title
        switch page {
        case .allDevices, .macs:
            for field in SettingsText.fields {
                guard let value = changes["setting/\(field.key)"] else { continue }
                set(field.name, value, in: &lines, range: lines.indices)
            }
        case .accounts:
            if let order = changes[SettingsSyncAccountOrder.key] {
                let line = "\(SettingsSyncAccountOrder.lineName): \(order)"
                if let index = accountOrderLine(in: lines) {
                    lines[index] = line
                } else {
                    let isEmpty = lines.allSatisfy { $0.trimmingCharacters(in: .whitespaces).isEmpty }
                    lines = isEmpty ? [line] : [line, ""] + lines
                }
            }
            for key in changes.keys.filter({ $0 != SettingsSyncAccountOrder.key }).sorted(by: Self.lookOrder) {
                guard let value = changes[key], let field = key.split(separator: "/").last else { continue }
                let id = SettingsText.accountID(ofKey: key)
                if block(ofAccount: id, in: lines) == nil {
                    while lines.last?.trimmingCharacters(in: .whitespaces).isEmpty == true { lines.removeLast() }
                    lines += (lines.isEmpty ? [] : [""]) + ["Account: \(id)"]
                }
                guard let range = block(ofAccount: id, in: lines) else { continue }
                set(field.capitalized, value, in: &lines, range: range)
            }
        case .view(let id):
            guard let value = changes["view/\(id.uuidString)"], let view = SettingsText.view(from: value) else { return nil }
            title = "View: \(String(view.name.prefix(200)))"
            if let before = read["view/\(id.uuidString)"].flatMap(SettingsText.view(from:)),
               lines.contains(where: { name(of: $0) == "view" }) {
                changeLines(from: before, to: view, names: names, in: &lines)
                if length(lines) <= maxLength { break }
            }
            // Lines of a newer version stay, after the ones known here.
            let unknown = lines.filter { line in
                !line.trimmingCharacters(in: .whitespaces).isEmpty && !viewLines.contains(name(of: line) ?? "")
            }
            // List titles are only for people: long ones make room for lists.
            for limit in [40, 12, 0] {
                var short = names
                short.listTitles = names.listTitles.mapValues { limit == 0 ? "List" : String($0.prefix(limit)) }
                lines = SettingsText.lines(of: view, names: short) + unknown
                if length(lines) <= maxLength { break }
            }
        }
        guard length(lines) <= maxLength else { return nil }
        return (title, joined(lines))
    }

    /// Changes only the lines of what differs, so a mistyped line, or a
    /// newer version's value, stays until its own setting changes.
    private static func changeLines(
        from before: SavedView, to view: SavedView, names: SettingsNames, in lines: inout [String]
    ) {
        var names = names
        names.listTitles = names.listTitles.mapValues { String($0.prefix(40)) }
        let isList = { (line: String) in ["list", "all lists of account"].contains(name(of: line)) }
        let old = SettingsText.lines(of: before, names: names), new = SettingsText.lines(of: view, names: names)
        for line in new where !isList(line) && !old.contains(line) {
            set(String(line.prefix { $0 != ":" }), value(of: line), in: &lines, range: lines.indices)
        }
        // Said, not left out: a missing line changes nothing elsewhere.
        if before.show != .all, view.show == .all { set("Show", "all", in: &lines, range: lines.indices) }
        if before.includesEveryAccount, !view.includesEveryAccount {
            set("All accounts", "off", in: &lines, range: lines.indices)
        }
        guard before.members != view.members else { return }
        let start = lines.firstIndex(where: isList)
        lines.removeAll(where: isList)
        lines.insert(contentsOf: new.filter(isList), at: start ?? lines.endIndex)
    }

    /// The notes of a view written by hand, with its ID.
    static func addingID(_ id: UUID, to notes: String) -> String {
        var lines = Self.lines(of: notes)
        let viewLine = lines.firstIndex { name(of: $0) == "view" }
        if let index = lines.firstIndex(where: { name(of: $0) == "id" }) {
            lines[index] = "ID: \(id.uuidString)"
        } else {
            lines.insert("ID: \(id.uuidString)", at: viewLine.map { $0 + 1 } ?? 0)
        }
        return joined(lines)
    }

    static let viewLines: Set<String> = [
        "view", "id", "sort", "reverse order", "show completed", "search", "list", "all lists of account",
        "new tasks go to", "show", "all accounts"
    ]

    private static func joined(_ lines: [String]) -> String {
        lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func length(_ lines: [String]) -> Int { joined(lines).utf16.count }

    /// By account, then name, color, icon.
    private static func lookOrder(_ a: String, _ b: String) -> Bool {
        let fields = ["name", "color", "icon"]
        let first = SettingsText.accountID(ofKey: a), second = SettingsText.accountID(ofKey: b)
        if first != second { return first < second }
        let rank = { (key: String) in fields.firstIndex { key.hasSuffix("/" + $0) } ?? 0 }
        return rank(a) < rank(b)
    }

    /// Replaces the line that counts (the last with that name) or adds one.
    private static func set(_ name: String, _ value: String, in lines: inout [String], range: Range<Int>) {
        let line = "\(name): \(value)".trimmingCharacters(in: .whitespaces)
        let isSame = { (other: String) in
            let found = Self.name(of: other)
            return found == SettingsText.folded(name) || (name == "Color" && found == "colour")
        }
        if let index = range.last(where: { isSame(lines[$0]) }) {
            lines[index] = line
            return
        }
        let last = range.last { !lines[$0].trimmingCharacters(in: .whitespaces).isEmpty }
        lines.insert(line, at: last.map { $0 + 1 } ?? range.lowerBound)
    }

    /// The lines of an account, its `Account:` line included.
    private static func block(ofAccount id: String, in lines: [String]) -> Range<Int>? {
        guard let start = lines.lastIndex(where: { name(of: $0) == "account" && SettingsText.unquoted(value(of: $0)) == id }) else { return nil }
        let end = lines[(start + 1)...].firstIndex { name(of: $0) == "account" } ?? lines.endIndex
        return start..<end
    }
}

/// A view made on this device and a synced one it doesn't have, with the same
/// name. Neither is touched until the user chooses.
struct SettingsSyncViewClash: Hashable, Sendable {
    enum Choice: CaseIterable {
        case thisDevices, synced, both
    }

    let mineID: UUID
    let syncedID: UUID
    let name: String
    /// Both as last read; one that changes since is asked about anew.
    let mine: String
    let synced: String

    var mineKey: String { "view/\(mineID.uuidString)" }
    var syncedKey: String { "view/\(syncedID.uuidString)" }

    static func isSameName(_ first: String, _ second: String) -> Bool {
        let names = [first, second].map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        return names[0].localizedCaseInsensitiveCompare(names[1]) == .orderedSame
    }

    /// Only views that were never synced here: two of one name that both
    /// devices already show are the user's wish.
    static func find(base: SettingsSyncValues, local: SettingsSyncValues, remote: SettingsSyncValues) -> [Self] {
        func views(_ values: SettingsSyncValues, unknownTo other: SettingsSyncValues) -> [(SavedView, String)] {
            values.compactMap { key, value in
                guard key.hasPrefix("view/"), base[key] == nil, other[key] == nil else { return nil }
                return SettingsText.view(from: value).map { ($0, value) }
            }
            .sorted { $0.0.id.uuidString < $1.0.id.uuidString }
        }
        var synced = views(remote, unknownTo: local)
        return views(local, unknownTo: remote).compactMap { mine, value in
            guard let index = synced.firstIndex(where: { isSameName($0.0.name, mine.name) }) else { return nil }
            let other = synced.remove(at: index)
            return Self(mineID: mine.id, syncedID: other.0.id, name: mine.name, mine: value, synced: other.1)
        }
    }
}
