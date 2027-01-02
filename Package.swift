// swift-tools-version:6.3
import Foundation
import PackageDescription

// The shared files come from the Apple apps' repository, in Apple/ at a fixed
// commit. See README.md.

/// The files shared with the Mac app, one by one as for the iPhone app, so a
/// Mac-only file never slips in.
let sharedFiles = [
    "Apple/TaskMenu/Models/AccountAppearance.swift",
    "Apple/TaskMenu/Models/AppState+BulkActions.swift",
    "Apple/TaskMenu/Models/AppState+WindowPanes.swift",
    "Apple/TaskMenu/Models/AppState.swift",
    "Apple/TaskMenu/Models/FixedView.swift",
    "Apple/TaskMenu/Models/GlobalShortcut.swift",
    "Apple/TaskMenu/Models/GoogleAccountList.swift",
    "Apple/TaskMenu/Models/GoogleAccounts.swift",
    "Apple/TaskMenu/Models/MarkdownParsing.swift",
    "Apple/TaskMenu/Models/MenuBarCounter.swift",
    "Apple/TaskMenu/Models/PendingEditQueue.swift",
    "Apple/TaskMenu/Models/SavedView.swift",
    "Apple/TaskMenu/Models/SavedViewStore.swift",
    "Apple/TaskMenu/Models/SettingsDefaults.swift",
    "Apple/TaskMenu/Models/SettingsSyncModel.swift",
    "Apple/TaskMenu/Models/SettingsSyncPresentation.swift",
    "Apple/TaskMenu/Models/SettingsText.swift",
    "Apple/TaskMenu/Models/SupportCard.swift",
    "Apple/TaskMenu/Models/TaskItem.swift",
    "Apple/TaskMenu/Models/TaskList.swift",
    "Apple/TaskMenu/Models/TaskListDeletionSummary.swift",
    "Apple/TaskMenu/Models/TaskListPane.swift",
    "Apple/TaskMenu/Models/TaskMoveCommand.swift",
    "Apple/TaskMenu/Models/TaskOrdering.swift",
    "Apple/TaskMenu/Models/TaskSortOrder.swift",
    "Apple/TaskMenu/Models/WindowPaneLayout.swift",
    "Apple/TaskMenu/Models/WindowTextScale.swift",
    "Apple/TaskMenu/Services/AccessTokenProviding.swift",
    "Apple/TaskMenu/Services/AccountKeychainMigration.swift",
    "Apple/TaskMenu/Services/AlertService.swift",
    "Apple/TaskMenu/Services/DemoTasksAPI.swift",
    "Apple/TaskMenu/Services/DueDateNotificationService.swift",
    "Apple/TaskMenu/Services/GlobalShortcutServices.swift",
    "Apple/TaskMenu/Services/GoogleAccountKeychain.swift",
    "Apple/TaskMenu/Services/GoogleAccountStore.swift",
    "Apple/TaskMenu/Services/GoogleAuthService.swift",
    "Apple/TaskMenu/Services/GoogleTasksAPI.swift",
    "Apple/TaskMenu/Services/GoogleTokenRefresher.swift",
    "Apple/TaskMenu/Services/KeychainGoogleAccountProvider.swift",
    "Apple/TaskMenu/Services/KeychainMigration.swift",
    "Apple/TaskMenu/Services/KeychainService.swift",
    "Apple/TaskMenu/Services/NetworkPathMonitor.swift",
    "Apple/TaskMenu/Services/PendingEditStore.swift",
    "Apple/TaskMenu/Services/SettingsSync.swift",
    "Apple/TaskMenu/Services/TaskCacheStore.swift",
    "Apple/TaskMenu/Services/TasksAPIProtocol.swift",
    "Apple/TaskMenu/Services/WidgetGoogleAccessTokenProvider.swift",
    "Apple/TaskMenu/TaskWidgetDeepLinkRouting.swift",
    "Apple/TaskMenu/Testing/TestingWindowFakes.swift",
    "Apple/TaskMenu/Utilities/Constants.swift",
    "Apple/TaskMenu/Utilities/DateFormatting.swift",
    "Apple/TaskMenu/Utilities/SharedConstants.swift",
    "Apple/TaskMenu/Views/MarkdownPreview.swift",
    "Apple/TaskMenu/Views/PendingEditPresentation.swift",
    "Apple/TaskMenu/Views/TaskDates.swift",
    "Apple/TaskMenu/Views/TaskListManagementPresentation.swift",
    "Apple/TaskMenu/Views/TaskListPicker.swift",
    "Apple/TaskMenu/Views/TaskListSections.swift",
    "Apple/TaskMenu/Views/TaskTextLinks.swift",
    "Apple/TaskMenu/WidgetSupport/TaskWidgetAccounts.swift",
    "Apple/TaskMenu/WidgetSupport/TaskWidgetCompletionCoordinator.swift",
    "Apple/TaskMenu/WidgetSupport/TaskWidgetConstants.swift",
    "Apple/TaskMenu/WidgetSupport/TaskWidgetDeepLink.swift",
    "Apple/TaskMenu/WidgetSupport/TaskWidgetEntryContent.swift",
    "Apple/TaskMenu/WidgetSupport/TaskWidgetListCatalog.swift",
    "Apple/TaskMenu/WidgetSupport/TaskWidgetNetworkCheck.swift",
    "Apple/TaskMenu/WidgetSupport/TaskWidgetPendingCompletionStore.swift",
    "Apple/TaskMenu/WidgetSupport/TaskWidgetProjection.swift",
    "Apple/TaskMenu/WidgetSupport/TaskWidgetSavedViews.swift",
    "Apple/TaskMenu/WidgetSupport/TaskWidgetSnapshot.swift",
    "Apple/TaskMenu/WidgetSupport/TaskWidgetSnapshotPublisher.swift",
    "Apple/TaskMenu/WidgetSupport/TaskWidgetSnapshotStore.swift",
    "Apple/TaskMenu/WidgetSupport/TaskWidgetTimelineLoader.swift",
]

