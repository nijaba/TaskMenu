import Adwaita
import CAdwaita
import Observation

/// The open calendars and menus. The line at the bottom of a window neither
/// comes nor goes while one is open: that would move it under the pointer, and
/// a click would land on another day or item.
@Observable
@MainActor
final class OpenPopovers {
    static let shared = OpenPopovers()
    private struct Entry { weak var popover: Popover? }
    private var entries: [Entry] = []

    /// Asks each popover too: one whose window went away may not have said so.
    var isAnyOpen: Bool {
        entries.contains { $0.popover.map { gtk_widget_get_visible($0.widgetPointer) != 0 } ?? false }
    }

    func add(_ popover: Popover) {
        entries.removeAll { $0.popover == nil || $0.popover === popover }
        entries.append(Entry(popover: popover))
    }

    func remove(_ popover: Popover?) { entries.removeAll { $0.popover == nil || $0.popover === popover } }
}
