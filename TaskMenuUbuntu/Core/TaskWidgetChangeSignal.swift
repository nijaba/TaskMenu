import Foundation

/// The Mac's `TaskWidgetChangeSignal`, which goes through Darwin's
/// notification center. Ubuntu has no widget, so this one stays in the app.
struct TaskWidgetChangeSignal: Sendable {
    let notificationName: String

    init(notificationName: String = TaskWidgetConstants.changeNotificationName) {
        self.notificationName = notificationName
    }

    func post() {
        NotificationCenter.default.post(name: .init(notificationName), object: nil)
    }

    @discardableResult
    func startObserving(_ handler: @escaping @Sendable () -> Void) -> TaskWidgetChangeSignalToken {
        TaskWidgetChangeSignalToken(observer: NotificationCenter.default.addObserver(
            forName: .init(notificationName), object: nil, queue: nil
        ) { _ in handler() })
    }

    func changes() -> AsyncStream<Void> {
        AsyncStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            let token = startObserving { continuation.yield() }
            continuation.onTermination = { _ in stopObserving(token) }
        }
    }

    func stopObserving(_ token: TaskWidgetChangeSignalToken) {
        NotificationCenter.default.removeObserver(token.observer)
    }
}

final class TaskWidgetChangeSignalToken: @unchecked Sendable {
    fileprivate let observer: any NSObjectProtocol

    fileprivate init(observer: any NSObjectProtocol) { self.observer = observer }
}
