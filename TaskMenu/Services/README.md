# Services

Services isolate external systems and side effects from views. Keep protocols narrow and inject concrete implementations through `AppState` or service initializers.

## Files

- `GoogleAuthService.swift` - `@MainActor` OAuth 2.0 PKCE flow, web-auth callback parsing, token exchange/revocation, Keychain-backed token loading, and signed-in account email loading. Conforms to `AccessTokenProviding`. On `init`, runs `KeychainMigration` to move any legacy-location tokens into the shared Keychain access group (a safe no-op when unsigned/no group is resolved), and holds both the current-location `keychain` (shared group when resolved) and the always-legacy `legacyKeychain` so `signOut()`/`disconnect()` clear both locations.
- `GoogleTasksAPI.swift` - `actor` REST client for Google Tasks lists, tasks, subtask creation, updates, deletes, pagination, and status-only completion (`setTaskCompleted`). Depends on `any AccessTokenProviding` rather than the concrete `GoogleAuthService`; a convenience `init(authService:)` keeps existing call sites (e.g. `AppState`) compiling.
- `TasksAPIProtocol.swift` - async API contract used by `AppState`, production API code, demo/testing fakes, and unit-test doubles. `setTaskCompleted(listId:taskId:)` has a default implementation (fetch, mark completed, `updateTask`) so conformers that don't override it — `DemoTasksAPI`, the `--testing-window` fake, and test doubles — keep compiling and behaving correctly unmodified; `GoogleTasksAPI` overrides it with a real status-only PATCH.
- `AccessTokenProviding.swift` - narrow `Sendable` async token protocol (`func validAccessToken() async throws -> String`) consumed by `GoogleTasksAPI`. Foundation-only so it compiles into `TaskMenuWidget`. `GoogleAuthService` (interactive, app) and `WidgetGoogleAccessTokenProvider` (refresh-only, extension) both conform.
- `GoogleTokenRefresher.swift` - extension-safe (Foundation only) refresh-token request building and response/error policy shared by `GoogleAuthService` and `WidgetGoogleAccessTokenProvider`, so the "definitive rejection" rule (`invalid_grant`/`invalid_client` on 400/401 clears credentials; 429/5xx/decode/network failures preserve them) lives in exactly one place.
- `WidgetGoogleAccessTokenProvider.swift` - `actor`, refresh-only `AccessTokenProviding` for `TaskMenuWidget`. Reads/writes the shared Keychain access group only (never the legacy location — migration is the containing app's job), coalesces concurrent same-process refreshes, preserves the existing refresh token when Google omits a replacement, and never presents UI.
- `GoogleAccountKeychain.swift` - Foundation-only (shared to `TaskMenuWidget`) per-account OAuth items: `GoogleCredentialLocation` (`.pending` = the unqualified keys, `.account(id)` = keys suffixed `.<id>`), `GoogleAccountIndex` (ordered account IDs plus the default, JSON in the `account_index` item), `activeLocation()` (an unqualified sign-in with a refresh token first, then the index default), `email(of:)` (for the widget's account choices), `expireTokens(of:)` (tokens only), and `removeAccount`/`clear`/`clearActiveCredentials`, which never touch another account. Every item goes through the injected `KeychainServiceProtocol`, so the location rules below apply unchanged.
- `AccountKeychainMigration.swift` - app-only, run by `GoogleAuthService.init` after `KeychainMigration` and again once a pending sign-in's profile carries its account ID. Copies the unqualified items under the account (read back; the unqualified set replaces the account's items as a whole, since it is only ever newer), adds the account to the index (read back), then deletes the unqualified refresh token first and the rest after. Resumable after a crash between any two writes, a no-op when signed out or already migrated, and leaves the unqualified items untouched on any write or read-back failure.
- `KeychainMigration.swift` - one-time coordinator that copies OAuth Keychain items from the app's legacy default location to the shared access group, with explicit per-key states (`KeychainItemMigrationState`) rather than logic buried in query construction. Verifies each shared write by reading it back before deleting the legacy copy; shared copies always win when both exist. Not part of the `TaskMenuWidget` target — migration is exclusively the containing app's responsibility.
- `DemoTasksAPI.swift` - `actor` in-memory sample data (Today/Work/Personal) backing demo mode; no network, no credentials, and mutations are discarded when the demo ends; `createTaskList` appends an in-memory list that lasts for the demo session, and `moveTask` honors `destinationListId` by moving the task tree between its in-memory lists (`tasksMovingTaskTree`), first among the destination's root tasks. Seeded positions use Google's 20-digit zero-padded format, and `createTask` mirrors the real API by storing the new task first among its siblings with the group renumbered (`tasksWithCreatedTask(_:in:)`), so demo mode reproduces the stale-position ordering the live account shows.
- `GitHubUpdateChecker.swift` - GitHub Releases latest-version lookup, semantic-version comparison, and the update-check protocol used by Settings and launch alerts. Also holds `DisabledUpdateChecker` for Mac App Store builds and the `--testing-window` fakes. `GitHubUpdateChecker` is wrapped in `#if !APP_STORE_BUILD`.
- `KeychainService.swift` - Sendable wrapper around Security framework item CRUD. An explicit `accessGroup` targets only that group in the data-protection keychain (device-only accessibility); no group targets only the file-based login keychain used by the released pre-widget app. Never issue an unqualified data-protection query: omitting the access group searches every accessible group, so legacy cleanup could delete shared credentials. Only `KeychainMigration` moves items between these disjoint locations. Shared to `TaskMenuWidget`.
- `TaskCacheStore.swift` - `TaskCacheSnapshot` (schema version, account email, save time, task lists, fully fetched tasks per list), the synchronous `TaskCacheStoring` protocol, `NoOpTaskCacheStore` (the `AppState` default for tests and `--testing-window`), and `FileTaskCacheStore`, one atomically written JSON file per Google account under `Caches/<bundle id>/`: `TaskCache.<account ID>.json` (never the email; an ID that is not a plain Google account ID is refused), with `TaskCache.json` (`accountID: nil`) the single file saved before accounts. `clear(accountID:)` removes one account's file, `clearAll()` every one. The protocol's default per-account calls map `nil` to the single-file `load()`/`save(_:)`/`clear()`, so test doubles that know only one file keep working. Corrupt, unreadable, or newer-schema files load as nil and are removed. Only the production `AppState()` in `TaskMenuAppDelegate` passes a `FileTaskCacheStore`.
- `PendingEditStore.swift` - `PendingEditSnapshot` (schema version, account email, queue, conflicts), the synchronous `PendingEditStoring` protocol, `NoOpPendingEditStore` (the `AppState` default), and `FilePendingEditStore`, one atomically written `PendingEdits.<account ID>.json` per Google account under `Application Support/<bundle id>/` (not Caches: it holds edits Google has not received), with the same naming, `nil` single-file, `clear(accountID:)` and `clearAll()` rules as `FileTaskCacheStore`. Corrupt or newer-schema files load as nil and are removed.
- `NetworkPathMonitor.swift` - `NetworkPathMonitoring` (the `AppState` seam), `SystemNetworkPathMonitor` (forwards a `NetworkPathSource` to the main actor, drops repeats, nothing after `stop()`), and `NWPathNetworkSource` over `NWPathMonitor`; only `.satisfied` counts as usable. A usable path does not prove Google is reachable, so `AppState` also treats a failed request as offline.
- `DueDateNotificationService.swift` - UserNotifications abstraction and due-date reminder syncing.
- `KeychainGoogleAccountProvider.swift` - app-only `GoogleAccountProviding` over `GoogleAccountKeychain`: a `GoogleAuthService` per stored account (`startingLocation: .account(id)`, no migrations), Add Account (`signIn(selectAccount: true)` on the unqualified keys, then `AccountKeychainMigration` moves it under its account), removal through `disconnect()`, and the index order and default.
- `GlobalHotKeyService.swift` - `GlobalHotKeyRegistering` (one system-wide hot key at a time; a failed `register` keeps the current one) and `CarbonGlobalHotKeyService`, which uses Carbon `RegisterEventHotKey`: it works in the sandbox without Accessibility permission. Injected into `AppState` (`globalHotKeys:`); tests use `FakeGlobalHotKeyService`.
- `SystemShortcutService.swift` - `SystemShortcutChecking` and `CarbonSystemShortcuts`: the enabled macOS keyboard shortcuts from Carbon `CopySymbolicHotKeys`, plus a built-in list of common defaults (⌘Space, ⌃⌥Space, ⌘Tab, ⇧⌘3/4/5, …). macOS takes these before any app even when `RegisterEventHotKey` succeeds, so `AppState` refuses them as "Used by macOS". Tests inject `FakeSystemShortcuts`.
- `ActivationPolicyControlling.swift` - the one-method protocol `NSApplication` conforms to, so the resizable window's Dock/⌘Tab switching is testable (`FakeActivationPolicy`).
- `MetricKitService.swift` - local persistence of delivered and past MetricKit payloads.

## OAuth And Token Handling

- `GoogleAuthService` stays on the main actor because `ASWebAuthenticationSession` and presentation context are UI-facing.
- Store access tokens, refresh tokens, expiration, and signed-in account display metadata in Keychain through `KeychainServiceProtocol`. New writes always go to the current-location `keychain` (the shared access group in signed builds).
- `validAccessToken()` is the gateway for API calls, declared by `AccessTokenProviding`. Do not let API clients read token properties directly.
- Refresh-token request building and the definitive-rejection policy live in `GoogleTokenRefresher`, not in `GoogleAuthService` itself, so `WidgetGoogleAccessTokenProvider` shares the identical policy.
- `GoogleAuthService` creates its token refresher lazily on the first refresh, so constructing it with in-memory storage does not require OAuth configuration. Testing-window launches inject both Keychain locations and a disabled migration coordinator.
- Reject an explicit token-exchange `scope` that omits full Google Tasks access before saving credentials or loading the profile. When `scope` is omitted, the Tasks API remains the permission guard.
- Load the signed-in account email through Google's OpenID Connect userinfo endpoint after requesting `openid email`.
- Callback parsing must validate scheme, path, state, Google error responses, and non-empty authorization code.

## Shared Keychain And Migration

- The released pre-widget app has no `application-identifier` entitlement, so data-protection writes fell back to the file-based login keychain. That file-based location is the migration source. Legacy operations must never query the data-protection keychain without an access-group restriction: such queries can match shared credentials even though they omit the group's name.
- `KeychainMigration` copies each known key (access token, refresh token, expiration, account profile) from that legacy location to the shared access group resolved from `SharedConstants.keychainAccessGroup`, verifying with a read-back before deleting the legacy copy. It is a safe no-op whenever the shared group is unresolved (unsigned dev/CI builds), and idempotent/resumable across a crash between any two item writes.
- `GoogleAuthService.init` runs migration automatically before loading tokens. `signOut()`/`disconnect()` clear the signed-in account's items and index entry, any unqualified items, and the `legacyKeychain` location, so an old token can never resurrect a session; other accounts are left alone.
- Once the shared location has an account index, `KeychainMigration` only deletes legacy items: copying one to an unqualified shared key would make a stale token look like a newer sign-in.
- `WidgetGoogleAccessTokenProvider` only ever reads/writes the shared group; it has no reference to a legacy-location `KeychainServiceProtocol` at all.
- Account migration runs on whichever location `keychain` is: the shared group in signed builds, the legacy login keychain in unsigned dev/CI builds.

## Accounts

- Each Google account's access token, refresh token, expiry and profile live under keys suffixed with its stable Google account ID (the OpenID `sub` from userinfo, never the email), e.g. `refresh_token.<sub>`. The `account_index` item lists the account IDs in order and the default one. The app uses every account in the index (see `TaskMenu/Models/README.md`, "Accounts"); the widget still uses only the default one.
- A sign-in whose account ID is not known yet lives under the unqualified keys (`.pending`) and is the active location until migrated. New sign-ins are saved there, then moved once `refreshAccountProfile()` returns a profile with `sub`.
- Profiles saved before accounts have no `sub`. `validAccessToken()` then looks it up from userinfo once (the token it returns is unchanged, and a failed lookup never fails the call), and retries a failed lookup no sooner than five minutes later (clock injected as `now`). A sign-in with no stored profile at all stays pending until the next `refreshAccountProfile()`; it works exactly as before meanwhile.
- `WidgetGoogleAccessTokenProvider(accountID:)` uses the widget's chosen account, or resolves `activeLocation()` on every call when it has none. On a definitive rejection it expires only that account's tokens (`GoogleAccountKeychain.expireTokens(of:)`), keeping its profile and index entry as the app does, or clears the unqualified items. The widget's timeline and completion paths do the same through `TaskWidgetAccounts.handleRejection`.
- Downgrading to a release from before accounts finds no unqualified items and shows the sign-in screen.
- `GoogleAuthService(startingLocation:)` opens one given location without running either migration: how `KeychainGoogleAccountProvider` opens each stored account, and `.pending` for an account being added.
- `signIn(selectAccount: true)` sends `prompt=consent select_account`, so Google shows its account chooser (Add Account); a normal sign-in keeps `prompt=consent`.
- `signOut()` clears its own location only. `signOut(includingPendingSignIn: true)`, used by the app's global Sign Out and Disconnect, also clears the unqualified items.
- A definitive refresh rejection on an account deletes that account's tokens but keeps its profile and index entry, so the app can show it as needing to sign in again. A pending sign-in is signed out as before.
- The index is encoded with sorted keys, so the same index always gives the same bytes.

## Google Tasks API

- Keep `GoogleTasksAPI` actor-isolated and conforming to `TasksAPIProtocol`.
- Use typed model decoding for responses. Avoid hand-parsing JSON except for small request bodies where the current code already uses dictionaries.
- Map structured 403 scope errors (`ACCESS_TOKEN_SCOPE_INSUFFICIENT` or legacy global `insufficientPermissions`) to `APIError.insufficientScope`; preserve other 403 responses as server errors. `AppState` clears the unusable session and asks the user to grant Tasks access.
- Preserve pagination for `listTasks` and `listTaskLists`; both loop on `nextPageToken` with `maxResults=100`.
- `createTaskList(title:)` posts `{"title": …}` to `/users/@me/lists` and decodes the returned `TaskList`.
- `listTasks` does not request assigned tasks with `showAssigned` today. Add that intentionally if assigned Workspace tasks become product scope.
- Subtask creation uses the optional `parent` query parameter on `createTask`.
- `moveTask` posts to the `/move` endpoint with optional `parent` and `previous` query parameters; omitting `parent` moves the task to the top level and omitting `previous` places it first among its siblings. The optional `destinationListId` becomes the `destinationTasklist` query parameter, moving the task out of `listId`; `parent`/`previous` then refer to the destination list. Google rejects moving recurring tasks between lists; that error surfaces through `errorMessage`. The four-argument overload in the protocol extension is the same-list move.
- For task updates, send nullable `notes` and `due` values when clearing fields.
- `setTaskCompleted(listId:taskId:)` sends a PATCH whose body contains only `{"status": "completed"}` and returns the decoded, authoritative `TaskItem` — used by the widget's completion intent so it never needs notes or a full task payload.

## Notifications And Metrics

- Due-date notifications are list-scoped using `DueDateNotificationService.identifier(forTaskID:listID:accountID:)`: `<prefix>.<accountID>.<listID>.<taskID>` for a list with an account, `<prefix>.<listID>.<taskID>` otherwise. A list with an account also owns the identifiers from before accounts: sync replaces such a pending reminder and treats a delivered or recorded one as already fired, and `removeNotifications(forTaskIDs:inListID:)` removes both forms.
- `syncNotifications(for:in:accountName:)` adds the account in parentheses to the reminder text when given; `AppState` gives it only with two or more accounts. The two-argument form passes nil.
- Notification sync removes stale pending notifications for the active list; delivered notifications are removed only for tasks that are completed, gone, or no longer dated — never for still-incomplete overdue tasks. Sync work is serialized internally (FIFO), and at most 60 requests are scheduled per sync (soonest fire dates first) to stay under the system's 64-pending cap.
- Reminder timing is 9 AM local time for future due dates, or an immediate short interval when today's 9 AM has passed.
- MetricKit payloads are written under Application Support. Leave upload behavior unimplemented unless privacy and consent are explicitly handled.

## Update Checks

- `GitHubUpdateChecker` checks the public latest GitHub release endpoint and returns an update only when the release tag is valid `x.y.z` semver and newer than the bundle short version. An unparseable release tag throws (surfaced as a failed check); an unparseable current version returns nil so dev builds do not show a permanent failure. The app re-checks on a 24-hour loop while running.
- `AppState` owns the automatic-check preference, 24-hour throttle, last-check timestamp, and last-alerted version.
- Keep update checks read-only and unauthenticated. Opening the GitHub release page is user-initiated from settings or the launch alert.
- The `AppStore` configuration defines `APP_STORE_BUILD`, which compiles out `GitHubUpdateChecker` and `Constants.githubLatestReleaseURL`; `AppState` falls back to `DisabledUpdateChecker` there.

## Demo Mode

- `AppState.enterDemoMode()` swaps `api` from the account-backed client to `DemoTasksAPI` and marks the session signed in; `exitDemoMode()` restores the live client. `authService` is never touched, so stored credentials survive a demo session.
- Demo mode is entered only from the signed-out screen. Stored tokens make `authService.isSignedIn` true, which blocks entry by design.
- Notification syncing is suppressed while in demo mode, so sample due dates never schedule real reminders.

## Testing Hooks

- Prefer protocol injection over conditional production logic.
- Use test doubles for keychain, web authentication, URL loading, update checking, and notification center behavior.
- The `--testing-window` fake Tasks API lives in `TaskMenuApp.swift` and implements `createTaskList` and cross-list `moveTask` in memory like `DemoTasksAPI`; keep production services injectable instead of adding testing-window branches here.
