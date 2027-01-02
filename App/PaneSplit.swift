import Adwaita
import CAdwaita

/// Panes side by side or one over the other, each with its share of the
/// length, as the Mac's `WindowPaneSplitView`. Dragging a line between two
/// changes their shares. `GtkPaned` holds only two and keeps pixels.
@MainActor
final class PaneSplit {
    static let styles = """
        .pane-line.across { border-left: 1px solid alpha(currentColor, 0.15); }
        .pane-line.down { border-top: 1px solid alpha(currentColor, 0.15); }
        """
    /// How far from a line it can still be picked up.
    private static let reach = 5.0
    nonisolated static let line = Int(WindowPaneLayout.dividerThickness)

    let widget = Box(orientation: .horizontal)
    private let axis: WindowPaneAxis
    private let children: [Widget]
    private let lines: [Widget]
    /// The least each child gets, unless there is too little for all.
    private let minimums: [Int]
    private var dragged: (line: Int, lengths: [Int])?
    /// A line was dragged, and these are the new shares.
    var onDragged: @MainActor ([Double]) -> Void = { _ in }

    /// Each child's share, in order.
    var fractions: [Double] {
        didSet { if fractions != oldValue { gtk_widget_queue_allocate(widget.widgetPointer) } }
    }

    init(axis: WindowPaneAxis, children: [Widget], fractions: [Double], minimums: [Int]) {
        self.axis = axis
        self.children = children
        self.fractions = fractions
        self.minimums = minimums
        lines = children.dropFirst().map { _ in
            let line = Box(orientation: .horizontal)
            line.addCSSClass("pane-line")
            line.addCSSClass(axis == .horizontal ? "across" : "down")
            line.canTarget = false
            return line
        }
        widget.appendAll(children + lines)
        CutOffLayout.install(on: widget) { [weak self] width, height in self?.allocate(width: width, height: height) }
        addDragging()
    }

    /// Lets go of the panes, which go on elsewhere.
    func dismantle() {
        for child in children { widget.remove(child) }
    }

    private var length: Int { axis == .horizontal ? widget.width : widget.height }

    /// The pixels of each child: its share, but not under its minimum while
    /// the others have more than theirs.
    nonisolated static func lengths(of length: Int, fractions: [Double], minimums: [Int]) -> [Int] {
        let room = max(length - line * (fractions.count - 1), 0)
        var lengths = fractions.map { Double(room) * $0 }
        if minimums.reduce(0, +) <= room {
            var short: Set<Int> = []
            while let next = lengths.indices.first(where: { !short.contains($0) && lengths[$0] < Double(minimums[$0]) }) {
                short.insert(next)
                let rest = room - short.reduce(0) { $0 + minimums[$1] }
                let shares = lengths.indices.reduce(0) { $0 + (short.contains($1) ? 0 : fractions[$1]) }
                for index in lengths.indices {
                    lengths[index] = short.contains(index) ? Double(minimums[index]) : Double(rest) * fractions[index] / shares
                }
            }
        }
        var rounded = lengths.dropLast().map { Int($0.rounded()) }
        rounded.append(max(room - rounded.reduce(0, +), 0))
        return rounded
    }

    private func allocate(width: Int, height: Int) {
        let isAcross = axis == .horizontal
        var start = 0
        for (index, length) in Self.lengths(of: isAcross ? width : height, fractions: fractions, minimums: minimums).enumerated() {
            if index > 0 {
                lines[index - 1].place(
                    x: isAcross ? start : 0, y: isAcross ? 0 : start,
                    width: isAcross ? Self.line : width, height: isAcross ? height : Self.line
                )
                start += Self.line
            }
            children[index].place(
                x: isAcross ? start : 0, y: isAcross ? 0 : start,
                width: isAcross ? length : width, height: isAcross ? height : length
            )
            start += length
        }
    }

    // MARK: - Dragging a line

