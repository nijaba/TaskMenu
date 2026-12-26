import Adwaita
import CAdwaita
import Foundation
import Observation

/// The tasks under the icon in GNOME's top bar, as on the Mac. An app cannot
/// place its own window there, so TaskMenu's add-on for GNOME draws the icon
/// and puts the panel's window under it (see GnomeExtension/extension.js).
/// This talks to the add-on; without it `isShown` stays false.
@MainActor
@Observable
final class TaskPanel {
    private static let name = "dev.nijaba.TaskMenu.Panel"
    private static let path = "/dev/nijaba/TaskMenu/Panel"

    /// Whether the add-on shows the icon.
    private(set) var isShown = false
    /// Whether it is known if there is an add-on.
    private(set) var isSettled = false
    /// The text beside the icon.
    @ObservationIgnored var label = "" {
        didSet { if label != oldValue, isPresent { attach() } }
    }
    @ObservationIgnored var clicked: @MainActor () -> Void = {}
    @ObservationIgnored private let connection: OpaquePointer
    @ObservationIgnored private let windowPath: String
    @ObservationIgnored private var watch: guint = 0
    @ObservationIgnored private var subscription: guint = 0
    @ObservationIgnored private var isPresent = false

    init?(application: Application, window: ApplicationWindow) {
        let app = UnsafeMutableRawPointer(application.applicationPointer).assumingMemoryBound(to: GApplication.self)
        guard let connection = g_application_get_dbus_connection(app),
              let path = g_application_get_dbus_object_path(app) else { return nil }
        self.connection = connection
        let window = UnsafeMutableRawPointer(window.opaquePointer).assumingMemoryBound(to: GtkApplicationWindow.self)
        windowPath = "\(String(cString: path))/window/\(gtk_application_window_get_id(window))"
    }

    func show() {
        guard watch == 0 else { return }
        let me = Unmanaged.passUnretained(self).toOpaque()
        subscription = g_dbus_connection_signal_subscribe(
            connection, Self.name, Self.name, "Clicked", Self.path, nil, G_DBUS_SIGNAL_FLAGS_NONE,
            { _, _, _, _, _, _, data in MainActor.assumeIsolated { TaskPanel.from(data).clicked() } }, me, nil
        )
        // The add-on goes and comes back when the screen is locked.
        watch = g_bus_watch_name_on_connection(
            connection, Self.name, G_BUS_NAME_WATCHER_FLAGS_NONE,
            { _, _, _, data in
                MainActor.assumeIsolated {
                    TaskPanel.from(data).isPresent = true
                    TaskPanel.from(data).attach()
                }
            },
            { _, _, data in
                MainActor.assumeIsolated {
                    TaskPanel.from(data).isPresent = false
                    TaskPanel.from(data).isShown = false
                    TaskPanel.from(data).isSettled = true
                }
            },
            me, nil
        )
    }

    func hide() {
        guard watch != 0 else { return }
        g_bus_unwatch_name(watch)
        g_dbus_connection_signal_unsubscribe(connection, subscription)
        watch = 0
        if isPresent { call("Detach", nil) { _, _ in } }
        isPresent = false
        isShown = false
    }

    private nonisolated static func from(_ data: gpointer?) -> TaskPanel {
        // Lives as long as the app; `hide` ends the callbacks.
        Unmanaged<TaskPanel>.fromOpaque(data!).takeUnretainedValue()
    }

    private func attach() {
        var parts = [g_variant_new_object_path(windowPath), g_variant_new_string(label)]
        call("Attach", g_variant_new_tuple(&parts, gsize(parts.count))) { panel, succeeded in
            panel.isShown = succeeded && panel.isPresent
            panel.isSettled = true
        }
    }

    private func call(_ method: String, _ parameters: OpaquePointer?, then: @escaping @MainActor (TaskPanel, Bool) -> Void) {
        final class Reply {
            let panel: TaskPanel
            let then: @MainActor (TaskPanel, Bool) -> Void
            init(_ panel: TaskPanel, _ then: @escaping @MainActor (TaskPanel, Bool) -> Void) {
                (self.panel, self.then) = (panel, then)
            }
        }
        g_dbus_connection_call(
            connection, Self.name, Self.path, Self.name, method, parameters, nil, G_DBUS_CALL_FLAGS_NO_AUTO_START, 5000, nil,
            { source, result, data in
                let reply = Unmanaged<Reply>.fromOpaque(data!).takeRetainedValue()
                let answer = g_dbus_connection_call_finish(OpaquePointer(source), result, nil)
                if let answer { g_variant_unref(answer) }
                let succeeded = answer != nil
                MainActor.assumeIsolated { reply.then(reply.panel, succeeded) }
            },
            Unmanaged.passRetained(Reply(self, then)).toOpaque()
        )
    }
}
