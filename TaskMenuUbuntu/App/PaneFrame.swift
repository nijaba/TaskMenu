import Adwaita
import CAdwaita

/// One pane of the window, as the Mac's `WindowPaneLeafView`: its list or the
/// editor, a line in the accent color over the list the editor follows, and
/// the place for another pane dragged onto one of its edges.
@MainActor
final class PaneFrame {
    static let styles = """
        .pane-marker { background: @accent_bg_color; }
        .dock { border: 2px solid @accent_bg_color; background: alpha(@accent_bg_color, 0.22); }
        .pane:drop(active) { box-shadow: none; }
        """
    /// Only one pane is dragged at a time.
    private static var dragged: TaskListPaneID?

    let widget = Box(orientation: .vertical)
    var paneID: TaskListPaneID
    private let content: Widget
    private let marker = Box(orientation: .horizontal)
    private let dock = Box(orientation: .horizontal)
    private var edge: WindowPaneDirection?
    /// The press that goes on now was on a handle.
    private var isOnHandle = false
    /// The present size, after each change.
    var onResize: @MainActor (_ width: Int, _ height: Int) -> Void = { _, _ in }
    /// Another pane was dropped on an edge.
    var onDock: @MainActor (_ dropped: TaskListPaneID, WindowPaneDirection) -> Void = { _, _ in }
    /// Whether it can be dragged: not when it is the only one.
    var canDrag: @MainActor () -> Bool = { false }

    var isMarked = false {
        didSet { marker.visible = isMarked }
    }

    init(paneID: TaskListPaneID, content: Widget) {
        self.paneID = paneID
        self.content = content
        marker.addCSSClass("pane-marker")
        marker.visible = false
        dock.addCSSClass("dock")
        dock.visible = false
        widget.addCSSClass("pane")
        for cover in [marker, dock] { cover.canTarget = false }
        widget.appendAll([content, marker, dock])
        CutOffLayout.install(on: widget) { [weak self] width, height in
            guard let self else { return }
            content.place(x: 0, y: 0, width: width, height: height)
            marker.place(x: 0, y: 0, width: width, height: 2)
            placeDock(width: width, height: height)
        }
        widget.onSizeAllocate { [weak self] width, height in
            // Not inside GTK's layout pass.
            Task { @MainActor in self?.onResize(width, height) }
        }
        addDragging()
        addDropping()
    }

    // MARK: - Dragging panes

    /// A widget with this class picks the pane up. The rest of a header moves
    /// the window, as all of it does when there is only one pane.
    static let handleClass = "pane-handle"

    private func handle(atX x: Double, y: Double) -> UnsafeMutablePointer<GtkWidget>? {
        var next = gtk_widget_pick(widget.widgetPointer, x, y, GTK_PICK_DEFAULT)
        while let widget = next, gtk_widget_has_css_class(widget, Self.handleClass) == 0 { next = gtk_widget_get_parent(widget) }
        return next
    }

