import Adwaita
import CAdwaita
import Foundation
import Observation

/// The icon in the top bar, with a menu. GTK has none: this speaks the
/// protocol that Ubuntu's own AppIndicators extension and KDE show icons for
/// (org.kde.StatusNotifierItem, and com.canonical.dbusmenu for the menu).
@MainActor
@Observable
final class TopBarIcon {
    struct Item {
        /// Empty for a line between items.
        let title: String
        /// Gets the desktop's leave to take the focus, if it gave one.
        var action: @MainActor (_ token: String?) -> Void = { _ in }
    }

    private static let itemPath = "/StatusNotifierItem"
    private nonisolated static let menuPath = "/StatusNotifierItem/Menu"
    private static let watcher = "org.kde.StatusNotifierWatcher"

    /// Whether the desktop shows it. False without a place for such icons.
    var isShown: Bool { isPlaced && isWanted }
    /// Whether the desktop has the icon, drawn or not.
    private(set) var isPlaced = false
    /// Beside the icon, empty for the icon alone. Ubuntu's extension reads
    /// this addition to the protocol; KDE shows the icon alone.
    @ObservationIgnored var label = "" {
        didSet {
            guard label != oldValue, watch != 0 else { return }
            g_dbus_connection_emit_signal(
                connection, nil, Self.itemPath, "org.kde.StatusNotifierItem", "XAyatanaNewLabel",
                Self.variant("('\(label)', '')", "(ss)"), nil
            )
        }
    }
    @ObservationIgnored private let connection: OpaquePointer
    @ObservationIgnored private let items: [Item]
    @ObservationIgnored private var watch: guint = 0
    @ObservationIgnored private var token: String?
    private var isWanted = false

    init?(application: Application, items: [Item]) {
        let app = UnsafeMutableRawPointer(application.applicationPointer).assumingMemoryBound(to: GApplication.self)
        guard let connection = g_application_get_dbus_connection(app) else { return nil }
        self.connection = connection
        self.items = items
    }

    func show() {
        guard !isWanted else { return }
        isWanted = true
        if watch != 0 { sendStatus() } else { place() }
    }

    /// Gives the icon to the desktop, not drawn before `show`.
    func place() {
        guard watch == 0 else { return }
        register(Self.itemInterface, at: Self.itemPath)
        register(Self.menuInterface, at: Self.menuPath)
        // The place for icons can come later than the app at login, and comes
        // anew when the desktop's extension restarts.
        watch = g_bus_watch_name_on_connection(
            connection, Self.watcher, GBusNameWatcherFlags(rawValue: 0),
            { _, _, _, data in TopBarIcon.from(data).announce() },
            { _, _, data in MainActor.assumeIsolated { TopBarIcon.from(data).isPlaced = false } },
            Unmanaged.passUnretained(self).toOpaque(), nil
        )
    }

    /// The desktop keeps an icon as long as its app runs, whatever the app
    /// takes back, but does not draw one that calls itself passive.
    func hide() {
        guard isWanted else { return }
        isWanted = false
        sendStatus()
    }

    private var status: String { isWanted ? "Active" : "Passive" }

    private func sendStatus() {
        g_dbus_connection_emit_signal(
            connection, nil, Self.itemPath, "org.kde.StatusNotifierItem", "NewStatus",
            Self.variant("('\(status)',)", "(s)"), nil
        )
    }

    private nonisolated static func from(_ data: gpointer?) -> TopBarIcon {
        // Lives as long as the app.
        Unmanaged<TopBarIcon>.fromOpaque(data!).takeUnretainedValue()
    }

    private nonisolated func announce() {
        MainActor.assumeIsolated {
            g_dbus_connection_call(
                connection, Self.watcher, "/StatusNotifierWatcher", Self.watcher, "RegisterStatusNotifierItem",
                Self.variant("('\(Self.itemPath)',)", "(s)"), nil, GDBusCallFlags(rawValue: 0), -1, nil,
                { source, result, data in
                    guard let answer = g_dbus_connection_call_finish(OpaquePointer(source), result, nil) else { return }
                    g_variant_unref(answer)
                    MainActor.assumeIsolated { TopBarIcon.from(data).isPlaced = true }
                },
                Unmanaged.passUnretained(self).toOpaque()
            )
        }
    }

