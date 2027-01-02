import AppIntents
import Foundation
#if os(iOS)
import UIKit
#endif

/// One Google account the widget can show, from the shared Keychain's
/// account index (`TaskWidgetAccounts`). Identity is the stable account ID;
/// the email is display-only and never written to the shared snapshot.
struct TaskAccountEntity: AppEntity {
    let id: String
    let email: String?

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Account"
    static let defaultQuery = TaskAccountEntityQuery()

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(email ?? "Google account")")
    }

    init(_ entry: TaskWidgetAccountEntry) {
        self.id = entry.id
        self.email = entry.email
    }
}

/// Lists the accounts TaskMenu has, in its order, defaulting to its default
/// account. Reads the shared Keychain only; never the network.
struct TaskAccountEntityQuery: EntityQuery {
    init() {}

    private var keychain: any KeychainServiceProtocol {
        WidgetServices.keychain
    }

    func entities(for identifiers: [TaskAccountEntity.ID]) async throws -> [TaskAccountEntity] {
        let entries = TaskWidgetAccounts.entries(keychain: keychain)
        return identifiers.compactMap { id in entries.first { $0.id == id }.map(TaskAccountEntity.init) }
    }

    func suggestedEntities() async throws -> [TaskAccountEntity] {
        TaskWidgetAccounts.entries(keychain: keychain).map(TaskAccountEntity.init)
    }

    func defaultResult() async -> TaskAccountEntity? {
        TaskWidgetAccounts.defaultEntry(keychain: keychain).map(TaskAccountEntity.init)
    }
}

/// AppIntents wrapper around `TaskWidgetListCatalogEntry`
/// (`TaskMenu/WidgetSupport/TaskWidgetListCatalog.swift`) — identity is the
/// Google list id; the display representation carries only the title (never
/// notes/account data), so renaming a list elsewhere never invalidates a
/// widget's configuration.
struct TaskListEntity: AppEntity {
    let id: String
    let title: String

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Task List"
    static let defaultQuery = TaskListEntityQuery()

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(title)")
    }

    init(id: String, title: String) {
        self.id = id
        self.title = title
    }

    init(_ entry: TaskWidgetListCatalogEntry) {
        self.id = entry.id
        self.title = entry.title
    }
}

/// Reads the list catalog from the shared snapshot only — never a live
/// Google fetch, and never a fabricated list when the snapshot is missing or
/// empty. All decision logic lives in `TaskWidgetListCatalog` so it stays
/// unit-testable from the app target (see `TaskMenuTests/TaskWidgetProviderTests.swift`).
struct TaskListEntityQuery: EntityQuery {
    var store: TaskWidgetSnapshotStore

    /// The widget's chosen account, so the list choices are its lists.
    @IntentParameterDependency<TaskListWidgetConfigurationIntent>(\.$account)
    var configuration

    private var accountID: String? {
        configuration?.account.id
    }

    private var defaultAccountID: String? {
        TaskWidgetAccounts.defaultEntry(keychain: WidgetServices.keychain)?.id
    }

    /// Satisfies `EntityQuery`'s required no-argument initializer (used when
    /// AppIntents constructs a query on its own, e.g. `AppEntity.defaultQuery`'s
    /// stored instance already covers that; this keeps the type constructible
    /// exactly that way too). Production always resolves the real App Group
    /// container via `TaskWidgetSnapshotStore()`'s own default init.
    init() {
        self.store = WidgetServices.store
    }

    /// Test/injection initializer.
    init(store: TaskWidgetSnapshotStore) {
        self.store = store
    }

    func entities(for identifiers: [TaskListEntity.ID]) async throws -> [TaskListEntity] {
        let snapshot = store.read(), keychain = WidgetServices.keychain
        return TaskWidgetListCatalog.entries(for: identifiers, in: snapshot) {
            TaskWidgetAccounts.mayNeedSignIn(forList: $0, in: snapshot, keychain: keychain)
        }.map(TaskListEntity.init)
    }

    func suggestedEntities() async throws -> [TaskListEntity] {
        TaskWidgetListCatalog.suggestedEntries(in: store.read(), accountID: accountID, defaultAccountID: defaultAccountID)
            .map(TaskListEntity.init)
    }

    func defaultResult() async -> TaskListEntity? {
        TaskWidgetListCatalog.defaultEntry(in: store.read(), accountID: accountID, defaultAccountID: defaultAccountID)
            .map(TaskListEntity.init)
    }
}

/// One choice of the widget's "Show" menu: a saved view or a list, from
/// `TaskWidgetSourceCatalog`. Identity is a `TaskWidgetSource.identifier`
/// ("view:<id>" or "list:<id>"); the title is the view's or list's name.
/// On iOS each has its icon.
struct TaskWidgetSourceEntity: AppEntity {
    let id: String
    let title: String

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "View or List"
    static let defaultQuery = TaskWidgetSourceEntityQuery()

