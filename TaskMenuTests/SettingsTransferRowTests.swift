import AppKit
import XCTest
@testable import TaskMenu

/// The "Export Settings" and "Import Settings…" buttons in Settings › General:
/// export copies the JSON to the (injected) pasteboard and confirms; import
/// opens a sheet in the settings window, pre-filled from the pasteboard, that
/// previews the change and applies it through `AppState`.
@MainActor
final class SettingsTransferRowTests: XCTestCase {
    private var userDefaults: UserDefaults!
    private var suiteName: String!
    private var pasteboard: NSPasteboard!

    override func setUp() async throws {
        suiteName = "dev.crazytan.TaskMenu.tests.settingstransferrow.\(UUID().uuidString)"
        userDefaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        userDefaults.removePersistentDomain(forName: suiteName)
        // A private pasteboard so the tests never clobber the developer's clipboard.
        pasteboard = NSPasteboard(name: NSPasteboard.Name("dev.crazytan.TaskMenu.tests.\(UUID().uuidString)"))
        pasteboard.clearContents()
    }

    override func tearDown() async throws {
        pasteboard.releaseGlobally()
        pasteboard = nil
        userDefaults.removePersistentDomain(forName: suiteName)
        userDefaults = nil
        suiteName = nil
    }

    private func makeAppState() -> AppState {
        AppState(
            authService: GoogleAuthService(keychain: InMemoryKeychainService()),
            userDefaults: userDefaults,
            dueDateNotificationService: TestDueDateNotificationService()
        )
    }

    func testExportButtonCopiesSettingsJSONAndConfirms() throws {
        let appState = makeAppState()
        appState.menuBarCounterMode = .dueToday
        let controller = SettingsWindowController(
            appState: appState,
            pasteboard: pasteboard,
            now: { Date(timeIntervalSince1970: 1_767_323_045) }
        )
        defer { controller.window?.close() }
        let content = try XCTUnwrap(controller.window?.contentViewController)
        content.loadViewIfNeeded()
        controller.select(.sync)

        let export = try XCTUnwrap(button(titled: "Export Settings", in: content.view))
        XCTAssertTrue(export.sendAction(export.action, to: export.target))

        let copied = try XCTUnwrap(pasteboard.string(forType: .string))
        let imported = try SettingsTransfer.parse(copied)
        XCTAssertEqual(imported.app, appState.currentAppSettings)
        XCTAssertTrue(copied.contains("2026-01-02T03:04:05Z"))
        XCTAssertNotNil(label(containing: "Settings copied to the clipboard", in: content.view))
    }

    func testImportButtonOpensPrefilledPreviewSheetAndApplyUpdatesAppState() async throws {
        let appState = makeAppState()
        let file = """
        {"format": "TaskMenu settings", "version": 1, "app": {"reduceTransparency": true, "fontSize": 2}}
        """
        pasteboard.clearContents()
        pasteboard.setString(file, forType: .string)
        let controller = SettingsWindowController(appState: appState, pasteboard: pasteboard)
        defer { controller.window?.close() }
        let content = try XCTUnwrap(controller.window?.contentViewController)
        content.loadViewIfNeeded()
        controller.select(.sync)

        let importButton = try XCTUnwrap(button(titled: "Import Settings…", in: content.view))
        XCTAssertTrue(importButton.sendAction(importButton.action, to: importButton.target))

        // Opens inside the settings window, not as a new app window.
        let sheet = try XCTUnwrap(content.children.compactMap { $0.presentedViewControllers?.first }.first)
        sheet.loadViewIfNeeded()
        let textView = try XCTUnwrap(textView(in: sheet.view))
        XCTAssertEqual(textView.string, file)
        XCTAssertNotNil(label(containing: "Will change: Reduce transparency: Off → On", in: sheet.view))
        XCTAssertNotNil(label(containing: "Skipped: app.fontSize (unknown setting)", in: sheet.view))
        // Nothing is applied before Apply.
        XCTAssertFalse(appState.reduceTransparency)

        let apply = try XCTUnwrap(button(titled: "Apply", in: sheet.view))
        XCTAssertTrue(apply.isEnabled)
        XCTAssertTrue(apply.sendAction(apply.action, to: apply.target))

        XCTAssertTrue(appState.reduceTransparency)
        XCTAssertTrue(userDefaults.bool(forKey: Constants.UserDefaults.reduceTransparencyKey))
    }

    func testImportSheetShowsErrorAndDisablesApplyForInvalidText() throws {
        let appState = makeAppState()
        pasteboard.clearContents()
        pasteboard.setString("not json", forType: .string)
        let controller = SettingsWindowController(appState: appState, pasteboard: pasteboard)
        defer { controller.window?.close() }
        let content = try XCTUnwrap(controller.window?.contentViewController)
        content.loadViewIfNeeded()
        controller.select(.sync)

        let importButton = try XCTUnwrap(button(titled: "Import Settings…", in: content.view))
        XCTAssertTrue(importButton.sendAction(importButton.action, to: importButton.target))

        let sheet = try XCTUnwrap(content.children.compactMap { $0.presentedViewControllers?.first }.first)
        sheet.loadViewIfNeeded()
        let apply = try XCTUnwrap(button(titled: "Apply", in: sheet.view))
        XCTAssertFalse(apply.isEnabled)
        XCTAssertNotNil(label(containing: SettingsTransferError.invalidJSON.message, in: sheet.view))
    }

    // MARK: View lookup

    private func button(titled title: String, in view: NSView) -> NSButton? {
        if let button = view as? NSButton, !(button is NSPopUpButton), button.title == title {
            return button
        }
        for subview in view.subviews {
            if let found = button(titled: title, in: subview) { return found }
        }
        return nil
    }

    private func textView(in view: NSView) -> NSTextView? {
        if let textView = view as? NSTextView { return textView }
        for subview in view.subviews {
            if let found = textView(in: subview) { return found }
        }
        return nil
    }

    private func label(containing text: String, in view: NSView) -> NSTextField? {
        guard !text.isEmpty else { return nil }
        if let field = view as? NSTextField, field.stringValue.contains(text) { return field }
        for subview in view.subviews {
            if let found = label(containing: text, in: subview) { return found }
        }
        return nil
    }
}
