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
final class ReminderDelegate: NSObject, UNUserNotificationCenterDelegate {
    private let taps: ReminderTaps

    init(taps: ReminderTaps) { self.taps = taps }

    /// The 9 AM reminder shows as usual. One that comes at once, for a task
    /// just made due today or just loaded, only goes to Notification Center:
    /// the task is already on screen.
    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        notification.request.trigger is UNCalendarNotificationTrigger ? [.banner, .list, .sound] : [.list]
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        guard response.actionIdentifier == UNNotificationDefaultActionIdentifier else { return }
        await taps.open(identifier: response.notification.request.identifier)
    }
}