    var displayRepresentation: DisplayRepresentation {
        #if os(iOS)
        DisplayRepresentation(title: "\(title)", image: .init(systemName: sourceSymbolName(id)))
        #else
        DisplayRepresentation(title: "\(title)")
        #endif
    }

    init(id: String, title: String) {
        self.id = id
        self.title = title
    }

    init(_ entry: TaskWidgetSourceCatalogEntry) {
        self.id = entry.id
        self.title = entry.title
    }
}

/// The icon of a choice, by its identifier.
private func sourceSymbolName(_ identifier: String) -> String {
    switch TaskWidgetSource(identifier: identifier) {
    case .view(let id): UUID(uuidString: id).flatMap(FixedView.init(id:))?.symbolName ?? "rectangle.stack"
    case .list, nil: "list.bullet"
    }
}

/// The "Show" menu: Today, Scheduled and All, then saved views, then each
/// account's lists in TaskMenu's account order, one section each. Section titles are account emails read
/// from the shared Keychain for this menu only (as the Account menu does);
/// the shared snapshot never holds them.
struct TaskWidgetSourceEntityQuery: EntityQuery {
    /// An older widget's list, so its first edit keeps showing that list.
    @IntentParameterDependency<TaskListWidgetConfigurationIntent>(\.$list)
    var configuration

    init() {}

    private var store: TaskWidgetSnapshotStore { WidgetServices.store }

    /// Views of every account to offer. Not Completed: a widget has open
    /// tasks only.
    static let fixedViews: [FixedView] = [.today, .scheduled, .all]

    private var accounts: [TaskWidgetAccountEntry] {
        TaskWidgetAccounts.entries(keychain: WidgetServices.keychain)
    }

    private var defaultAccountID: String? {
        TaskWidgetAccounts.defaultEntry(keychain: WidgetServices.keychain)?.id
    }

    func entities(for identifiers: [TaskWidgetSourceEntity.ID]) async throws -> [TaskWidgetSourceEntity] {
        let snapshot = store.read(), keychain = WidgetServices.keychain
        return TaskWidgetSourceCatalog.entries(for: identifiers, in: snapshot, defaultAccountID: defaultAccountID) {
            TaskWidgetAccounts.mayNeedSignIn(forList: $0, in: snapshot, keychain: keychain)
        }.map(TaskWidgetSourceEntity.init)
    }

    func suggestedEntities() async throws -> IntentItemCollection<TaskWidgetSourceEntity> {
        IntentItemCollection(sections: sections(of: TaskWidgetSourceEntity.init))
    }

    /// The menu's sections, with each entry as `item` makes it.
    fileprivate func sections<Item: AppEntity>(of item: (TaskWidgetSourceCatalogEntry) -> Item) -> [IntentItemSection<Item>] {
        let accounts = accounts
        let entries = TaskWidgetSourceCatalog.entries(
            in: store.read(), fixedViews: Self.fixedViews, accountOrder: accounts.map(\.id), defaultAccountID: defaultAccountID
        )
        var sections: [IntentItemSection<Item>] = []
        var current: (section: TaskWidgetSourceCatalogEntry.Section, items: [Item])?
        func close() {
            guard let current else { return }
            sections.append(IntentItemSection(title(for: current.section, accounts: accounts), items: current.items))
        }
        for entry in entries {
            if current?.section == entry.section {
                current?.items.append(item(entry))
            } else {
                close()
                current = (entry.section, [item(entry)])
            }
        }
        close()
        return sections
    }

    /// A new widget shows Today, on the Mac TaskMenu's selected list.
    func defaultResult() async -> TaskWidgetSourceEntity? {
        #if os(iOS)
        return TaskWidgetSourceEntity(TaskWidgetSourceCatalog.fixedEntry(.today))
        #else
        let accounts = accounts
        return TaskWidgetSourceCatalog.defaultEntry(
            in: store.read(),
            legacyListID: configuration?.list.id,
            accountOrder: accounts.map(\.id),
            defaultAccountID: defaultAccountID
        )
        .map(TaskWidgetSourceEntity.init)
        #endif
    }

    private func title(for section: TaskWidgetSourceCatalogEntry.Section, accounts: [TaskWidgetAccountEntry]) -> LocalizedStringResource {
        switch section {
        case .fixedViews:
            return "Views, all accounts"
        case .views:
            return "Saved Views"
        case .account(let accountID):
            let email = accounts.first { $0.id == accountID }?.email
            return "\(email ?? "Lists")"
        }
    }
}

/// One choice of the wide Extra Large widget's "Second List" menu: "None",
/// or what the Show menu offers. Its own type, because the default comes
/// from an entity's query: Show starts on a list, this starts on None.
struct TaskWidgetSecondSourceEntity: AppEntity {
    let id: String
    let title: String

