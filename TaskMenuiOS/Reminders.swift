import Observation
import UserNotifications

/// The task of a tapped reminder, until the screens open it.
@MainActor
@Observable
final class ReminderTaps {
    struct Target: Equatable {
        let listID: String
        let taskID: String
    }

    var target: Target?

    func open(identifier: String) {
        guard let (listID, taskID) = DueDateNotificationService.target(ofIdentifier: identifier) else { return }
        target = Target(listID: listID, taskID: taskID)
    }
}

/// What iOS asks about reminders: how to show one while the app is open, and
/// what a tap does.
///
/// The completion handlers are called on the main thread, where UIKit wants
/// them; the `async` versions of these methods may not do that.
final class ReminderDelegate: NSObject, UNUserNotificationCenterDelegate {
    private let taps: ReminderTaps

    init(taps: ReminderTaps) { self.taps = taps }

    /// The 9 AM reminder shows as usual. One that comes at once, for a task
    /// just made due today or just loaded, only goes to Notification Center:
    /// the task is already on screen.
    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler(
            notification.request.trigger is UNCalendarNotificationTrigger ? [.banner, .list, .sound] : [.list]
        )
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        if response.actionIdentifier == UNNotificationDefaultActionIdentifier {
            let identifier = response.notification.request.identifier
            Task { @MainActor [taps] in taps.open(identifier: identifier) }
        }
        completionHandler()
    }
}
