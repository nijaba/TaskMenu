import Foundation
import WidgetKit

/// `AppIntentTimelineProvider` for the single tasks widget. All decision
/// logic (cache reads, live-fetch attempt, error handling) lives in
/// `TaskWidgetTimelineLoader` (`TaskMenu/WidgetSupport/`, Foundation-only)
/// so it stays unit-testable from the app target (see
/// `TaskMenuTests/TaskWidgetProviderTests.swift`); this type only wires that
/// loader to WidgetKit's `Context`/`Timeline` types and maps `WidgetFamily`
/// to a row budget via `TaskWidgetProjectionConstants`, so `WidgetSupport`
/// itself never has to import WidgetKit.
struct TaskListWidgetProvider: AppIntentTimelineProvider {
    private let store: TaskWidgetSnapshotStore
    private let keychain: any KeychainServiceProtocol
    private let makeAPI: @Sendable (_ accountID: String?) -> any TasksAPIProtocol

    init(
        store: TaskWidgetSnapshotStore = TaskWidgetSnapshotStore(),
        keychain: any KeychainServiceProtocol = KeychainService(accessGroup: SharedConstants.keychainAccessGroup),
        makeAPI: @escaping @Sendable (_ accountID: String?) -> any TasksAPIProtocol = { accountID in
            GoogleTasksAPI(tokenProvider: WidgetGoogleAccessTokenProvider(accountID: accountID))
        }
    ) {
        self.store = store
        self.keychain = keychain
        self.makeAPI = makeAPI
    }

    static func rowBudget(for family: WidgetFamily) -> Int {
        switch family {
        case .systemSmall: TaskWidgetProjectionConstants.smallRowBudget
        case .systemLarge: TaskWidgetProjectionConstants.largeRowBudget
        default: TaskWidgetProjectionConstants.mediumRowBudget
        }
    }

    /// Never touches Keychain, the App Group, or the network — pure
    /// fictional sample content, faithful to `context.family`.
    func placeholder(in context: Context) -> TaskListWidgetEntry {
        .placeholder(family: context.family)
    }

    /// What the configuration shows: "Show" when set, else an older
    /// widget's list (with its account choice, which "Show" replaces).
    private enum Choice {
        case view(id: String, title: String)
        case list(id: String, title: String, configuredAccountID: String?)
    }

    private func choice(for configuration: TaskListWidgetConfigurationIntent) -> Choice? {
        if let show = configuration.show {
            switch TaskWidgetSource(identifier: show.id) {
            case .view(let id): return .view(id: id, title: show.title)
            case .list(let id): return .list(id: id, title: show.title, configuredAccountID: nil)
            case nil: break
            }
        }
        return configuration.list.map { .list(id: $0.id, title: $0.title, configuredAccountID: configuration.account?.id) }
    }

    /// TaskMenu's accounts in its order.
    private var accountOrder: [String] {
        TaskWidgetAccounts.entries(keychain: keychain).map(\.id)
    }

    /// The account of a list saved before accounts were recorded: not
    /// always the first in `accountOrder`.
    private var defaultAccountID: String? {
        TaskWidgetAccounts.defaultEntry(keychain: keychain)?.id
    }

    /// Gallery/preview snapshot: fictional sample content in preview
    /// context, otherwise a cache-only read. Never waits on Google.
    func snapshot(for configuration: TaskListWidgetConfigurationIntent, in context: Context) async -> TaskListWidgetEntry {
        if context.isPreview {
            return .placeholder(family: context.family)
        }
        switch choice(for: configuration) {
        case nil:
            return Self.unconfiguredEntry(family: context.family, sortOrder: configuration.sortOrder.sortOrder)
        case .view(let id, let title):
            let content = TaskWidgetTimelineLoader.viewContent(
                viewID: id, viewTitle: title, snapshot: store.read(),
                accountOrder: accountOrder, defaultAccountID: defaultAccountID,
                rowBudget: Self.rowBudget(for: context.family)
            )
            return TaskListWidgetEntry(date: Date(), family: context.family, content: content)
        case .list(let listID, let listTitle, let configuredAccountID):
            let snapshot = store.read()
            let resolution = TaskWidgetAccounts.resolve(
                configuredAccountID: configuredAccountID, listID: listID, snapshot: snapshot, keychain: keychain
            )
            if case .removed = resolution {
                let content = TaskWidgetTimelineLoader.accountRemovedContent(
                    listID: listID, listTitle: listTitle, sortOrder: configuration.sortOrder.sortOrder
                )
                return TaskListWidgetEntry(date: Date(), family: context.family, content: content)
            }
            var content = TaskWidgetTimelineLoader.cachedContent(
                listID: listID,
                listTitle: listTitle,
                sortOrder: configuration.sortOrder.sortOrder,
                sortReversed: configuration.sortReversed,
                rowBudget: Self.rowBudget(for: context.family),
                snapshot: snapshot
            )
            if case .account(let accountID) = resolution {
                content.accountLook = snapshot.accountLook(for: accountID)
            }
            return TaskListWidgetEntry(date: Date(), family: context.family, content: content)
        }
    }

