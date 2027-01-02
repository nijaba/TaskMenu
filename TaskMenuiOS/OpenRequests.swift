import Foundation
import Observation

/// What a tapped reminder or widget asks for, until the screens open it.
@MainActor
@Observable
final class OpenRequests {
    struct Target: Equatable {
        let selection: Selection
        /// Nil opens just the list or view.
        var taskID: String?
    }

    var target: Target?

    /// The target, once. While a sheet is open it stays for later.
    func take(isHeld: Bool) -> Target? {
        guard !isHeld else { return nil }
        defer { target = nil }
        return target
    }

    /// A reminder.
    func open(identifier: String) {
        guard let (listID, taskID) = DueDateNotificationService.target(ofIdentifier: identifier) else { return }
        target = Target(selection: .list(listID), taskID: taskID)
    }

    /// A widget.
    func open(_ url: URL) {
        switch TaskWidgetDeepLink.parse(url) {
        case .list(let id): target = Target(selection: .list(id))
        case .view(let id): open(.view(id), taskID: nil)
        case .task(let id, let source): open(source, taskID: id)
        case nil: break
        }
    }

    private func open(_ source: TaskWidgetSource, taskID: String?) {
        switch source {
        case .list(let id): target = Target(selection: .list(id), taskID: taskID)
        case .view(let id): target = UUID(uuidString: id).map { Target(selection: .view($0), taskID: taskID) }
        }
    }
}
