import Foundation
// Stand-in: grants nothing, delivers nothing. A real app needs org.freedesktop.Notifications plus its own scheduler.
public enum UNAuthorizationStatus: Sendable { case notDetermined, denied, authorized, provisional, ephemeral }
public struct UNNotificationSettings: Sendable { public let authorizationStatus: UNAuthorizationStatus }
public struct UNAuthorizationOptions: OptionSet, Sendable { public let rawValue: Int; public init(rawValue: Int) { self.rawValue = rawValue }; public static let alert = Self(rawValue: 1), badge = Self(rawValue: 2), sound = Self(rawValue: 4) }
open class UNNotificationTrigger {}
public final class UNCalendarNotificationTrigger: UNNotificationTrigger { public let dateComponents: DateComponents; public init(dateMatching d: DateComponents, repeats: Bool) { dateComponents = d } }
public final class UNTimeIntervalNotificationTrigger: UNNotificationTrigger { public let timeInterval: TimeInterval; public init(timeInterval t: TimeInterval, repeats: Bool) { timeInterval = t } }
public final class UNNotificationSound: Sendable { public static let `default` = UNNotificationSound() }
public final class UNMutableNotificationContent { public init() {}; public var title = "", body = "", sound: UNNotificationSound? }
public final class UNNotificationRequest { public let identifier: String, content: UNMutableNotificationContent, trigger: UNNotificationTrigger?
    public init(identifier: String, content: UNMutableNotificationContent, trigger: UNNotificationTrigger?) { self.identifier = identifier; self.content = content; self.trigger = trigger } }
public final class UNNotification { public let request: UNNotificationRequest; init(request: UNNotificationRequest) { self.request = request } }
public final class UNUserNotificationCenter: @unchecked Sendable {
    static let shared = UNUserNotificationCenter()
    public static func current() -> UNUserNotificationCenter { shared }
    public func getNotificationSettings(_ h: @escaping @Sendable (UNNotificationSettings) -> Void) { h(.init(authorizationStatus: .denied)) }
    public func requestAuthorization(options: UNAuthorizationOptions, _ h: @escaping @Sendable (Bool, (any Error)?) -> Void) { h(false, nil) }
    public func getPendingNotificationRequests(_ h: @escaping @Sendable ([UNNotificationRequest]) -> Void) { h([]) }
    public func getDeliveredNotifications(_ h: @escaping @Sendable ([UNNotification]) -> Void) { h([]) }
    public func add(_ r: UNNotificationRequest, _ h: @escaping @Sendable ((any Error)?) -> Void) { h(nil) }
    public func removePendingNotificationRequests(withIdentifiers: [String]) {}
    public func removeDeliveredNotifications(withIdentifiers: [String]) {}
    public func removeAllPendingNotificationRequests() {}
    public func removeAllDeliveredNotifications() {}
}
