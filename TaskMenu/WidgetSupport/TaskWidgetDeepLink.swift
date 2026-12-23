import Foundation

/// Strict `taskmenu://widget/list?id=<percent-encoded google list id>` (or
/// `taskmenu://widget/view?id=<saved view id>`) deep link, and on iOS
/// `taskmenu://widget/task?id=<task id>&in=<TaskWidgetSource identifier>`. This type only builds and parses the URL; routing it into the
/// popover (activating TaskMenu, bootstrapping lists, calling
/// `AppState.selectList`, presenting `StatusBarController`) is app-only
/// behavior owned elsewhere, not this file.
enum TaskWidgetDeepLink: Sendable, Equatable {
    case list(id: String)
    case view(id: String)
    /// A task, and the list or view it was tapped in.
    case task(id: String, in: TaskWidgetSource)

    /// Conservative bound on the `id` query value, matching the contract.
    /// Google list ids are short; this only guards against a pathological
    /// or malicious URL, not a realistic id.
    static let maxListIDLength = 512

    private static let host = "widget"
    private static let listPath = "/list"
    private static let viewPath = "/view"
    private static let taskPath = "/task"

    /// Builds a `taskmenu://widget/list?id=...` URL for `listID`. Returns
    /// `nil` for an id that could never round-trip through `parse(_:)`
    /// (empty or over `maxListIDLength`) rather than producing a URL this
    /// type would itself reject.
    static func url(forListID listID: String) -> URL? {
        guard !listID.isEmpty, listID.count <= maxListIDLength else { return nil }

        var components = URLComponents()
        components.scheme = TaskWidgetConstants.deepLinkScheme
        components.host = host
        components.path = listPath
        components.queryItems = [URLQueryItem(name: "id", value: listID)]
        return components.url
    }

    /// `taskmenu://widget/view?id=<saved view id>`.
    static func url(forViewID viewID: String) -> URL? {
        guard !viewID.isEmpty, viewID.count <= maxListIDLength else { return nil }

        var components = URLComponents()
        components.scheme = TaskWidgetConstants.deepLinkScheme
        components.host = host
        components.path = viewPath
        components.queryItems = [URLQueryItem(name: "id", value: viewID)]
        return components.url
    }

    static func url(forTaskID taskID: String, in source: TaskWidgetSource) -> URL? {
        guard !taskID.isEmpty, taskID.count <= maxListIDLength, source.identifier.count <= maxListIDLength else { return nil }

        var components = URLComponents()
        components.scheme = TaskWidgetConstants.deepLinkScheme
        components.host = host
        components.path = taskPath
        components.queryItems = [URLQueryItem(name: "id", value: taskID), URLQueryItem(name: "in", value: source.identifier)]
        return components.url
    }

    /// Parses `url` into a `TaskWidgetDeepLink`. Accepts only:
    /// - scheme `taskmenu`;
    /// - host `widget`;
    /// - path `/list` (a list) or `/view` (a saved view, by its UUID string);
    /// - exactly one query item named `id` with a nonempty value no longer
    ///   than `maxListIDLength`;
    /// - or path `/task`, with one such `id` and one `in` that names a list
    ///   or a view.
    ///
    /// Anything else — wrong scheme/host/path, a missing, duplicate, or
    /// empty `id`, or an oversized `id` — parses to `nil`. This function has
    /// no side effects; it never activates the app or touches `AppState`.
    static func parse(_ url: URL) -> TaskWidgetDeepLink? {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return nil
        }
        guard components.scheme == TaskWidgetConstants.deepLinkScheme else { return nil }
        guard components.host == host else { return nil }

        func value(_ name: String) -> String? {
            let items = (components.queryItems ?? []).filter { $0.name == name }
            guard items.count == 1, let value = items[0].value, !value.isEmpty, value.count <= maxListIDLength else {
                return nil
            }
            return value
        }

        guard let id = value("id") else { return nil }
        switch components.path {
        case listPath: return .list(id: id)
        case viewPath: return .view(id: id)
        case taskPath: return value("in").flatMap(TaskWidgetSource.init(identifier:)).map { .task(id: id, in: $0) }
        default: return nil
        }
    }
}
