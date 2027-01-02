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
    private var store: TaskWidgetSnapshotStore { WidgetServices.store }
    private var keychain: any KeychainServiceProtocol { WidgetServices.keychain }

    /// `isPaired`: the list shares a wide Extra Large widget with another.
    /// The Extra Large budgets have room to spare for small text, and more
    /// rows there would cost an iPad's widget memory.
    static func rowBudget(
        for family: WidgetFamily, isPaired: Bool = false, textSize: WidgetTextSize = .standard
    ) -> Int {
        let budget = usualRowBudget(for: family, isPaired: isPaired)
        switch family {
        case .systemSmall, .systemMedium, .systemLarge:
            return textSize == .small ? TaskWidgetProjectionConstants.smallTextRowBudget(budget) : budget
        default: return budget
        }
    }

    private static func usualRowBudget(for family: WidgetFamily, isPaired: Bool) -> Int {
        if family.isExtraLargePortrait { return TaskWidgetProjectionConstants.extraLargePortraitRowBudget }
        switch family {
        case .systemExtraLarge:
            return isPaired
                ? TaskWidgetProjectionConstants.extraLargePairedRowBudget
                : TaskWidgetProjectionConstants.extraLargeRowBudget
        case .systemSmall: return TaskWidgetProjectionConstants.smallRowBudget
        case .systemLarge: return TaskWidgetProjectionConstants.largeRowBudget
        #if os(iOS)
        case .accessoryInline, .accessoryCircular, .accessoryRectangular:
            return TaskWidgetProjectionConstants.lockScreenRowBudget
        #endif
        default: return TaskWidgetProjectionConstants.mediumRowBudget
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

    private func choice(identifier: String, title: String) -> Choice? {
        switch TaskWidgetSource(identifier: identifier) {
        case .view(let id): .view(id: id, title: title)
        case .list(let id): .list(id: id, title: title, configuredAccountID: nil)
        case nil: nil
        }
    }

    private func choice(for configuration: TaskListWidgetConfigurationIntent) -> Choice? {
        if let show = configuration.show, let choice = self.choice(identifier: show.id, title: show.title) {
            return choice
        }
        #if os(iOS)
        // Every iPhone and iPad widget has "Show": this one is not set yet.
        return .view(id: FixedView.today.id.uuidString, title: FixedView.today.name)
        #else
        return configuration.list.map { .list(id: $0.id, title: $0.title, configuredAccountID: configuration.account?.id) }
        #endif
    }

    /// The list beside the first: only the wide Extra Large has room for it.
    /// The choice stays saved while the widget is another size.
    private func secondChoice(for configuration: TaskListWidgetConfigurationIntent, family: WidgetFamily) -> Choice? {
        guard family == .systemExtraLarge, let second = configuration.second else { return nil }
        return choice(identifier: second.id, title: second.title)
    }

    /// TaskMenu's accounts in its order.
    private var accountOrder: [String] {
        TaskWidgetAccounts.entries(keychain: keychain).map(\.id)
    }

    /// Their emails, to tell two lists of one name apart in a view.
    private var accountNames: [String: String] {
        Dictionary(
            TaskWidgetAccounts.entries(keychain: keychain).compactMap { entry in entry.email.map { (entry.id, $0) } },
            uniquingKeysWith: { first, _ in first }
        )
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
            return .placeholder(family: context.family, textSize: configuration.textSize)
        }
        let second = secondChoice(for: configuration, family: context.family)
        let budget = Self.rowBudget(for: context.family, isPaired: second != nil, textSize: configuration.textSize)
        return TaskListWidgetEntry(
            date: Date(),
            family: context.family,
            content: savedContent(for: choice(for: configuration), configuration: configuration, rowBudget: budget),
            secondContent: second.map { savedContent(for: $0, configuration: configuration, rowBudget: budget) },
            textSize: configuration.textSize
        )
    }

    /// One list's or view's content from the shared snapshot alone.
    private func savedContent(
        for choice: Choice?, configuration: TaskListWidgetConfigurationIntent, rowBudget: Int
    ) -> TaskWidgetEntryContent {
        switch choice {
        case nil:
            return Self.unconfiguredContent(sortOrder: configuration.sortOrder.sortOrder)
        case .view(let id, let title):
            return TaskWidgetTimelineLoader.viewContent(
                viewID: id, viewTitle: title, snapshot: store.read(),
                accountOrder: accountOrder, defaultAccountID: defaultAccountID, accountNames: accountNames,
                rowBudget: rowBudget
            )
        case .list(let listID, let listTitle, let configuredAccountID):
            let snapshot = store.read()
            let resolution = TaskWidgetAccounts.resolve(
                configuredAccountID: configuredAccountID, listID: listID, snapshot: snapshot, keychain: keychain
            )
            if case .removed = resolution {
                return TaskWidgetTimelineLoader.accountRemovedContent(
                    listID: listID, listTitle: listTitle, sortOrder: configuration.sortOrder.sortOrder
                )
            }
            if resolution == .needsSignIn {
                return TaskWidgetTimelineLoader.signedOutContent(
                    listID: listID, listTitle: listTitle, sortOrder: configuration.sortOrder.sortOrder
                )
            }
            var content = TaskWidgetTimelineLoader.cachedContent(
                listID: listID,
                listTitle: listTitle,
                sortOrder: configuration.sortOrder.sortOrder,
                sortReversed: configuration.sortReversed,
                rowBudget: rowBudget,
                snapshot: snapshot
            )
            if case .account(let accountID) = resolution {
                content.accountLook = snapshot.accountLook(for: accountID)
            }
            return content
        }
    }

    /// Live-first, cache-fallback load; always returns exactly one entry and
    /// asks WidgetKit for the next refresh ~30 minutes out, or at midnight,
    /// when Today and the dates change, if that is sooner. WidgetKit owns
    /// actual scheduling — this is a request, not a guarantee.
    func timeline(for configuration: TaskListWidgetConfigurationIntent, in context: Context) async -> Timeline<TaskListWidgetEntry> {
        #if os(macOS)
        // An app replaced on the Mac: nothing this process draws would show.
        await TaskWidgetReplacementGuard.shared.quitIfReplaced()
        #endif
        let calendar = Calendar.current
        let halfHour = Date().addingTimeInterval(30 * 60)
        let midnight = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: Date())) ?? halfHour
        let next = TimelineReloadPolicy.after(min(halfHour, midnight))
        let second = secondChoice(for: configuration, family: context.family)
        let budget = Self.rowBudget(for: context.family, isPaired: second != nil, textSize: configuration.textSize)
        let isOffline = await TaskWidgetNetworkCheck.isOffline()
        // One after the other: both may need the same account's new token.
        let content = await liveContent(
            for: choice(for: configuration), configuration: configuration, rowBudget: budget, isOffline: isOffline
        )
        var secondContent: TaskWidgetEntryContent?
        if let second {
            secondContent = await liveContent(for: second, configuration: configuration, rowBudget: budget, isOffline: isOffline)
        }
        let entry = TaskListWidgetEntry(
            date: Date(), family: context.family, content: content, secondContent: secondContent,
            textSize: configuration.textSize
        )
        return Timeline(entries: [entry], policy: next)
    }

    /// One list's or view's content, fresh from Google when it answers.
    private func liveContent(
        for choice: Choice?, configuration: TaskListWidgetConfigurationIntent, rowBudget: Int, isOffline: Bool
    ) async -> TaskWidgetEntryContent {
        switch choice {
        case nil:
            return Self.unconfiguredContent(sortOrder: configuration.sortOrder.sortOrder)
        case .view(let id, let title):
            return await TaskWidgetTimelineLoader.loadLiveView(
                viewID: id, viewTitle: title, store: store, keychain: keychain,
                accountOrder: accountOrder, defaultAccountID: defaultAccountID, accountNames: accountNames, makeAPI: WidgetServices.api,
                rowBudget: rowBudget,
                isOffline: isOffline
            )
        case .list(let listID, let listTitle, let configuredAccountID):
            let accountID: String?
            switch TaskWidgetAccounts.resolve(
                configuredAccountID: configuredAccountID, listID: listID, snapshot: store.read(), keychain: keychain
            ) {
            case .removed:
                return TaskWidgetTimelineLoader.accountRemovedContent(
                    listID: listID, listTitle: listTitle, sortOrder: configuration.sortOrder.sortOrder
                )
            case .needsSignIn:
                return TaskWidgetTimelineLoader.signedOutContent(
                    listID: listID, listTitle: listTitle, sortOrder: configuration.sortOrder.sortOrder
                )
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
                rowBudget: rowBudget,
                store: store,
                keychain: keychain,
                api: WidgetServices.api(accountID: accountID),
                accountID: accountID,
                isOffline: isOffline
            )
            content.accountLook = store.read().accountLook(for: accountID)
            return content
        }
    }

    /// `configuration.list` is only `nil` before `TaskListEntityQuery.defaultResult()`
    /// has ever resolved anything (i.e. the shared snapshot has no lists at
    /// all yet) — AppIntents requires the Swift type to be `Optional` for
    /// every dynamic-entity widget configuration parameter regardless of the
    /// product-level "required" selection. Rendered the same as `.noCache`.
    private static func unconfiguredContent(sortOrder: TaskSortOrder) -> TaskWidgetEntryContent {
        TaskWidgetEntryContent(status: .noCache, listID: nil, listTitle: nil, sortOrder: sortOrder, projection: nil)
    }
}