    private func register(_ interface: String, at path: String) {
        guard let node = g_dbus_node_info_new_for_xml(interface, nil) else { return }
        defer { g_dbus_node_info_unref(node) }
        var table = GDBusInterfaceVTable()
        table.method_call = { _, _, _, _, method, parameters, invocation, data in
            let method = String(cString: method!)
            MainActor.assumeIsolated {
                let reply = TopBarIcon.from(data).answer(method, parameters)
                g_dbus_method_invocation_return_value(invocation, reply)
            }
        }
        table.get_property = { _, _, _, _, property, _, data in
            let property = String(cString: property!)
            if property == "XAyatanaLabel" {
                let label = MainActor.assumeIsolated { TopBarIcon.from(data).label }
                return TopBarIcon.variant("'\(label)'", nil)
            }
            if property == "Status" {
                let status = MainActor.assumeIsolated { TopBarIcon.from(data).status }
                return TopBarIcon.variant("'\(status)'", nil)
            }
            return TopBarIcon.properties[property].flatMap { TopBarIcon.variant($0, nil) }
        }
        g_dbus_connection_register_object(
            connection, path, node.pointee.interfaces[0], &table, Unmanaged.passUnretained(self).toOpaque(), nil, nil
        )
    }

    // MARK: - Answers

    /// In GVariant's text format.
    private nonisolated static let properties: [String: String] = [
        "Category": "'ApplicationStatus'", "Id": "'taskmenu'", "Title": "'TaskMenu'",
        "IconName": "'\(TaskMenuApp.id)-symbolic'", "IconThemePath": "'\(iconFolder)'",
        "Menu": "objectpath '\(menuPath)'", "ItemIsMenu": "true",
        "XAyatanaLabelGuide": "''", "Version": "uint32 3", "TextDirection": "'ltr'",
    ]

    /// Where install.sh puts the icon, which the desktop may not search.
    private nonisolated static var iconFolder: String {
        let program = URL(fileURLWithPath: "/proc/self/exe").resolvingSymlinksInPath()
        let folder = program.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("share/icons").path
        return folder.contains("'") || folder.contains("\\") ? "" : folder
    }

    private func answer(_ method: String, _ parameters: OpaquePointer?) -> OpaquePointer? {
        switch method {
        case "GetLayout":
            let children = items.indices.map { "<(\($0 + 1), \(properties(of: $0)), @av [])>" }.joined(separator: ", ")
            return Self.variant("(1, (0, {'children-display': <'submenu'>}, [\(children)]))", "(u(ia{sv}av))")
        case "GetGroupProperties":
            let all = items.indices.map { "(\($0 + 1), \(properties(of: $0)))" }.joined(separator: ", ")
            return Self.variant("([\(all)],)", "(a(ia{sv}))")
        case "GetProperty":
            return Self.variant("(<''>,)", "(v)")
        case "Event":
            if let parameters { press(parameters) }
            return nil
        case "EventGroup":
            if let parameters {
                let events = g_variant_get_child_value(parameters, 0)!
                defer { g_variant_unref(events) }
                for index in 0..<g_variant_n_children(events) {
                    let event = g_variant_get_child_value(events, index)!
                    press(event)
                    g_variant_unref(event)
                }
            }
            return Self.variant("(@ai [],)", "(ai)")
        case "AboutToShow":
            return Self.variant("(false,)", "(b)")
        case "AboutToShowGroup":
            return Self.variant("(@ai [], @ai [])", "(aiai)")
        case "ProvideXdgActivationToken":
            // Comes right before a click, whose action runs with it.
            token = parameters.map(Self.text)
            return nil
        case "Activate":
            items.first?.action(takeToken())
            return nil
        default:
            return nil
        }
    }

    /// Good for one use.
    private func takeToken() -> String? {
        defer { token = nil }
        return token
    }

    /// The text in a method's only argument.
    private nonisolated static func text(_ parameters: OpaquePointer) -> String {
        let value = g_variant_get_child_value(parameters, 0)!
        defer { g_variant_unref(value) }
        return String(cString: g_variant_get_string(value, nil))
    }