    /// One list fills both columns. No `TaskWidgetSource` identifier.
    static let none = TaskWidgetSecondSourceEntity(id: "none", title: "None")

    /// The only choice on an iPhone, which has no wide Extra Large widget: its
    /// ID makes the settings leave Second List out (`parameterSummary`). A rule
    /// can look at a setting's value, not at the device, so the value says it.
    static let phone = TaskWidgetSecondSourceEntity(id: "phone", title: "None")

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Second View or List"
    static let defaultQuery = TaskWidgetSecondSourceEntityQuery()

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(title)")
    }

    init(id: String, title: String) {
        self.id = id
        self.title = title
    }

    init(_ entry: TaskWidgetSourceCatalogEntry) {
        self.init(id: entry.id, title: entry.title)
    }
}

struct TaskWidgetSecondSourceEntityQuery: EntityQuery {
    init() {}

    private var isPhone: Bool {
        get async {
            #if os(iOS)
            await MainActor.run { UIDevice.current.userInterfaceIdiom == .phone }
            #else
            false
            #endif
        }
    }

    /// What a widget without a second list has on this device.
    private var unset: TaskWidgetSecondSourceEntity {
        get async { await isPhone ? .phone : .none }
    }

    func entities(for identifiers: [TaskWidgetSecondSourceEntity.ID]) async throws -> [TaskWidgetSecondSourceEntity] {
        let unset = await unset
        if unset.id == TaskWidgetSecondSourceEntity.phone.id { return identifiers.map { _ in unset } }
        let sources = try await TaskWidgetSourceEntityQuery().entities(for: identifiers)
        return identifiers.compactMap { id in
            if [TaskWidgetSecondSourceEntity.none.id, TaskWidgetSecondSourceEntity.phone.id].contains(id) { return unset }
            return sources.first { $0.id == id }.map { TaskWidgetSecondSourceEntity(id: $0.id, title: $0.title) }
        }
    }

    func suggestedEntities() async throws -> IntentItemCollection<TaskWidgetSecondSourceEntity> {
        if await isPhone { return IntentItemCollection(items: [TaskWidgetSecondSourceEntity.phone]) }
        return IntentItemCollection(sections: [IntentItemSection(items: [IntentItem(TaskWidgetSecondSourceEntity.none)])]
            + TaskWidgetSourceEntityQuery().sections(of: TaskWidgetSecondSourceEntity.init))
    }

    func defaultResult() async -> TaskWidgetSecondSourceEntity? {
        await unset
    }
}

/// `sortOrder`'s `AppEnum`, mapping 1:1 onto `TaskSortOrder`. Kept as its own
/// type because `AppEnum`/`DisplayRepresentation` require `AppIntents`, which
/// `TaskSortOrder` (shared with the app and `TaskWidgetProjection`) must not
/// import.
enum TaskWidgetSortOrderOption: String, AppEnum {
    case myOrder
    case dueDate
    case lastModified

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Sort Order"
    static let caseDisplayRepresentations: [TaskWidgetSortOrderOption: DisplayRepresentation] = [
        .myOrder: "My order",
        .dueDate: "Scheduled",
        .lastModified: "Last modified",
    ]

    var sortOrder: TaskSortOrder {
        switch self {
        case .myOrder: .myOrder
        case .dueDate: .dueDate
        case .lastModified: .lastModified
        }
    }
}

