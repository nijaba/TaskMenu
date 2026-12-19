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

/// Records activation-policy changes instead of applying them.
@MainActor
final class FakeActivationPolicy: ActivationPolicyControlling {
    private(set) var policies: [NSApplication.ActivationPolicy] = []

    func setActivationPolicy(_ activationPolicy: NSApplication.ActivationPolicy) -> Bool {
        policies.append(activationPolicy)
        return true
    }
}

/// Stands in for the window server: the test sets the front app's top
/// window and calls `fire()` as macOS would on a change.
@MainActor
final class FakeFrontAppWindowProvider: FrontAppWindowProviding {
    var frontWindow: NSRect?
    private(set) var isObserving = false
    private var onChange: (@MainActor () -> Void)?

    func frontAppWindowFrame() -> NSRect? { frontWindow }

    func startObserving(_ onChange: @escaping @MainActor () -> Void) {
        isObserving = true
        self.onChange = onChange
    }

    func stopObserving() {
        isObserving = false
        onChange = nil
    }

    func fire() { onChange?() }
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
