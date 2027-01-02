# TaskMenuWidget

The macOS WidgetKit `app-extension` target that shows a Google Tasks list on
the desktop or in Notification Center. Embedded and codesigned into
`TaskMenu.app/Contents/PlugIns/TaskMenuWidget.appex`. See
`scratch/issue-11-desktop-widget/CONTRACT.md` and `implementation-spec.md`
for the full design; this file tracks what actually exists in this folder.

The iPhone and iPad widget, `TaskMenuiOSWidget`, compiles the same folder with
its own Info.plist and entitlements. What differs is in `#if os(iOS)`: the
Lock Screen sizes, rows that link to their task, the count of a list's open
tasks in the header, bigger tap targets, and contents marked private. Its
`WidgetTextSize` is its own file, in `TaskMenuiOSWidget/`, and the Mac's
`MacWidgetTextSize.swift` is left out of it.

## Files

- `TaskMenuWidgetBundle.swift` - `@main` `WidgetBundle` entry point; body is
  just `TaskListWidget()`.
- `TaskListWidget.swift` - the `Widget` itself: `AppIntentConfiguration`
  wiring `TaskListWidgetConfigurationIntent` to `TaskListWidgetProvider` and
  `TaskListWidgetView`, small, medium, large and `WidgetFamily.extraLargeFamilies`
  (wide on iPad and Mac; tall on iPhone and Mac from iOS 27 and macOS 27, only when built with that SDK).