/// Per-widget configuration: a list plus a sort order and whether it runs
/// backwards, defaulting to `TaskListEntityQuery.defaultResult()`, `.myOrder`
/// and not reversed respectively.
///
/// `list` is `Optional` at the Swift type level — required by AppIntents for
/// every dynamic-entity `WidgetConfigurationIntent` parameter (the framework
/// warns "all parameter types must be optional" otherwise; see
/// `TaskMenuWidget/README.md`) — even though the product requirement is that
/// a widget always has one selected: `TaskListEntityQuery.defaultResult()`
/// resolves it before the user ever sees an unconfigured widget, and
/// `TaskListWidgetProvider` treats a `nil` list (only reachable pre-first-
/// resolution, or if the snapshot has no lists at all) as `.noCache`.
struct TaskListWidgetConfigurationIntent: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Task List"
    #if os(macOS)
    static let description = IntentDescription("Choose a saved view or a task list, and for a list its sort order, to show on your desktop.")
    #else
    static let description = IntentDescription("Choose a saved view or a task list, and for a list its sort order.")
    #endif

    /// What the widget shows: a saved view or any account's list. `nil` for
    /// widgets added before it existed: they keep showing `list`.
    @Parameter(title: "Show")
    var show: TaskWidgetSourceEntity?

    /// The list or view beside it in the wide Extra Large size; None (or
    /// `nil`, before it was ever set) lets one list fill both columns.
    @Parameter(title: "Second List (Extra Large)")
    var second: TaskWidgetSecondSourceEntity?

    /// Older widgets' choice, hidden from the settings now that "Show"
    /// replaces it; `nil` for widgets added before accounts could be
    /// chosen: they follow their list's account (`TaskWidgetAccounts.resolve`).
    @Parameter(title: "Account")
    var account: TaskAccountEntity?

    /// Older widgets' list, hidden from the settings (see `show`).
    @Parameter(title: "List")
    var list: TaskListEntity?

    @Parameter(title: "Sort Order", default: .myOrder)
    var sortOrder: TaskWidgetSortOrderOption

    @Parameter(title: "Reverse Order", default: false)
    var sortReversed: Bool

    // A widget placed before this setting existed gets the default.
    #if os(iOS)
    @Parameter(title: "Text Size", default: .device)
    var textSize: WidgetTextSize
    #else
    @Parameter(title: "Text Size", default: .medium)
    var textSize: WidgetTextSize
    #endif

    /// A saved view keeps its own sort, so its widget shows only "Show".
    /// The "view:" must stay a string literal: Xcode extracts this summary
    /// into the extension's metadata at build time and drops any other
    /// expression, which leaves Edit Widget saying "Unable to Load"
    /// (`TaskWidgetIntentMetadataTests`). It matches
    /// `TaskWidgetSource.viewIdentifierPrefix`; "list:" is the lists' one.
    /// Only the wide Extra Large shows a second list, but Large is asked for
    /// one too, hence the name of the setting: iPadOS 26.4 calls an Extra
    /// Large widget `systemLarge` here, so a rule for `systemExtraLarge` alone
    /// never offers it. An iPhone has no wide one: the setting's only choice
    /// there is `TaskWidgetSecondSourceEntity.phone`, whose "phone" leaves it
    /// out. A widget added before that keeps the setting until None is chosen
    /// in it, as a rule sees the stored choice. The sort is for every list the
    /// widget shows, so it is there when either is a list. Text Size is for
    /// every size but the Lock Screen's. Keep `#if` out of this rule: Xcode 26
    /// then can't read it ("must have a compile-time static value").
    static var parameterSummary: some ParameterSummary {
        When(widgetFamily: .oneOf, [
            .systemSmall, .systemMedium, .accessoryInline, .accessoryCircular, .accessoryRectangular,
        ]) {
            When(widgetFamily: .oneOf, [.accessoryInline, .accessoryCircular, .accessoryRectangular]) {
                When(\.$show, identifier: .hasPrefix, "view:") {
                    Summary("Show \(\.$show)")
                } otherwise: {
                    Summary("Show \(\.$show)") {
                        \.$sortOrder
                        \.$sortReversed
                    }
                }
            } otherwise: {
                When(\.$show, identifier: .hasPrefix, "view:") {
                    Summary("Show \(\.$show)") {
                        \.$textSize
                    }
                } otherwise: {
                    Summary("Show \(\.$show)") {
                        \.$sortOrder
                        \.$sortReversed
                        \.$textSize
                    }
                }
            }
        } otherwise: {
            When(\.$second, identifier: .equalTo, "phone") {
                When(\.$show, identifier: .hasPrefix, "view:") {
                    Summary("Show \(\.$show)") {
                        \.$textSize
                    }
                } otherwise: {
                    Summary("Show \(\.$show)") {
                        \.$sortOrder
                        \.$sortReversed
                        \.$textSize
                    }
                }
            } otherwise: {
                When(\.$show, identifier: .hasPrefix, "view:") {
                    When(\.$second, identifier: .hasPrefix, "list:") {
                        Summary("Show \(\.$show)") {
                            \.$second
                            \.$sortOrder
                            \.$sortReversed
                            \.$textSize
                        }
                    } otherwise: {
                        Summary("Show \(\.$show)") {
                            \.$second
                            \.$textSize
                        }
                    }
                } otherwise: {
                    Summary("Show \(\.$show)") {
                        \.$second
                        \.$sortOrder
                        \.$sortReversed
                        \.$textSize
                    }
                }
            }
        }
    }

    init() {}

    init(
        show: TaskWidgetSourceEntity? = nil,
        second: TaskWidgetSecondSourceEntity? = nil,
        account: TaskAccountEntity? = nil,
        list: TaskListEntity?,
        sortOrder: TaskWidgetSortOrderOption = .myOrder,
        sortReversed: Bool = false,
        textSize: WidgetTextSize = .standard
    ) {
        self.show = show
        self.second = second
        self.account = account
        self.list = list
        self.sortOrder = sortOrder
        self.sortReversed = sortReversed
        self.textSize = textSize
    }
}