/// The parts of the iPhone app that draw nothing.
let iPhoneFiles = [
    "Apple/TaskMenuiOS/TaskDragging.swift", "Apple/TaskMenuiOS/TaskEditor.swift", "Apple/TaskMenuiOS/TaskRows.swift",
    "Apple/TaskMenuiOS/TaskSections.swift",
]

/// The Mac's tests that run on Linux as they are. The others use Mac screens,
/// or are synchronous tests of main actor classes, which XCTest crashes on here.
let sharedTests = [
    "Apple/TaskMenuTests/AccountKeychainFixtures.swift",
    "Apple/TaskMenuTests/AccountKeychainMigrationTests.swift",
    "Apple/TaskMenuTests/AccountTestDoubles.swift",
    "Apple/TaskMenuTests/DateFormattingTests.swift",
    "Apple/TaskMenuTests/GoogleAccountListUpgradeTests.swift",
    "Apple/TaskMenuTests/GoogleAccountStoreTests.swift",
    "Apple/TaskMenuTests/GoogleAccountKeychainTests.swift",
    "Apple/TaskMenuTests/GoogleTasksAPITests.swift",
    "Apple/TaskMenuTests/InMemoryKeychainService.swift",
    "Apple/TaskMenuTests/KeychainServiceItemTests.swift",
    "Apple/TaskMenuTests/KeychainServiceTests.swift",
    "Apple/TaskMenuTests/MockURLProtocol.swift",
    "Apple/TaskMenuTests/PendingEditPresentationTests.swift",
    "Apple/TaskMenuTests/PendingEditQueueTests.swift",
    "Apple/TaskMenuTests/SettingsListTests.swift",
    "Apple/TaskMenuTests/TaskCacheStoreTests.swift",
    "Apple/TaskMenuTests/TaskItemModelTests.swift",
    "Apple/TaskMenuTests/TaskWidgetDeepLinkTests.swift",
    "Apple/TaskMenuTests/TaskWidgetPendingCompletionStoreTests.swift",
    "Apple/TaskMenuTests/TaskWidgetProjectionTests.swift",
    "Apple/TaskMenuTests/TaskWidgetProviderTests.swift",
    "Apple/TaskMenuTests/TaskWidgetSnapshotStoreTests.swift",
    "Apple/TaskMenuTests/WidgetGoogleAccessTokenProviderTests.swift",
]

/// Apple frameworks the shared files import, on top of what Linux has.
let frameworks = ["AuthenticationServices", "CryptoKit", "Network", "Security", "UserNotifications", "WidgetKit", "os"]
let onLinuxServices: Set = ["CryptoKit", "Network", "Security"]

/// Package builders have no network, so `packaging/source-archive.sh` puts
/// swift-adwaita in the source archive.
let vendored = Context.packageDirectory + "/vendor/swift-adwaita"
let adwaita: Package.Dependency = FileManager.default.fileExists(atPath: vendored + "/Package.swift")
    ? .package(path: vendored)
    : .package(url: "https://github.com/makoni/swift-adwaita.git", exact: "2.2.0")

/// Swift 6.4 takes both for the app's.
let notForLinux = ["Apple/TaskMenu/Resources/Assets.xcassets", "Apple/TaskMenuiOS/Assets.xcassets"]

let package = Package(
    name: "TaskMenuLinux",
    products: [.executable(name: "taskmenu", targets: ["TaskMenu"])],
    dependencies: [adwaita],
    targets: [
        .systemLibrary(
            name: "CLinuxServices",
            path: "Shims/CLinuxServices",
            pkgConfig: "libsecret-1",
            providers: [.apt(["libsecret-1-dev"])]
        ),
        .executableTarget(
            name: "TaskMenu",
            dependencies: frameworks.map { .init(stringLiteral: $0) } + [
                .product(name: "Adwaita", package: "swift-adwaita"),
            ],
            path: ".",
            exclude: notForLinux,
            sources: sharedFiles + iPhoneFiles + ["Core", "App"],
            // In the program itself, so that no folder has to be found.
            resources: [.embedInCode("Apple/TaskMenu/Resources/DefaultViews.txt")]
        ),
        .testTarget(
            name: "TaskMenuTests",
            dependencies: ["TaskMenu"] + frameworks.map { .init(stringLiteral: $0) },
            path: ".",
            exclude: notForLinux,
            sources: sharedTests + ["Tests"]
        ),
    ] + frameworks.map { name in
        .target(
            name: name,
            dependencies: onLinuxServices.contains(name) ? ["CLinuxServices"] : [],
            path: "Shims/\(name)"
        )
    },
    swiftLanguageModes: [.v6]
)
