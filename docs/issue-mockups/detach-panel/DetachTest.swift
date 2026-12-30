// Throwaway check: how smoothly can a menu bar popover become a window?
// Build: swiftc -swift-version 5 DetachTest.swift -o DetachTest
// Run:   ./DetachTest native|swap [--auto OUTDIR]
//   native  NSPopover's own detaching (popoverShouldDetach)
//   swap    our own: a drag on the header moves the same view into a panel
//   --auto  drags with synthetic mouse events, takes screenshots, logs, quits
// Without --auto, click the "Detach?" icon in the menu bar and drag the header.
import AppKit

let start = ProcessInfo.processInfo.systemUptime
func log(_ s: String) {
    print(String(format: "%7.3f  %@", ProcessInfo.processInfo.systemUptime - start, s)); fflush(stdout)
}
let native = CommandLine.arguments.dropFirst().first != "swap"
let outDir: String? = CommandLine.arguments.firstIndex(of: "--auto").flatMap {
    $0 + 1 < CommandLine.arguments.count ? CommandLine.arguments[$0 + 1] : nil
}

/// The empty part of the header: a drag that starts here detaches.
final class Header: NSView {
    var onDrag: ((NSEvent) -> Void)?
    private var down: NSPoint?
    override func mouseDown(with e: NSEvent) {
        if onDrag == nil { super.mouseDown(with: e) } else { down = NSEvent.mouseLocation }
    }
    override func mouseDragged(with e: NSEvent) {
        guard let onDrag else { super.mouseDragged(with: e); return }
        guard let d = down else { return }
        let p = NSEvent.mouseLocation
        if hypot(p.x - d.x, p.y - d.y) > 6 { down = nil; onDrag(e) }
    }
    override func mouseUp(with e: NSEvent) { down = nil; super.mouseUp(with: e) }
}

final class Content: NSViewController, NSTableViewDataSource, NSTableViewDelegate {
    let header = Header()
    let field = NSTextField()
    let table = NSTableView()
    override func loadView() {
        view = NSView(frame: NSRect(x: 0, y: 0, width: 320, height: 480))
        header.frame = NSRect(x: 0, y: 439, width: 320, height: 41)
        header.autoresizingMask = [.width, .minYMargin]
        let title = NSTextField(labelWithString: "My Tasks")
        title.frame = NSRect(x: 13, y: 11, width: 80, height: 18)
        header.addSubview(title)
        table.addTableColumn(NSTableColumn(identifier: .init("t")))
        table.headerView = nil
        table.dataSource = self
        table.delegate = self
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 44, width: 320, height: 395))
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.autoresizingMask = [.width, .height]
        field.frame = NSRect(x: 10, y: 10, width: 300, height: 24)
        field.placeholderString = "Add a task"
        field.autoresizingMask = [.width, .maxYMargin]
        [header, scroll, field].forEach(view.addSubview)
        preferredContentSize = view.frame.size
    }
    func numberOfRows(in tableView: NSTableView) -> Int { 60 }
    func tableView(_ t: NSTableView, viewFor c: NSTableColumn?, row: Int) -> NSView? {
        NSTextField(labelWithString: "Task \(row + 1)")
    }
}

final class App: NSObject, NSApplicationDelegate, NSPopoverDelegate, NSWindowDelegate {
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    var popover = NSPopover()
    let content = Content()
    var panel: NSPanel?
    var monitor: Any?

    func applicationDidFinishLaunching(_ n: Notification) {
        log("macOS \(ProcessInfo.processInfo.operatingSystemVersionString), mode \(native ? "native" : "swap")")
        item.button?.title = "Detach?"
        item.button?.target = self
        item.button?.action = #selector(toggle)
        attach()
        if let outDir { Task { @MainActor in await self.auto(outDir) } }
    }

    func attach() {
        popover = NSPopover()
        popover.behavior = .transient
        popover.delegate = self
        popover.contentViewController = content
        if !native { content.header.onDrag = { [weak self] e in self?.swap(e) } }
    }

    @objc func toggle() {
        if let panel { panel.makeKeyAndOrderFront(nil); return }
        if popover.isShown { popover.performClose(nil); return }
        guard let b = item.button else { return }
        NSApp.activate(ignoringOtherApps: true)
        popover.show(relativeTo: b.bounds, of: b, preferredEdge: .minY)
    }

    func contentFrame() -> NSRect {
        guard let w = content.view.window else { return .zero }
        return w.convertToScreen(content.view.convert(content.view.bounds, to: nil))
    }

    func state(_ what: String) {
        let w = content.view.window
        let focus = (w?.firstResponder as? NSTextView)?.delegate === content.field ? "add field" : "\(w?.firstResponder.map { String(describing: type(of: $0)) } ?? "none")"
        log("\(what): window=\(w.map { String(describing: type(of: $0)) } ?? "none") visible=\(w?.isVisible ?? false) key=\(w?.isKeyWindow ?? false) level=\(w?.level.rawValue ?? -1) style=\(w?.styleMask.rawValue ?? 0) content=\(contentFrame()) shown=\(popover.isShown) detached=\(popover.isDetached) text='\(content.field.stringValue)' focus=\(focus) scroll=\(content.table.enclosingScrollView?.contentView.bounds.minY ?? -1)")
    }