    private func addDragging() {
        let drag = DragSource()
        drag.actions = GDK_ACTION_MOVE
        // Here and first: the headers, and what holds them, would move the window.
        gtk_event_controller_set_propagation_phase(drag.opaquePointer, GTK_PHASE_CAPTURE)
        let prepare: @convention(c) (
            OpaquePointer, Double, Double, gpointer
        ) -> UnsafeMutablePointer<GdkContentProvider>? = { drag, x, y, data in
            nonisolated(unsafe) let drag = drag
            nonisolated(unsafe) var content: UnsafeMutablePointer<GdkContentProvider>?
            MainActor.assumeIsolated {
                guard let frame = Unmanaged<Reference>.fromOpaque(data).takeUnretainedValue().frame,
                      frame.canDrag(), let handle = frame.handle(atX: x, y: y) else { return }
                let picture = gtk_widget_paintable_new(handle)
                gtk_drag_source_set_icon(drag, picture, 0, 0)
                g_object_unref(picture.map(UnsafeMutableRawPointer.init))
                // Of a type that no text field takes.
                var value = GValue()
                g_value_init(&value, PaneFrame.dragType)
                content = gdk_content_provider_new_for_value(&value)
                g_value_unset(&value)
            }
            return content
        }
        g_signal_connect_data(
            UnsafeMutableRawPointer(drag.opaquePointer), "prepare", unsafeBitCast(prepare, to: GCallback.self),
            Unmanaged.passRetained(Reference(self)).toOpaque(),
            { data, _ in if let data { Unmanaged<AnyObject>.fromOpaque(data).release() } }, GConnectFlags(rawValue: 0)
        )
        drag.onDragBegin { [weak self] in
            guard let self else { return }
            Self.dragged = paneID
        }
        drag.onDragEnd { Self.dragged = nil }
        widget.addController(drag)

        // GTK starts no drag in the first tenth of a second, in which a quick
        // hand would already move the window. This keeps the press for it.
        let press = GestureDrag()
        press.propagationPhase = .capture
        press.onDragBegin { [weak self] x, y in self?.isOnHandle = self?.canDrag() == true && self?.handle(atX: x, y: y) != nil }
        press.onDragUpdate { [weak self, weak press] x, y in
            guard let self, let press, isOnHandle,
                  gtk_drag_check_threshold(widget.widgetPointer, 0, 0, CInt(x), CInt(y)) != 0 else { return }
            gtk_gesture_set_state(press.opaquePointer, GTK_EVENT_SEQUENCE_CLAIMED)
        }
        widget.addController(press)
        gtk_gesture_group(press.opaquePointer, drag.opaquePointer)
    }

    private final class Reference {
        weak var frame: PaneFrame?
        init(_ frame: PaneFrame) { self.frame = frame }
    }

    private static let dragType = cadw_type_boolean()

    private func addDropping() {
        let drop = DropTarget(type: Self.dragType, actions: GDK_ACTION_MOVE)
        // Asked before the lists inside, which take tasks.
        gtk_event_controller_set_propagation_phase(drop.opaquePointer, GTK_PHASE_CAPTURE)
        drop.onMotion { [weak self] x, y -> GdkDragAction in
            guard let self, let dragged = Self.dragged, dragged != paneID else { return GdkDragAction(rawValue: 0) }
            show(Self.edge(atX: x / Double(max(widget.width, 1)), y: y / Double(max(widget.height, 1))))
            return GDK_ACTION_MOVE
        }
        drop.onLeave { [weak self] in self?.show(nil) }
        drop.onDrop { [weak self] _ in
            guard let self, let dragged = Self.dragged, dragged != paneID, let edge else { return false }
            show(nil)
            // After the drag has ended: docking puts every pane in a new place.
            Task { self.onDock(dragged, edge) }
            return true
        }
        widget.addController(drop)
    }

    /// The closest edge, by shares of the size, so that tall and wide panes
    /// behave alike.
    nonisolated static func edge(atX x: Double, y: Double) -> WindowPaneDirection {
        let distances: [(edge: WindowPaneDirection, distance: Double)] = [(.left, x), (.right, 1 - x), (.up, y), (.down, 1 - y)]
        return distances.min { $0.distance < $1.distance }?.edge ?? .right
    }

    private func show(_ edge: WindowPaneDirection?) {
        guard edge != self.edge else { return }
        self.edge = edge
        dock.visible = edge != nil
        gtk_widget_queue_allocate(widget.widgetPointer)
    }

    private func placeDock(width: Int, height: Int) {
        guard let edge else { return }
        let isAcross = edge.axis == .horizontal
        dock.place(
            x: edge == .right ? width / 2 : 0, y: edge == .down ? height / 2 : 0,
            width: isAcross ? width / 2 : width, height: isAcross ? height : height / 2
        )
    }
}
