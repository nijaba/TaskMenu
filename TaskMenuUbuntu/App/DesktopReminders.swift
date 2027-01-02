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

    init(application: Application, defaults: sending UserDefaults, timer: ReminderTimer? = nil) {
        self.application = application
        let app = SendableApplication(application: application)
        schedule = ReminderSchedule(
            defaults: defaults,
            timer: timer,
            show: { reminder in await MainActor.run { Self.show(reminder, in: app.application) } },
            withdraw: { identifier in await MainActor.run { app.application.withdrawNotification(id: identifier) } }
        )
        addAction()
    }

    /// All that `taskmenu --remind` does. A running app shows them itself.
    static func remind(in application: Application) {
        let reminders = DesktopReminders(application: application, defaults: SavingUserDefaults.app)
        application.hold()
        Task {
            if !isAppRunning(application) {
                await reminders.schedule.fireDue()
                SavingUserDefaults.app.synchronize()
                // GTK sends them on its way out of this turn.
                try? await Task.sleep(for: .seconds(1))
            }
            application.quit()
        }
    }

    private static func isAppRunning(_ application: Application) -> Bool {
        var name = [g_variant_new_string(TaskMenuApp.id)]
        guard let connection = g_application_get_dbus_connection(gApplication(application)),
              let answer = g_dbus_connection_call_sync(
                  connection, "org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus", "NameHasOwner",
                  g_variant_new_tuple(&name, 1), nil, GDBusCallFlags(rawValue: 0), 5000, nil, nil
              ), let value = g_variant_get_child_value(answer, 0)
        else { return false }
        defer {
            g_variant_unref(value)
            g_variant_unref(answer)
        }
        return g_variant_get_boolean(value) != 0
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