    // Native
    func popoverShouldDetach(_ p: NSPopover) -> Bool { log("popoverShouldDetach asked"); return native }
    func popoverDidDetach(_ p: NSPopover) { state("popoverDidDetach") }
    func popoverDidShow(_ n: Notification) { state("popoverDidShow") }
    func popoverDidClose(_ n: Notification) { log("popoverDidClose reason=\(n.userInfo?[NSPopover.closeReasonUserInfoKey] ?? "nil")") }

    // Swap: the same view, same place on screen, now in a panel.
    func swap(_ event: NSEvent) {
        let t = ProcessInfo.processInfo.systemUptime
        state("swap begins")
        let frame = contentFrame()
        let editing = content.field.currentEditor() != nil
        let selection = content.field.currentEditor()?.selectedRange
        let p = NSPanel(contentRect: frame, styleMask: [.titled, .closable, .resizable, .fullSizeContentView, .nonactivatingPanel],
                        backing: .buffered, defer: false)
        p.titleVisibility = .hidden
        p.titlebarAppearsTransparent = true
        p.isFloatingPanel = true
        p.hidesOnDeactivate = false
        p.isReleasedWhenClosed = false
        p.delegate = self
        popover.animates = false
        popover.contentViewController = nil
        p.contentViewController = content
        p.setFrame(frame, display: true)
        p.makeKeyAndOrderFront(nil)
        popover.close()
        panel = p
        content.header.onDrag = nil
        if editing {
            p.makeFirstResponder(content.field)
            if let selection { content.field.currentEditor()?.selectedRange = selection }
        }
        log(String(format: "swap took %.1f ms", (ProcessInfo.processInfo.systemUptime - t) * 1000))
        state("swapped")
        // Go on with the same press: the button never comes up.
        let grab = NSPoint(x: NSEvent.mouseLocation.x - frame.minX, y: NSEvent.mouseLocation.y - frame.minY)
        var moves = 0
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDragged, .leftMouseUp]) { [weak self] e in
            guard let self else { return e }
            if e.type == .leftMouseUp {
                log("drag ended after \(moves) moves")
                if let m = self.monitor { NSEvent.removeMonitor(m); self.monitor = nil }
                self.state("dropped")
            } else {
                moves += 1
                p.setFrameOrigin(NSPoint(x: NSEvent.mouseLocation.x - grab.x, y: NSEvent.mouseLocation.y - grab.y))
            }
            return nil
        }
    }

    // Closing the panel puts the view back under the icon.
    func windowWillClose(_ n: Notification) {
        guard let p = panel, n.object as? NSPanel === p else { return }
        panel = nil
        p.contentViewController = nil
        attach()
        log("panel closed, view back in the popover")
    }

    // MARK: Auto
    func wait(_ ms: UInt64) async { try? await Task.sleep(nanoseconds: ms * 1_000_000) }
    func shot(_ dir: String, _ name: String) {
        let t = Process()
        t.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        t.arguments = ["-x", "\(dir)/\(native ? "native" : "swap")-\(name).png"]
        try? t.run()
    }
    func mouse(_ type: CGEventType, _ p: NSPoint) {
        let top = NSScreen.screens.first?.frame.maxY ?? 0
        CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: CGPoint(x: p.x, y: top - p.y), mouseButton: .left)?.post(tap: .cghidEventTap)
    }
    @MainActor func auto(_ dir: String) async {
        if !CGPreflightPostEventAccess() { log("WARNING: no Accessibility permission, synthetic drags will not arrive") }
        for round in 1...3 {
            log("--- round \(round)")
            await wait(600)
            toggle()
            await wait(800)
            content.view.window?.makeFirstResponder(content.field)
            content.field.stringValue = "half typed \(round)"
            content.table.scrollRowToVisible(40)
            state("ready"); shot(dir, "\(round)a-attached")
            await wait(700)
            let f = contentFrame()
            var p = NSPoint(x: f.maxX - 90, y: f.maxY - 20)
            mouse(.mouseMoved, p); await wait(80)
            mouse(.leftMouseDown, p); await wait(80)
            for step in 1...50 {
                p.x -= 6; p.y -= 4
                mouse(.leftMouseDragged, p); await wait(12)
                if step == 25 { state("mid-drag"); shot(dir, "\(round)b-mid") }
            }
            await wait(150)
            mouse(.leftMouseUp, p)
            await wait(900)
            state("after drag"); shot(dir, "\(round)c-detached")
            await wait(700)
            // Does it stay when another app comes forward?
            NSWorkspace.shared.runningApplications.first { $0.bundleIdentifier == "com.apple.finder" }?.activate(options: [])
            await wait(700)
            state("Finder in front"); shot(dir, "\(round)d-other-app")
            await wait(700)
            if let panel { panel.close() } else { popover.close() }
            await wait(600)
            toggle()
            await wait(800)
            state("attached again"); shot(dir, "\(round)e-back")
            await wait(700)
            popover.close()
        }
        log("done"); NSApp.terminate(nil)
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let delegate = App()
app.delegate = delegate
app.run()
