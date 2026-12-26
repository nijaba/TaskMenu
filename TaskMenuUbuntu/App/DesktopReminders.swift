import Adwaita
import CAdwaita
import Foundation

/// Shows reminders as the desktop's notifications. A click opens the task.
@MainActor
final class DesktopReminders {
    private static let action = "open-task"
    private let application: Application
    let schedule: ReminderSchedule
    /// Called with the reminder clicked.
    var onOpen: @MainActor (_ identifier: String) -> Void = { _ in }

    init(application: Application, defaults: sending UserDefaults) {
        self.application = application
        let app = SendableApplication(application: application)
        schedule = ReminderSchedule(
            defaults: defaults,
            show: { reminder in await MainActor.run { Self.show(reminder, in: app.application) } },
            withdraw: { identifier in await MainActor.run { app.application.withdrawNotification(id: identifier) } }
        )
        addAction()
    }

    private struct SendableApplication: @unchecked Sendable { let application: Application }

    private static func gApplication(_ application: Application) -> UnsafeMutablePointer<GApplication> {
        UnsafeMutableRawPointer(application.applicationPointer).assumingMemoryBound(to: GApplication.self)
    }

    private static func show(_ reminder: ReminderSchedule.Reminder, in application: Application) {
        guard let notification = g_notification_new(reminder.title) else { return }
        defer { g_object_unref(UnsafeMutableRawPointer(notification)) }
        g_notification_set_body(notification, reminder.body)
        g_notification_set_default_action_and_target_value(
            notification, "app.\(action)", g_variant_new_string(reminder.identifier)
        )
        g_application_send_notification(gApplication(application), reminder.identifier, notification)
    }

    private func addAction() {
        let type = g_variant_type_new("s")
        defer { g_variant_type_free(type) }
        guard let action = g_simple_action_new(Self.action, type) else { return }
        let callback: @convention(c) (UnsafeMutableRawPointer, OpaquePointer?, UnsafeMutableRawPointer) -> Void = { _, target, data in
            guard let target, let text = g_variant_get_string(target, nil) else { return }
            let identifier = String(cString: text)
            let reminders = Unmanaged<DesktopReminders>.fromOpaque(data).takeUnretainedValue()
            MainActor.assumeIsolated { reminders.onOpen(identifier) }
        }
        // Lives as long as the app.
        g_signal_connect_data(
            UnsafeMutableRawPointer(action), "activate", unsafeBitCast(callback, to: GCallback.self),
            Unmanaged.passRetained(self).toOpaque(), nil, GConnectFlags(rawValue: 0)
        )
        g_action_map_add_action(
            OpaquePointer(UnsafeMutableRawPointer(application.applicationPointer)), OpaquePointer(UnsafeMutableRawPointer(action))
        )
    }
}
