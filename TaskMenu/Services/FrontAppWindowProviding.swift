import AppKit

/// Reports the top window of the app in front, so the floating task window
/// can step behind another app's maximized window.
@MainActor
protocol FrontAppWindowProviding: AnyObject {
    /// The frame, in AppKit screen coordinates, of the frontmost app's top
    /// window; nil while TaskMenu itself is in front or the app shows none.
    func frontAppWindowFrame() -> NSRect?
    /// Calls `onChange` whenever the frontmost app or its window may have
    /// changed, until `stopObserving()`.
    func startObserving(_ onChange: @escaping @MainActor () -> Void)
    func stopObserving()
}

/// The real provider: the window list from the window server (frames and
/// owners need no Screen Recording permission), refreshed when another app
/// comes to the front and once a second, since macOS sends no notice when
/// another app's window is zoomed or tiled.
@MainActor
final class SystemFrontAppWindowProvider: FrontAppWindowProviding {
    static let pollInterval: TimeInterval = 1

    private var activationObserver: NSObjectProtocol?
    private var timer: Timer?

    func frontAppWindowFrame() -> NSRect? {
        guard let app = NSWorkspace.shared.frontmostApplication,
              app.processIdentifier != ProcessInfo.processInfo.processIdentifier,
              let primaryHeight = NSScreen.screens.first?.frame.height,
              let windows = CGWindowListCopyWindowInfo(
                  [.optionOnScreenOnly, .excludeDesktopElements],
                  kCGNullWindowID
              ) as? [[String: Any]]
        else { return nil }

        // Front to back; the first normal-level window of the app is its top one.
        for info in windows {
            guard (info[kCGWindowOwnerPID as String] as? Int32) == app.processIdentifier,
                  (info[kCGWindowLayer as String] as? Int) == 0,
                  let bounds = info[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: bounds as CFDictionary),
                  rect.width >= 50, rect.height >= 50
            else { continue }
            return Self.appKitFrame(windowServerBounds: rect, primaryScreenHeight: primaryHeight)
        }
        return nil
    }

    func startObserving(_ onChange: @escaping @MainActor () -> Void) {
        stopObserving()
        activationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { _ in
            MainActor.assumeIsolated { onChange() }
        }
        let timer = Timer(timeInterval: Self.pollInterval, repeats: true) { _ in
            MainActor.assumeIsolated { onChange() }
        }
        timer.tolerance = Self.pollInterval / 2
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func stopObserving() {
        if let activationObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(activationObserver)
        }
        activationObserver = nil
        timer?.invalidate()
        timer = nil
    }

    /// The window server measures from the top-left of the primary screen,
    /// downward; AppKit from its bottom-left, upward.
    nonisolated static func appKitFrame(windowServerBounds bounds: CGRect, primaryScreenHeight: CGFloat) -> NSRect {
        NSRect(
            x: bounds.minX,
            y: primaryScreenHeight - bounds.maxY,
            width: bounds.width,
            height: bounds.height
        )
    }
}