    /// Live-first, cache-fallback load; always returns exactly one entry and
    /// asks WidgetKit for the next refresh ~30 minutes out. WidgetKit owns
    /// actual scheduling — this is a request, not a guarantee.
    func timeline(for configuration: TaskListWidgetConfigurationIntent, in context: Context) async -> Timeline<TaskListWidgetEntry> {
        let next = TimelineReloadPolicy.after(Date().addingTimeInterval(30 * 60))
        switch choice(for: configuration) {
        case nil:
            let entry = Self.unconfiguredEntry(family: context.family, sortOrder: configuration.sortOrder.sortOrder)
            return Timeline(entries: [entry], policy: next)
        case .view(let id, let title):
            let content = await TaskWidgetTimelineLoader.loadLiveView(
                viewID: id, viewTitle: title, store: store, keychain: keychain,
                accountOrder: accountOrder, defaultAccountID: defaultAccountID, makeAPI: makeAPI,
                rowBudget: Self.rowBudget(for: context.family),
                isOffline: await TaskWidgetNetworkCheck.isOffline()
            )
            return Timeline(entries: [TaskListWidgetEntry(date: Date(), family: context.family, content: content)], policy: next)
        case .list(let listID, let listTitle, let configuredAccountID):
            let accountID: String?
            switch TaskWidgetAccounts.resolve(
                configuredAccountID: configuredAccountID, listID: listID, snapshot: store.read(), keychain: keychain
            ) {
            case .removed:
                let content = TaskWidgetTimelineLoader.accountRemovedContent(
                    listID: listID, listTitle: listTitle, sortOrder: configuration.sortOrder.sortOrder
                )
                return Timeline(entries: [TaskListWidgetEntry(date: Date(), family: context.family, content: content)], policy: next)
            case .account(let resolved):
                accountID = resolved
            case .pending:
                accountID = nil
            }
            var content = await TaskWidgetTimelineLoader.loadLive(
                listID: listID,
                listTitle: listTitle,
                sortOrder: configuration.sortOrder.sortOrder,
                sortReversed: configuration.sortReversed,
                rowBudget: Self.rowBudget(for: context.family),
                store: store,
                keychain: keychain,
                api: makeAPI(accountID),
                accountID: accountID,
                isOffline: await TaskWidgetNetworkCheck.isOffline()
            )
            content.accountLook = store.read().accountLook(for: accountID)
            return Timeline(entries: [TaskListWidgetEntry(date: Date(), family: context.family, content: content)], policy: next)
        }
    }

    /// `configuration.list` is only `nil` before `TaskListEntityQuery.defaultResult()`
    /// has ever resolved anything (i.e. the shared snapshot has no lists at
    /// all yet) — AppIntents requires the Swift type to be `Optional` for
    /// every dynamic-entity widget configuration parameter regardless of the
    /// product-level "required" selection. Rendered the same as `.noCache`.
    private static func unconfiguredEntry(family: WidgetFamily, sortOrder: TaskSortOrder) -> TaskListWidgetEntry {
        TaskListWidgetEntry(
            date: Date(),
            family: family,
            content: TaskWidgetEntryContent(status: .noCache, listID: nil, listTitle: nil, sortOrder: sortOrder, projection: nil)
        )
    }
}
