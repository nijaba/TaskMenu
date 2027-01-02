import Adwaita
import CAdwaita

/// Where the task panel is dragged to another size. GNOME's own strip for it
/// is outside the window, can't be seen, and a click just past it closes the
/// panel. So here the sides and the bottom work from the inside too, and both
/// bottom corners show a grip. The top stays under the icon.
@MainActor
enum PanelGrips {
    /// Two lines across the corner, clear of the window's rounding.
    static let styles = [("left", "right"), ("right", "left")].map { corner, inward in
        """
        .panel-grip.\(corner) { background-image: linear-gradient(to top \(inward),
            transparent 32%, alpha(currentColor, 0.55) 32%, alpha(currentColor, 0.55) 40%,
            transparent 40%, transparent 52%, alpha(currentColor, 0.55) 52%, alpha(currentColor, 0.55) 60%,
            transparent 60%); }
        """
    }.joined(separator: "\n")

    /// How far into the window an edge can be picked up. A list's scroll bar
    /// is wider, so it still works.
    private static let reach = 6
    private static let corner = 18

    /// `began` runs as a drag starts: GNOME takes the focus until it ends.
    static func around(
        _ content: Widget, of window: ApplicationWindow, began: @escaping @MainActor () -> Void
    ) -> Widget {
        let overlay = Overlay()
        overlay.child = content
        for (edge, cursor, across, down) in [
            (GDK_SURFACE_EDGE_WEST, "ew-resize", GtkAlign.start, GtkAlign.fill),
            (GDK_SURFACE_EDGE_EAST, "ew-resize", .end, .fill),
            (GDK_SURFACE_EDGE_SOUTH, "ns-resize", .fill, .end),
            // Last, over the edges.
            (GDK_SURFACE_EDGE_SOUTH_WEST, "nesw-resize", .start, .end),
            (GDK_SURFACE_EDGE_SOUTH_EAST, "nwse-resize", .end, .end),
        ] {
            let grip = Box(orientation: .horizontal).halign(across).valign(down)
            if across != .fill, down != .fill {
                grip.setSizeRequest(width: corner, height: corner)
                grip.addCSSClass("panel-grip")
                grip.addCSSClass(across == .start ? "left" : "right")
            } else {
                grip.setSizeRequest(width: across == .fill ? -1 : reach, height: down == .fill ? -1 : reach)
            }
            grip.setCursor(name: cursor)
            addDragging(to: grip, edge: edge, window: window, began: began)
            overlay.addOverlay(grip)
        }
        // GNOME's strip, where GTK starts the drag itself.
        let press = GestureClick()
        press.propagationPhase = .capture
        press.onPressed { [weak window] _, x, y in
            guard let window else { return }
            let isInside = (0..<Double(window.width)).contains(x) && (0..<Double(window.height)).contains(y)
            if !isInside { began() }
        }
        window.addController(press)
        return overlay
    }

    private static func addDragging(
        to grip: Widget, edge: GdkSurfaceEdge, window: ApplicationWindow, began: @escaping @MainActor () -> Void
    ) {
        let press = GestureDrag()
        press.onDragBegin { [weak grip, weak window, weak press] x, y in
            guard let grip, let window, let press else { return }
            let native = OpaquePointer(window.widgetPointer)
            guard let surface = gtk_native_get_surface(native) else { return }
            var start = graphene_point_t(x: Float(x), y: Float(y))
            var place = graphene_point_t()
            guard gtk_widget_compute_point(grip.widgetPointer, window.widgetPointer, &start, &place) != 0 else { return }
            var (left, top) = (0.0, 0.0)
            gtk_native_get_surface_transform(native, &left, &top)
            began()
            gdk_toplevel_begin_resize(
                surface, edge, gtk_gesture_get_device(press.opaquePointer),
                CInt(gtk_gesture_single_get_current_button(press.opaquePointer)),
                Double(place.x) + left, Double(place.y) + top,
                gtk_event_controller_get_current_event_time(press.opaquePointer)
            )
            // The desktop has the pointer from here on.
            gtk_event_controller_reset(press.opaquePointer)
        }
        grip.addController(press)
    }
}