    /// On the split and not on the line, which moves under the pointer.
    private func addDragging() {
        let cursor = axis == .horizontal ? "col-resize" : "row-resize"
        let pointer = EventControllerMotion()
        pointer.propagationPhase = .capture
        pointer.onMotion { [weak self] x, y in
            guard let self, dragged == nil else { return }
            widget.setCursor(name: line(atX: x, y: y) == nil ? nil : cursor)
        }
        pointer.onLeave { [weak self] in
            if let self, dragged == nil { widget.setCursor(name: nil) }
        }
        widget.addController(pointer)

        let drag = GestureDrag()
        // Before what is under it: a list's edge, or a header that moves the window.
        drag.propagationPhase = .capture
        drag.onDragBegin { [weak self, weak drag] x, y in
            guard let self, let drag else { return }
            guard let line = line(atX: x, y: y) else {
                gtk_gesture_set_state(drag.opaquePointer, GTK_EVENT_SEQUENCE_DENIED)
                return
            }
            gtk_gesture_set_state(drag.opaquePointer, GTK_EVENT_SEQUENCE_CLAIMED)
            dragged = (line, Self.lengths(of: length, fractions: fractions, minimums: minimums))
        }
        drag.onDragUpdate { [weak self] x, y in
            guard let self else { return }
            moveLine(by: Int(axis == .horizontal ? x : y))
        }
        drag.onDragEnd { [weak self] _, _ in
            guard let self, dragged != nil else { return }
            dragged = nil
            onDragged(fractions)
        }
        widget.addController(drag)
    }

    private func line(atX x: Double, y: Double) -> Int? {
        let place = axis == .horizontal ? x : y
        var end = 0
        for (index, length) in Self.lengths(of: length, fractions: fractions, minimums: minimums).dropLast().enumerated() {
            end += length
            if abs(place - Double(end)) <= Self.reach { return index }
            end += Self.line
        }
        return nil
    }

    private func moveLine(by offset: Int) {
        guard let (line, lengths) = dragged else { return }
        fractions = Self.fractions(moving: line, by: offset, lengths: lengths, minimums: minimums)
    }

    /// Only the two beside the line change, down to their minimums.
    nonisolated static func fractions(moving line: Int, by offset: Int, lengths: [Int], minimums: [Int]) -> [Double] {
        var lengths = lengths
        let least = min(minimums[line] - lengths[line], 0)
        let most = max(lengths[line + 1] - minimums[line + 1], 0)
        let offset = min(max(offset, least), most)
        lengths[line] += offset
        lengths[line + 1] -= offset
        let total = Double(max(lengths.reduce(0, +), 1))
        return lengths.map { Double($0) / total }
    }
}

/// The layout of a widget that takes any size it gets, and cuts off what has
/// no room in it.
@MainActor
enum CutOffLayout {
    private final class Allocation {
        let run: @MainActor (Int, Int) -> Void
        init(_ run: @escaping @MainActor (Int, Int) -> Void) { self.run = run }
    }

    private nonisolated static let key = "taskmenu-allocation"

    /// `allocate` places the children, by `Widget.place`.
    static func install(on widget: Widget, allocate: @escaping @MainActor (_ width: Int, _ height: Int) -> Void) {
        g_object_set_data_full(
            UnsafeMutableRawPointer(widget.widgetPointer).assumingMemoryBound(to: GObject.self), key,
            Unmanaged.passRetained(Allocation(allocate)).toOpaque()
        ) { data in
            if let data { Unmanaged<Allocation>.fromOpaque(data).release() }
        }
        gtk_widget_set_overflow(widget.widgetPointer, GTK_OVERFLOW_HIDDEN)
        gtk_widget_set_layout_manager(widget.widgetPointer, gtk_custom_layout_new(
            nil,
            { _, _, _, minimum, natural, _, _ in
                minimum?.pointee = 0
                natural?.pointee = 0
            },
            { widget, width, height, _ in
                guard let widget, let data = g_object_get_data(
                    UnsafeMutableRawPointer(widget).assumingMemoryBound(to: GObject.self), CutOffLayout.key
                ) else { return }
                let allocation = Unmanaged<Allocation>.fromOpaque(data).takeUnretainedValue()
                MainActor.assumeIsolated { allocation.run(Int(width), Int(height)) }
            }
        ))
    }
}

extension Widget {
    /// In its parent's `CutOffLayout`; larger where it needs more.
    func place(x: Int, y: Int, width: Int, height: Int) {
        guard gtk_widget_should_layout(widgetPointer) != 0 else { return }
        var least: CInt = 0
        gtk_widget_measure(widgetPointer, GTK_ORIENTATION_HORIZONTAL, -1, &least, nil, nil, nil)
        let width = max(CInt(width), least)
        gtk_widget_measure(widgetPointer, GTK_ORIENTATION_VERTICAL, width, &least, nil, nil, nil)
        var place = GtkAllocation(x: CInt(x), y: CInt(y), width: width, height: max(CInt(height), least))
        gtk_widget_size_allocate(widgetPointer, &place, -1)
    }
}
