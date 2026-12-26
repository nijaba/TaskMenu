import Adwaita
import CAdwaita

/// Lines up a row's title, its list's name and what follows them. In a narrow
/// window the list's name is cut off before the title is, as on the Mac.
@MainActor
enum TaskTitleLine {
    private nonisolated static let spacing: CInt = 8
    /// The first letters of the list's name stay.
    private nonisolated static let shortestTag: CInt = 48

    /// `tag` gets what `title` leaves over; `others` keep their width.
    static func make(title: Widget, tag: Widget, others: [Widget]) -> Box {
        let line = Box(orientation: .horizontal)
        line.appendAll([title, tag] + others)
        gtk_widget_set_layout_manager(line.widgetPointer, gtk_custom_layout_new(
            nil,
            { line, orientation, _, minimum, natural, _, _ in
                TaskTitleLine.measure(line, orientation, minimum, natural)
            },
            { line, width, height, _ in TaskTitleLine.allocate(line, width, height) }
        ))
        return line
    }

    private nonisolated static func shownChildren(of line: UnsafeMutablePointer<GtkWidget>?) -> [UnsafeMutablePointer<GtkWidget>] {
        var children: [UnsafeMutablePointer<GtkWidget>] = []
        var next = gtk_widget_get_first_child(line)
        while let child = next {
            if gtk_widget_should_layout(child) != 0 { children.append(child) }
            next = gtk_widget_get_next_sibling(child)
        }
        return children
    }

    private nonisolated static func size(
        _ widget: UnsafeMutablePointer<GtkWidget>, _ orientation: GtkOrientation
    ) -> (minimum: CInt, natural: CInt) {
        var minimum: CInt = 0, natural: CInt = 0
        gtk_widget_measure(widget, orientation, -1, &minimum, &natural, nil, nil)
        return (minimum, natural)
    }

    private nonisolated static func isTag(
        _ child: UnsafeMutablePointer<GtkWidget>, in line: UnsafeMutablePointer<GtkWidget>?
    ) -> Bool {
        child == gtk_widget_get_next_sibling(gtk_widget_get_first_child(line))
    }

    private nonisolated static func measure(
        _ line: UnsafeMutablePointer<GtkWidget>?, _ orientation: GtkOrientation,
        _ minimum: UnsafeMutablePointer<CInt>?, _ natural: UnsafeMutablePointer<CInt>?
    ) {
        let children = shownChildren(of: line)
        let sizes = children.map { size($0, orientation) }
        guard orientation == GTK_ORIENTATION_HORIZONTAL else {
            minimum?.pointee = sizes.map(\.minimum).max() ?? 0
            natural?.pointee = sizes.map(\.natural).max() ?? 0
            return
        }
        let gaps = spacing * CInt(max(children.count - 1, 0))
        minimum?.pointee = zip(children, sizes).reduce(gaps) { width, item in
            width + (isTag(item.0, in: line) ? min(item.1.natural, shortestTag) : item.1.minimum)
        }
        natural?.pointee = sizes.reduce(gaps) { $0 + $1.natural }
    }

    private nonisolated static func allocate(_ line: UnsafeMutablePointer<GtkWidget>?, _ width: CInt, _ height: CInt) {
        let children = shownChildren(of: line)
        guard let title = children.first else { return }
        let naturals = children.map { size($0, GTK_ORIENTATION_HORIZONTAL).natural }
        let titleWidth = naturals[0]
        var room = width - spacing * CInt(children.count - 1)
        var widths = naturals
        for (index, child) in children.enumerated().dropFirst() where !isTag(child, in: line) { room -= naturals[index] }
        for (index, child) in children.enumerated().dropFirst() where isTag(child, in: line) {
            widths[index] = min(naturals[index], max(room - titleWidth, min(naturals[index], shortestTag)))
            room -= widths[index]
        }
        widths[0] = max(room, size(title, GTK_ORIENTATION_HORIZONTAL).minimum)
        var x: CInt = 0
        for (child, width) in zip(children, widths) {
            var place = GtkAllocation(x: x, y: 0, width: width, height: height)
            gtk_widget_size_allocate(child, &place, -1)
            x += width + spacing
        }
    }
}