    private func properties(of index: Int) -> String {
        let title = items[index].title
        return title.isEmpty ? "{'type': <'separator'>}" : "{'label': <'\(title)'>}"
    }

    /// `event` starts with the item's number and what happened to it.
    private func press(_ event: OpaquePointer) {
        let number = g_variant_get_child_value(event, 0)!
        let kind = g_variant_get_child_value(event, 1)!
        defer {
            g_variant_unref(number)
            g_variant_unref(kind)
        }
        let index = Int(g_variant_get_int32(number)) - 1
        guard items.indices.contains(index), String(cString: g_variant_get_string(kind, nil)) == "clicked" else { return }
        let action = items[index].action
        // After the answer, since the action can end the app.
        let token = takeToken()
        Task { action(token) }
    }

    private nonisolated static func variant(_ text: String, _ type: String?) -> OpaquePointer? {
        let type = type.flatMap { g_variant_type_new($0) }
        defer { if let type { g_variant_type_free(type) } }
        return g_variant_parse(type, text, nil, nil, nil)
    }

    // MARK: - Interfaces

    private static let itemInterface = """
        <node><interface name="org.kde.StatusNotifierItem">
          <property name="Category" type="s" access="read"/>
          <property name="Id" type="s" access="read"/>
          <property name="Title" type="s" access="read"/>
          <property name="Status" type="s" access="read"/>
          <property name="IconName" type="s" access="read"/>
          <property name="IconThemePath" type="s" access="read"/>
          <property name="Menu" type="o" access="read"/>
          <property name="ItemIsMenu" type="b" access="read"/>
          <property name="XAyatanaLabel" type="s" access="read"/>
          <property name="XAyatanaLabelGuide" type="s" access="read"/>
          <method name="Activate"><arg type="i" direction="in"/><arg type="i" direction="in"/></method>
          <method name="SecondaryActivate"><arg type="i" direction="in"/><arg type="i" direction="in"/></method>
          <method name="ContextMenu"><arg type="i" direction="in"/><arg type="i" direction="in"/></method>
          <method name="Scroll"><arg type="i" direction="in"/><arg type="s" direction="in"/></method>
          <method name="ProvideXdgActivationToken"><arg type="s" direction="in"/></method>
          <signal name="NewIcon"/>
          <signal name="NewStatus"><arg type="s"/></signal>
          <signal name="XAyatanaNewLabel"><arg type="s"/><arg type="s"/></signal>
        </interface></node>
        """

    private static let menuInterface = """
        <node><interface name="com.canonical.dbusmenu">
          <property name="Version" type="u" access="read"/>
          <property name="TextDirection" type="s" access="read"/>
          <method name="GetLayout">
            <arg type="i" direction="in"/><arg type="i" direction="in"/><arg type="as" direction="in"/>
            <arg type="u" direction="out"/><arg type="(ia{sv}av)" direction="out"/>
          </method>
          <method name="GetGroupProperties">
            <arg type="ai" direction="in"/><arg type="as" direction="in"/><arg type="a(ia{sv})" direction="out"/>
          </method>
          <method name="GetProperty">
            <arg type="i" direction="in"/><arg type="s" direction="in"/><arg type="v" direction="out"/>
          </method>
          <method name="Event">
            <arg type="i" direction="in"/><arg type="s" direction="in"/><arg type="v" direction="in"/>
            <arg type="u" direction="in"/>
          </method>
          <method name="EventGroup"><arg type="a(isvu)" direction="in"/><arg type="ai" direction="out"/></method>
          <method name="AboutToShow"><arg type="i" direction="in"/><arg type="b" direction="out"/></method>
          <method name="AboutToShowGroup">
            <arg type="ai" direction="in"/><arg type="ai" direction="out"/><arg type="ai" direction="out"/>
          </method>
          <signal name="LayoutUpdated"><arg type="u"/><arg type="i"/></signal>
          <signal name="ItemsPropertiesUpdated"><arg type="a(ia{sv})"/><arg type="a(ias)"/></signal>
        </interface></node>
        """
}
