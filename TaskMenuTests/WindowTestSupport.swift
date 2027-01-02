import AppKit
import XCTest
@testable import TaskMenu

/// Records registrations instead of touching the system; `failing` makes
/// `register` refuse a shortcut, as Carbon does when another app holds it.
@MainActor
final class FakeGlobalHotKeyService: GlobalHotKeyRegistering {
    private(set) var registered: GlobalShortcut?
    private(set) var registerCalls: [GlobalShortcut] = []
    private(set) var unregisterCount = 0
    var failing: Set<String> = []
    private var onPress: (@MainActor () -> Void)?

    func register(_ shortcut: GlobalShortcut, onPress: @escaping @MainActor () -> Void) -> Bool {
        registerCalls.append(shortcut)
        guard !failing.contains(shortcut.displayString) else { return false }
        registered = shortcut
        self.onPress = onPress
        return true
    }

    func unregister() {
        unregisterCount += 1
        registered = nil
        onPress = nil
    }

    func press() {
        onPress?()
    }
}

/// macOS shortcuts for tests, so they never depend on this Mac's settings.
@MainActor
final class FakeSystemShortcuts: SystemShortcutChecking {
    var reserved: [GlobalShortcut] = []

    func isReservedBySystem(_ shortcut: GlobalShortcut) -> Bool {
        reserved.contains { $0.keyCode == shortcut.keyCode && $0.modifiers == shortcut.modifiers }
    }
}

/// Isolated defaults suite for one test.
final class IsolatedDefaults {
    let suiteName = "dev.crazytan.TaskMenu.tests.window.\(UUID().uuidString)"
    let defaults: UserDefaults

    init() {
        defaults = UserDefaults(suiteName: suiteName) ?? .standard
        defaults.removePersistentDomain(forName: suiteName)
    }

    func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
    }
}

@MainActor
enum WindowTestSupport {
    static func makeState(
        userDefaults: UserDefaults,
        globalHotKeys: any GlobalHotKeyRegistering = FakeGlobalHotKeyService(),
        systemShortcuts: any SystemShortcutChecking = FakeSystemShortcuts()
    ) -> AppState {
        AppState(
            authService: GoogleAuthService(keychain: InMemoryKeychainService()),
            api: DemoTasksAPI(),
            userDefaults: userDefaults,
            dueDateNotificationService: TestDueDateNotificationService(),
            globalHotKeys: globalHotKeys,
            systemShortcuts: systemShortcuts
        )
    }

    /// Signed in on the demo lists, primary pane on "Today".
    static func makeSignedInState(userDefaults: UserDefaults) async -> AppState {
        let state = makeState(userDefaults: userDefaults)
        state.isSignedIn = true
        await state.loadTaskLists()
        return state
    }

    static func settle() async {
        for _ in 0..<20 {
            await Task.yield()
            try? await Task.sleep(nanoseconds: 5_000_000)
        }
    }

    static func descendants<T: NSView>(of type: T.Type, in view: NSView) -> [T] {
        var found: [T] = []
        if let match = view as? T { found.append(match) }
        for subview in view.subviews {
            found += descendants(of: type, in: subview)
        }
        return found
    }

    /// Ticks the task open in `editor`, which takes its row out of `list`, and
    /// undoes it: the row is back and selected.
    static func assertUndoneTickSelectsTheRow(
        of editor: TaskDetailAppKitViewController, in list: TaskListAppKitViewController,
        file: StaticString = #filePath, line: UInt = #line
    ) async {
        func wait(_ what: String, until condition: () -> Bool) async {
            let deadline = Date().addingTimeInterval(3)
            while !condition() {
                guard Date() < deadline else { return XCTFail("timed out waiting for \(what)", file: file, line: line) }
                try? await Task.sleep(nanoseconds: 10_000_000)
            }
        }
        XCTAssertEqual(list.selectedTaskIDs, [editor.taskID], file: file, line: line)
        editor.toggleDone()
        await wait("the row to leave") { list.outlivesRow(editor) && list.selectedTaskIDs.isEmpty }
        editor.toggleDone()
        await wait("the row to be selected again") { list.selectedTaskIDs == [editor.taskID] }
        await settle()
        XCTAssertFalse(editor.titleField.isCrossedOut, file: file, line: line)
        XCTAssertEqual(list.selectedTaskIDs, [editor.taskID], file: file, line: line)
    }

    /// The circle and the title together span `width`; the title has the rest
    /// of it after the circle and the 6 pt gap.
    static func assertTitleRow(
        of editor: TaskDetailAppKitViewController, spans width: CGFloat, file: StaticString = #filePath, line: UInt = #line
    ) throws {
        let circle = try XCTUnwrap(editor.doneCircle, file: file, line: line)
        let row = try XCTUnwrap(editor.titleField.superview, file: file, line: line)
        XCTAssertEqual(row.frame.width, width, accuracy: 0.5, file: file, line: line)
        XCTAssertEqual(circle.frame.minX, 0, accuracy: 0.5, file: file, line: line)
        XCTAssertEqual(editor.titleField.frame.minX, circle.frame.maxX + 6, accuracy: 0.5, file: file, line: line)
        XCTAssertEqual(editor.titleField.frame.maxX, width, accuracy: 0.5, file: file, line: line)
    }

    static func button(labeled label: String, in view: NSView) -> NSButton? {
        descendants(of: NSButton.self, in: view).first { $0.accessibilityLabel() == label }
    }

    static func view(identifier: String, in view: NSView) -> NSView? {
        descendants(of: NSView.self, in: view).first { $0.identifier?.rawValue == identifier }
    }

    static func listControllers(in controller: NSViewController) -> [TaskListAppKitViewController] {
        controller.children.compactMap { $0 as? TaskListAppKitViewController }
    }
}
