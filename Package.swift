// swift-tools-version:6.3
import Foundation
import PackageDescription

// The Ubuntu app only: the Mac and iPhone apps are built from project.yml.
// See TaskMenuUbuntu/README.md.

/// The files shared with the Mac app, one by one as for the iPhone app, so a
/// Mac-only file never slips in.
let sharedFiles = [
    "TaskMenu/Models/AccountAppearance.swift",
    "TaskMenu/Models/AppState+BulkActions.swift",
    "TaskMenu/Models/AppState+WindowPanes.swift",
    "TaskMenu/Models/AppState.swift",
    "TaskMenu/Models/FixedView.swift",
    "TaskMenu/Models/GlobalShortcut.swift",
    "TaskMenu/Models/GoogleAccountList.swift",
    "TaskMenu/Models/GoogleAccounts.swift",
    "TaskMenu/Models/MarkdownParsing.swift",
    "TaskMenu/Models/MenuBarCounter.swift",
    "TaskMenu/Models/PendingEditQueue.swift",
    "TaskMenu/Models/SavedView.swift",
    "TaskMenu/Models/SavedViewStore.swift",
    "TaskMenu/Models/SettingsDefaults.swift",
    "TaskMenu/Models/SettingsSyncModel.swift",
    "TaskMenu/Models/SettingsSyncPresentation.swift",
    "TaskMenu/Models/SettingsText.swift",
    "TaskMenu/Models/SupportCard.swift",
    "TaskMenu/Models/TaskItem.swift",
    "TaskMenu/Models/TaskList.swift",
    "TaskMenu/Models/TaskListDeletionSummary.swift",
    "TaskMenu/Models/TaskListPane.swift",
    "TaskMenu/Models/TaskMoveCommand.swift",
    "TaskMenu/Models/TaskOrdering.swift",
    "TaskMenu/Models/TaskSortOrder.swift",
    "TaskMenu/Models/WindowPaneLayout.swift",
    "TaskMenu/Models/WindowTextScale.swift",
    "TaskMenu/Services/AccessTokenProviding.swift",
    "TaskMenu/Services/AccountKeychainMigration.swift",
    "TaskMenu/Services/AlertService.swift",
    "TaskMenu/Services/DemoTasksAPI.swift",
    "TaskMenu/Services/DueDateNotificationService.swift",
    "TaskMenu/Services/GlobalShortcutServices.swift",
    "TaskMenu/Services/GoogleAccountKeychain.swift",
    "TaskMenu/Services/GoogleAccountStore.swift",
    "TaskMenu/Services/GoogleAuthService.swift",
    "TaskMenu/Services/GoogleTasksAPI.swift",
    "TaskMenu/Services/GoogleTokenRefresher.swift",
    "TaskMenu/Services/KeychainGoogleAccountProvider.swift",
    "TaskMenu/Services/KeychainMigration.swift",
    "TaskMenu/Services/KeychainService.swift",
    "TaskMenu/Services/NetworkPathMonitor.swift",
    "TaskMenu/Services/PendingEditStore.swift",
    "TaskMenu/Services/SettingsSync.swift",
    "TaskMenu/Services/TaskCacheStore.swift",
    "TaskMenu/Services/TasksAPIProtocol.swift",
    "TaskMenu/Services/WidgetGoogleAccessTokenProvider.swift",
    "TaskMenu/TaskWidgetDeepLinkRouting.swift",
    "TaskMenu/Testing/TestingWindowFakes.swift",
    "TaskMenu/Utilities/Constants.swift",
    "TaskMenu/Utilities/DateFormatting.swift",
    "TaskMenu/Utilities/SharedConstants.swift",
    "TaskMenu/Views/MarkdownPreview.swift",
    "TaskMenu/Views/PendingEditPresentation.swift",
    "TaskMenu/Views/TaskDates.swift",
    "TaskMenu/Views/TaskListManagementPresentation.swift",
    "TaskMenu/Views/TaskListPicker.swift",
    "TaskMenu/Views/TaskListSections.swift",
    "TaskMenu/Views/TaskTextLinks.swift",
    "TaskMenu/WidgetSupport/TaskWidgetAccounts.swift",
    "TaskMenu/WidgetSupport/TaskWidgetCompletionCoordinator.swift",
    "TaskMenu/WidgetSupport/TaskWidgetConstants.swift",
    "TaskMenu/WidgetSupport/TaskWidgetDeepLink.swift",
    "TaskMenu/WidgetSupport/TaskWidgetEntryContent.swift",
    "TaskMenu/WidgetSupport/TaskWidgetListCatalog.swift",
    "TaskMenu/WidgetSupport/TaskWidgetNetworkCheck.swift",
    "TaskMenu/WidgetSupport/TaskWidgetPendingCompletionStore.swift",
    "TaskMenu/WidgetSupport/TaskWidgetProjection.swift",
    "TaskMenu/WidgetSupport/TaskWidgetSavedViews.swift",
    "TaskMenu/WidgetSupport/TaskWidgetSnapshot.swift",
    "TaskMenu/WidgetSupport/TaskWidgetSnapshotPublisher.swift",
    "TaskMenu/WidgetSupport/TaskWidgetSnapshotStore.swift",
    "TaskMenu/WidgetSupport/TaskWidgetTimelineLoader.swift",
]

