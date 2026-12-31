// swiftc -swift-version 5 MenuBadgeProbe.swift -o probe ; ./probe <variant>
// Opens a pop-up menu like TaskMenu's list picker. "Shown" has the widest badge
// (12), so nothing that arrives makes the menu wider. After 1.5 s, while the
// menu is open, the other rows change; the menu closes itself after 6 s.
import AppKit

let variant = CommandLine.arguments.dropFirst().first ?? "plain"
let app = NSApplication.shared
app.setActivationPolicy(.regular)

final class Probe: NSObject, NSMenuDelegate {
    let popup = NSPopUpButton(frame: NSRect(x: 20, y: 180, width: 200, height: 26), pullsDown: false)
    // Before -> after: unknown->3, unknown->4, unknown->none, 5->6, 7->none, none->8
    let titles = ["Shown 12", "A to 3", "B to 4", "C to none", "D 5 to 6", "E 7 to none", "F none to 8"]
    func badge(_ n: Int?) -> NSMenuItemBadge? { n.map { NSMenuItemBadge(count: $0) } }

    func build() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        for t in titles { menu.addItem(NSMenuItem(title: t, action: nil, keyEquivalent: "")) }
        menu.items[0].badge = badge(12)
        menu.items[4].badge = badge(5)
        menu.items[5].badge = badge(7)
        if variant.hasPrefix("dots") {
            for i in 1...3 { menu.items[i].badge = NSMenuItemBadge(string: "…") }
        }
        menu.delegate = self
        return menu
    }

    func menuWillOpen(_ menu: NSMenu) {
        let t = Timer(timeInterval: 1.5, repeats: false) { _ in self.change(menu) }
        RunLoop.main.add(t, forMode: .common)
        let end = Timer(timeInterval: 6, repeats: false) { _ in menu.cancelTracking() }
        RunLoop.main.add(end, forMode: .common)
    }

    func change(_ menu: NSMenu) {
        let after: [Int?] = [12, 3, 4, nil, 6, nil, 8]
        for (item, n) in zip(menu.items, after) { item.badge = badge(n) }
        switch variant {
        case "itemChanged", "dotsItemChanged": menu.items.forEach { menu.itemChanged($0) }
        case "update": menu.update()
        case "width": menu.minimumWidth = menu.size.width + 1
        case "widthBack":
            let old = menu.minimumWidth
            menu.minimumWidth = menu.size.width + 1
            RunLoop.main.perform(inModes: [.common]) { menu.minimumWidth = old }
        case "title":
            // Set to something else and back, in one go.
            for item in menu.items { let t = item.title; item.title = t + " "; item.title = t }
        case "attributed":
            for item in menu.items { item.attributedTitle = NSAttributedString(string: item.title, attributes: [.font: NSFont.menuFont(ofSize: 0)]) }
        case "hide":
            for item in menu.items.dropFirst() { item.isHidden = true; item.isHidden = false }
        default: break // plain, dots
        }
        print("changed", variant, menu.items.map { $0.badge?.stringValue ?? "-" })
        fflush(stdout)
    }
}

let probe = Probe()
let window = NSWindow(contentRect: NSRect(x: 200, y: 400, width: 260, height: 240), styleMask: [.titled], backing: .buffered, defer: false)
window.title = variant
window.contentView?.addSubview(probe.popup)
probe.popup.menu = probe.build()
window.makeKeyAndOrderFront(nil)
app.activate(ignoringOtherApps: true)
DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
    probe.popup.performClick(nil)
    print("closed"); exit(0)
}
app.run()
