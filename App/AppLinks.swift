import CAdwaita
import Synchronization

extension TaskAppLinkResolver {
    /// Asks the desktop which app opens a link, once per scheme per launch, as
    /// on the Mac.
    static let desktop = TaskAppLinkResolver { url in
        guard let scheme = url.scheme?.lowercased() else { return nil }
        return names.withLock { names in
            if let known = names[scheme] { return known }
            let name = appName(forScheme: scheme)
            names[scheme] = .some(name)
            return name
        }
    }

    private static let names = Mutex<[String: String?]>([:])

    private static func appName(forScheme scheme: String) -> String? {
        guard let app = g_app_info_get_default_for_uri_scheme(scheme) else { return nil }
        defer { g_object_unref(UnsafeMutableRawPointer(app)) }
        return g_app_info_get_display_name(app).map { String(cString: $0) }
    }
}
