import Adwaita
import CAdwaita
import Foundation
import Observation

/// TaskMenu's add-on for GNOME (GnomeExtension/extension.js), over D-Bus. It
/// does what an app cannot do itself on Wayland: place the task panel under its
/// icon, keep a window on top and take a shortcut in every app. It may be
/// missing, off, of an earlier version, or gone while the screen is locked.
@MainActor
@Observable
final class GnomeAddOn {
    enum Value {
        case text(String)
        case path(String)
        case flag(Bool)
        case number(Int)
        case pairs([(String, String)])
    }

    private static let name = "dev.nijaba.TaskMenu.Panel"
    private static let path = "/dev/nijaba/TaskMenu/Panel"
    /// GLib 2.90 no longer gives Swift its flags by their C names.
    private static let noAutoStart = GDBusCallFlags(rawValue: 1)

    /// Whether it runs now.
    private(set) var isPresent = false
    /// Whether that is known.
    private(set) var isSettled = false
    @ObservationIgnored private let connection: OpaquePointer
    @ObservationIgnored private let applicationPath: String
    @ObservationIgnored private var handlers: [String: @MainActor ([String]) -> Void] = [:]

    init?(application: Application) {
        let app = UnsafeMutableRawPointer(application.applicationPointer).assumingMemoryBound(to: GApplication.self)
        guard let connection = g_application_get_dbus_connection(app),
              let path = g_application_get_dbus_object_path(app) else { return nil }
        self.connection = connection
        applicationPath = String(cString: path)
        let me = Unmanaged.passUnretained(self).toOpaque()
        g_dbus_connection_signal_subscribe(
            connection, Self.name, Self.name, nil, Self.path, nil, GDBusSignalFlags(rawValue: 0),
            { _, _, _, _, signal, parameters, data in
                let signal = String(cString: signal!)
                let texts = (0..<g_variant_n_children(parameters)).map { index in
                    let value = g_variant_get_child_value(parameters, index)!
                    defer { g_variant_unref(value) }
                    return String(cString: g_variant_get_string(value, nil))
                }
                MainActor.assumeIsolated { GnomeAddOn.from(data).handlers[signal]?(texts) }
            },
            me, nil
        )
        g_bus_watch_name_on_connection(
            connection, Self.name, GBusNameWatcherFlags(rawValue: 0),
            { _, _, _, data in MainActor.assumeIsolated { GnomeAddOn.from(data).changed(isPresent: true) } },
            { _, _, data in MainActor.assumeIsolated { GnomeAddOn.from(data).changed(isPresent: false) } },
            me, nil
        )
    }

    private nonisolated static func from(_ data: gpointer?) -> GnomeAddOn {
        // Lives as long as the app.
        Unmanaged<GnomeAddOn>.fromOpaque(data!).takeUnretainedValue()
    }

    private func changed(isPresent: Bool) {
        self.isPresent = isPresent
        isSettled = true
    }

    /// Runs `handler` with the texts that come with the signal.
    func on(_ signal: String, _ handler: @escaping @MainActor ([String]) -> Void) { handlers[signal] = handler }

    /// The window's name for the add-on.
    func path(of window: ApplicationWindow) -> String {
        let window = UnsafeMutableRawPointer(window.opaquePointer).assumingMemoryBound(to: GtkApplicationWindow.self)
        return "\(applicationPath)/window/\(gtk_application_window_get_id(window))"
    }

    /// `then` hears whether it worked, and what a yes-or-no method said.
    func call(_ method: String, _ values: Value..., then: @escaping @MainActor (_ answer: Bool?) -> Void = { _ in }) {
        final class Reply {
            let then: @MainActor (Bool?) -> Void
            init(_ then: @escaping @MainActor (Bool?) -> Void) { self.then = then }
        }
        g_dbus_connection_call(
            connection, Self.name, Self.path, Self.name, method, Self.tuple(values), nil,
            Self.noAutoStart, 5000, nil,
            { source, result, data in
                let reply = Unmanaged<Reply>.fromOpaque(data!).takeRetainedValue()
                let answer = GnomeAddOn.answer(g_dbus_connection_call_finish(OpaquePointer(source), result, nil))
                MainActor.assumeIsolated { reply.then(answer) }
            },
            Unmanaged.passRetained(Reply(then)).toOpaque()
        )
    }

    /// Waits for the answer, for a second at most.
    func ask(_ method: String, _ values: Value...) -> Bool? {
        Self.answer(g_dbus_connection_call_sync(
            connection, Self.name, Self.path, Self.name, method, Self.tuple(values), nil,
            Self.noAutoStart, 1000, nil, nil
        ))
    }

    /// True for a method that answers nothing, nil for one that failed.
    private nonisolated static func answer(_ reply: OpaquePointer?) -> Bool? {
        guard let reply else { return nil }
        defer { g_variant_unref(reply) }
        guard g_variant_n_children(reply) > 0 else { return true }
        let value = g_variant_get_child_value(reply, 0)!
        defer { g_variant_unref(value) }
        return g_variant_get_boolean(value) != 0
    }

    private static func tuple(_ values: [Value]) -> OpaquePointer? {
        var parts = values.map { value in
            switch value {
            case let .text(text): g_variant_new_string(text)
            case let .path(path): g_variant_new_object_path(path)
            case let .flag(isOn): g_variant_new_boolean(isOn ? 1 : 0)
            case let .number(number): g_variant_new_int32(gint32(number))
            case let .pairs(pairs): Self.array(pairs)
            }
        }
        return g_variant_new_tuple(&parts, gsize(parts.count))
    }

    private static func array(_ pairs: [(String, String)]) -> OpaquePointer? {
        let type = g_variant_type_new("(ss)")
        defer { g_variant_type_free(type) }
        var parts = pairs.map { pair in
            var texts = [g_variant_new_string(pair.0), g_variant_new_string(pair.1)]
            return g_variant_new_tuple(&texts, 2)
        }
        return g_variant_new_array(type, &parts, gsize(parts.count))
    }
}