/// The parts of the iPhone app that draw nothing.
let iPhoneFiles = [
    "TaskMenuiOS/TaskDragging.swift", "TaskMenuiOS/TaskEditor.swift", "TaskMenuiOS/TaskRows.swift",
    "TaskMenuiOS/TaskSections.swift",
]

/// The Mac's tests that run on Ubuntu as they are. The others use Mac screens,
/// or are synchronous tests of main actor classes, which XCTest crashes on here.
let sharedTests = [
    "TaskMenuTests/AccountKeychainFixtures.swift",
    "TaskMenuTests/AccountKeychainMigrationTests.swift",
    "TaskMenuTests/AccountTestDoubles.swift",
    "TaskMenuTests/DateFormattingTests.swift",
    "TaskMenuTests/GoogleAccountListUpgradeTests.swift",
    "TaskMenuTests/GoogleAccountStoreTests.swift",
    "TaskMenuTests/GoogleAccountKeychainTests.swift",
    "TaskMenuTests/GoogleTasksAPITests.swift",
    "TaskMenuTests/InMemoryKeychainService.swift",
    "TaskMenuTests/KeychainServiceItemTests.swift",
    "TaskMenuTests/KeychainServiceTests.swift",
    "TaskMenuTests/MockURLProtocol.swift",
    "TaskMenuTests/PendingEditPresentationTests.swift",
    "TaskMenuTests/PendingEditQueueTests.swift",
    "TaskMenuTests/SettingsListTests.swift",
    "TaskMenuTests/TaskCacheStoreTests.swift",
    "TaskMenuTests/TaskItemModelTests.swift",
    "TaskMenuTests/TaskWidgetDeepLinkTests.swift",
    "TaskMenuTests/TaskWidgetPendingCompletionStoreTests.swift",
    "TaskMenuTests/TaskWidgetProjectionTests.swift",
    "TaskMenuTests/TaskWidgetProviderTests.swift",
    "TaskMenuTests/TaskWidgetSnapshotStoreTests.swift",
    "TaskMenuTests/WidgetGoogleAccessTokenProviderTests.swift",
]

/// Apple frameworks the shared files import, on top of what Ubuntu has.
let frameworks = ["AuthenticationServices", "CryptoKit", "Network", "Security", "UserNotifications", "WidgetKit", "os"]
let onLinuxServices: Set = ["CryptoKit", "Network", "Security"]

/// Package builders have no network, so `packaging/source-archive.sh` puts
/// swift-adwaita in the source archive.
let vendored = Context.packageDirectory + "/vendor/swift-adwaita"
let adwaita: Package.Dependency = FileManager.default.fileExists(atPath: vendored + "/Package.swift")
    ? .package(path: vendored)
    : .package(url: "https://github.com/makoni/swift-adwaita.git", exact: "2.2.0")

/// Swift 6.4 takes both for the app's.
let notForUbuntu = ["TaskMenu/Resources/Assets.xcassets", "TaskMenuiOS/Assets.xcassets"]

let package = Package(
    name: "TaskMenuUbuntu",
    products: [.executable(name: "taskmenu", targets: ["TaskMenu"])],
    dependencies: [adwaita],
    targets: [
        .systemLibrary(
            name: "CLinuxServices",
            path: "TaskMenuUbuntu/Shims/CLinuxServices",
            pkgConfig: "libsecret-1",
            providers: [.apt(["libsecret-1-dev"])]
        ),
        .executableTarget(
            name: "TaskMenu",
            dependencies: frameworks.map { .init(stringLiteral: $0) } + [
                .product(name: "Adwaita", package: "swift-adwaita"),
            ],
            path: ".",
            exclude: notForUbuntu,
            sources: sharedFiles + iPhoneFiles + ["TaskMenuUbuntu/Core", "TaskMenuUbuntu/App"],
            // In the program itself, so that no folder has to be found.
            resources: [.embedInCode("TaskMenu/Resources/DefaultViews.txt")]
        ),
        .testTarget(
            name: "TaskMenuTests",
            dependencies: ["TaskMenu"] + frameworks.map { .init(stringLiteral: $0) },
            path: ".",
            exclude: notForUbuntu,
            sources: sharedTests + ["TaskMenuUbuntu/Tests"]
        ),
    ] + frameworks.map { name in
        .target(
            name: name,
            dependencies: onLinuxServices.contains(name) ? ["CLinuxServices"] : [],
            path: "TaskMenuUbuntu/Shims/\(name)"
        )
    },
    swiftLanguageModes: [.v6]
)