- `TaskListWidgetConfiguration.swift` - `TaskWidgetSourceEntity` and
  `TaskWidgetSourceEntityQuery` (the "Show" menu: identity is a
  `TaskWidgetSource.identifier`, "view:<id>" or "list:<id>"; suggestions come
  from `TaskWidgetSourceCatalog` in sections, Saved Views then one per account
  titled by its email read from the Keychain for the menu only; the default
  depends on `\.$list` so an older widget keeps its list), `TaskAccountEntity` (`AppEntity`,
  identity is the stable Google account ID, shown by email) and
  `TaskAccountEntityQuery` (the shared Keychain's account index through
  `TaskWidgetAccounts`, defaulting to the default account), `TaskListEntity`
  (`AppEntity`, identity is the Google list id, display representation is
  title-only), `TaskListEntityQuery` (`EntityQuery`, thin wrapper around
  `TaskWidgetListCatalog` in `TaskMenu/WidgetSupport/`, filtered to the
  chosen account through `@IntentParameterDependency`), `TaskWidgetSortOrderOption`
  (`AppEnum` mapping onto `TaskSortOrder`), and
  `TaskListWidgetConfigurationIntent` (`WidgetConfigurationIntent`: `show`,
  the main choice; `second`, the list or view beside it, `TaskWidgetSecondSourceEntity.none`
  by default: only the wide Extra Large shows it, but Edit Widget offers it for
  Large too, because iPadOS 26.4 reports an Extra Large widget as Large there, and an iPhone's
  widgets leave it out, their only choice being `TaskWidgetSecondSourceEntity.phone`; `account` and `list`, hidden older
  choices that a widget without `show` keeps using (`account` `nil` for
  widgets added before accounts, which follow their list's account);
  `sortOrder` defaulting to `.myOrder` and `sortReversed` defaulting to
  `false`, both hidden by the `ParameterSummary` when `show` is a view).
- `TaskListWidgetProvider.swift` - `AppIntentTimelineProvider`. Picks `show`, else the older `list`; a view goes through `TaskWidgetTimelineLoader.viewContent` (snapshot) and `loadLiveView` (timeline, each list with its own account). For a list it wires
  `TaskWidgetTimelineLoader` (`TaskMenu/WidgetSupport/`, Foundation-only) to
  WidgetKit's `Context`/`Timeline`, resolves the widget's account with
  `TaskWidgetAccounts.resolve` (an account TaskMenu no longer has renders
  "Account removed — edit widget"), builds that account's API client, and is the one place that maps
  `WidgetFamily` to a row budget (`TaskWidgetProjectionConstants.{small,medium,large,extraLarge,extraLargePaired,extraLargePortrait}RowBudget`)
  so `TaskWidgetProjection` never has to import WidgetKit. `placeholder(in:)`
  and `snapshot(for:in:)` in preview context never touch I/O; `snapshot`
  otherwise reads the cache only; `timeline(for:in:)` is live-first with
  cache fallback and always schedules `.after(now + 30 minutes)`.
  On the Mac it first asks `TaskWidgetReplacementGuard` to quit a process left
  over from a replaced build; `CompleteTaskIntent` runs inside the guard's
  `whileTicking`, so a tick is always saved first.
- `MacWidgetTextSize.swift` and `TaskMenuiOSWidget/WidgetTextSize.swift` -
  "Text Size" in Edit Widget, for every size but the Lock Screen's: Small,
  Medium (the default on the Mac), Large and Extra Large, in the same
  proportions on both. iOS starts with Same as Device, up to Extra Large. An
  older widget gets the default.
- `WidgetTextScale.swift` - `scaledFont(_:weight:)`, the only font the views
  may use, and the `widgetTextScale` it follows. `TaskWidgetArrangements`
  takes the same scale to estimate how many tasks fit, and Small has a bigger
  row budget (`TaskListWidgetProvider.rowBudget`).
- `WidgetServices.swift` - the snapshot store, Keychain and API client that
  every type here uses; in an iOS Debug build, the sample ones while the app
  is in testing mode (`WidgetTestingMode`).
- `LockScreenWidgetView.swift` - the Lock Screen sizes, to read only (iOS).
- The Show menu starts with Today, Scheduled and All (`TaskWidgetSourceEntityQuery.fixedViews`). On iOS a new widget shows Today; on the Mac it shows TaskMenu's selected list. On iOS the header is the name in the view's color and the count; a row has its date at the end and, in a view, its list below; the small size has titles only. The timeline ends at midnight at the latest, when Today changes.
- `TaskListWidgetEntry.swift` - the `TimelineEntry`: `date`, `family`, and a
  `TaskWidgetEntryContent` (pure data, `TaskMenu/WidgetSupport/`).
  `.placeholder(family:)` builds fictional sample content faithful to the
  family with zero I/O.
  `secondContent` is the list beside it in a wide Extra Large set to show two.
- `TaskListWidgetView.swift` - `TaskListWidgetView` places one or two `TaskListPane`s; one alone in the wide Extra Large
  breaks into two columns (`TaskWidgetColumns`) once its rows do not fit in one. Side by side, each one links to its own list or view,
  empty space included. `ViewThatFits` measures only the few layouts of `TaskWidgetArrangements`: it builds each one whole, and iOS
  ends an extension above about 30 MB (a simulator does not). Pure SwiftUI rendering of one
  `TaskListWidgetEntry` (the header shows the account icon in its color in
  place of the checklist icon when the entry has an `accountLook`): no file/Keychain/network access, only `Link`s (via
  `TaskWidgetDeepLink.url(forListID:)`) and `Toggle(isOn:intent:)`s backed by
  `CompleteTaskIntent` (a toggle, not a button, so the system can tick it on
  the tap while the intent runs; a failed completion reloads the widget, which
  opens the circle again). Covers every required state (placeholder/sample,
  signed out, first-run/no cache, configured list unavailable, empty list,
  populated, populated stale/offline) and carries `#Preview` fixtures for
  signed-out, empty, offline-cache, overdue, subtasks, truncated,
  list-unavailable, and no-cache, across all three families.
  A saved view's entry (`viewID` set) completes each task in its own list and account (`TaskWidgetEntryContent.completionTarget(for:)`) and has: the view's name and task count in the header, a row's account icon at its end when the view spans accounts, "This view was deleted" with an edit hint, and `.widgetURL` to `taskmenu://widget/view?id=` so a tap anywhere but a circle opens the view.
- `CompleteTaskIntent.swift` - the interactive completion `AppIntent`
  (`openAppWhenRun = false`). Carries `listID`/`taskID` (untrusted, used only for API path/query construction), the widget's
  `accountID` (empty for rows rendered before accounts, which follow the
  list's account), and a display-only `taskTitle`. All
  verification/cascade/refetch/publish logic lives in
  `TaskWidgetCompletionCoordinator` (`TaskMenu/WidgetSupport/`); this file
  only wires that coordinator to `AppIntent` and calls
  `WidgetCenter.shared.reloadTimelines(ofKind:)`/`TaskWidgetChangeSignal().post()`
  after (and only after) the coordinator reports `sharedStateChanged`.
- `Info.plist` - `NSExtensionPointIdentifier` = `com.apple.widgetkit-extension`,
  plus `APP_GROUP_IDENTIFIER`, `KEYCHAIN_ACCESS_GROUP`, and
  `GOOGLE_CLIENT_ID` build-setting placeholders. Deliberately carries no
  `CFBundleURLTypes` / Google redirect scheme — the extension never runs the
  OAuth browser flow.
- `TaskMenuWidget.entitlements` - App Sandbox, outbound network client, the
  shared App Group, and the shared Keychain access group. Nothing else; no
  temporary exceptions, incoming network, or Apple Events.

## Testability boundary

This target hosts `AppIntentTimelineProvider`/`EntityQuery`/`AppIntent`/
SwiftUI types that require `AppIntents`/`WidgetKit`/`SwiftUI`. `TaskMenuTests`
hosts the `TaskMenu` app, not this extension, so nothing declared only here
is visible to a unit test. Every piece of decision logic that needs coverage
therefore lives in a Foundation-only file under `TaskMenu/WidgetSupport/`
(compiled into **both** `TaskMenu` and `TaskMenuWidget`, per `project.yml`'s
directory-glob source entries) and this target's types are thin wrappers
around it:

- `TaskListWidgetProvider` → `TaskWidgetTimelineLoader` (cache read, live
  fetch, error handling) — tested by `TaskMenuTests/TaskWidgetProviderTests.swift`.
- `TaskListEntityQuery` → `TaskWidgetListCatalog` (identity/order/default
  resolution) — also covered by `TaskWidgetProviderTests.swift`.
- `CompleteTaskIntent` → `TaskWidgetCompletionCoordinator` (cache-membership
  verification, completion, child cascade, authoritative refetch/publish) —
  tested by `TaskMenuTests/CompleteTaskIntentTests.swift`.

## Target Boundaries

- `APPLICATION_EXTENSION_API_ONLY: YES`. Only Foundation / Security /
  SwiftUI / WidgetKit / AppIntents-safe code may compile into this target.
- Shared sources come from `TaskMenu/WidgetSupport/` (Foundation/Security
  only — see that folder's `README.md`) plus the individual allow-listed
  files in `scratch/issue-11-desktop-widget/CONTRACT.md`'s "Target
  membership" section: `TaskItem.swift`, `TaskList.swift`,
  `TaskSortOrder.swift`, `TaskOrdering.swift`, `DateFormatting.swift`,
  `SharedConstants.swift`, `KeychainService.swift`, `GoogleAccountKeychain.swift`, `TasksAPIProtocol.swift`,
  `GoogleTasksAPI.swift`, `AccessTokenProviding.swift`,
  `GoogleTokenRefresher.swift`, `WidgetGoogleAccessTokenProvider.swift` — all
  already declared in `project.yml`'s `TaskMenuWidget` target sources.
- Never import `AppState`, anything in `TaskMenu/Views/`,
  `GoogleAuthService`, `DemoTasksAPI`, `DueDateNotificationService`,
  `MetricKitService`, `SoftwareUpdateService`, `StatusBarController`,
  `TaskMenuApp`, `TaskMenuMainMenu`, `Constants`, `MenuBarCounter`, or
  `TaskListPane` into this target.
- The widget UI (`TaskListWidgetView`) never reads Keychain, the App Group
  container, or the network directly — all of that goes through
  `TaskMenu/WidgetSupport/` (`TaskWidgetSnapshotStore`, `TaskWidgetProjection`,
  `TaskWidgetTimelineLoader`, `TaskWidgetCompletionCoordinator`) and the
  Slice 2 token-provider seam.
