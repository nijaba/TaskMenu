import Foundation

/// Keeps the reminders to come and says when one is due, which on Apple's
/// systems the system does. The desktop only shows them. While the app runs it
/// looks itself; `timer` is for when it does not. One missed today comes at the
/// next start.
actor ReminderSchedule: UserNotificationCenterClientProtocol {
    struct Reminder: Codable, Sendable, Equatable {
        let identifier: String
        let title: String
        let body: String
        /// A day and time where the user is, or a fixed moment.
        var components: DateComponents?
        var moment: Date?

        func fireDate(in calendar: Calendar) -> Date? {
            moment ?? components.flatMap { calendar.date(from: $0) }
        }
    }

    private struct Saved: Codable {
        var pending: [Reminder] = []
        /// Shown, and not taken back since.
        var delivered: [String] = []
    }

    private static let key = "ubuntuReminders"
    private nonisolated(unsafe) let defaults: UserDefaults
    private let calendar: Calendar
    private let now: @Sendable () -> Date
    private let show: @Sendable (Reminder) async -> Void
    private let withdraw: @Sendable (_ identifier: String) async -> Void
    private var saved: Saved
    private var loop: Task<Void, Never>?
    private let timer: ReminderTimer?
    private var planning: Task<Void, Never>?

    init(
        defaults: UserDefaults,
        calendar: Calendar = .current,
        now: @escaping @Sendable () -> Date = Date.init,
        timer: ReminderTimer? = nil,
        show: @escaping @Sendable (Reminder) async -> Void,
        withdraw: @escaping @Sendable (_ identifier: String) async -> Void
    ) {
        self.defaults = defaults
        self.calendar = calendar
        self.now = now
        self.timer = timer
        self.show = show
        self.withdraw = withdraw
        saved = defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(Saved.self, from: $0) } ?? Saved()
    }

    /// Looks every half minute rather than sleeping until the next one: a
    /// computer that was asleep, or a changed clock, would put that off.
    func run() {
        guard loop == nil else { return }
        planSoon()
        loop = Task { [weak self] in
            while !Task.isCancelled {
                await self?.fireDue()
                try? await Task.sleep(for: .seconds(30))
            }
        }
    }

    /// Shows what is due. One of an earlier day is no longer true.
    func fireDue() async {
        let date = now()
        let due = saved.pending.filter { $0.fireDate(in: calendar).map { $0 <= date } ?? true }
        guard !due.isEmpty else { return }
        let today = due.filter { $0.fireDate(in: calendar).map { calendar.isDate($0, inSameDayAs: date) } ?? false }
        saved.pending.removeAll { due.contains($0) }
        saved.delivered.removeAll { id in today.contains { $0.identifier == id } }
        saved.delivered += today.map(\.identifier)
        save()
        for reminder in today { await show(reminder) }
    }

    private func save() {
        defaults.set(try? JSONEncoder().encode(saved), forKey: Self.key)
        planSoon()
    }

    /// Changes made together are planned together.
    private func planSoon() {
        guard timer != nil else { return }
        planning?.cancel()
        planning = Task {
            try? await Task.sleep(for: .seconds(1))
            if !Task.isCancelled { planNow() }
        }
    }

    /// Before the app ends.
    func planNow() {
        planning?.cancel()
        timer?.set(saved.pending.compactMap { ReminderTimer.time(of: $0, in: calendar) })
    }

    // MARK: - UserNotificationCenterClientProtocol

    func authorizationStatus() -> NotificationAuthorizationStatus { .authorized }

    func requestAuthorization() -> Bool { true }

    func pendingNotificationRequests() -> [PendingNotificationRequestData] {
        saved.pending.map { reminder in
            let trigger: DueDateNotificationTrigger? = reminder.components.map { .calendar($0) }
                ?? reminder.moment.map { .timeInterval(max($0.timeIntervalSince(now()), 1)) }
            return PendingNotificationRequestData(identifier: reminder.identifier, trigger: trigger)
        }
    }

    func deliveredNotificationIdentifiers() -> [String] { saved.delivered }

    func add(_ request: DueDateNotificationRequestData) {
        var reminder = Reminder(identifier: request.identifier, title: request.title, body: request.body)
        switch request.trigger {
        case .calendar(let components): reminder.components = components
        case .timeInterval(let interval): reminder.moment = now().addingTimeInterval(interval)
        }
        saved.pending.removeAll { $0.identifier == request.identifier }
        saved.pending.append(reminder)
        save()
    }

    func removePendingNotificationRequests(withIdentifiers identifiers: [String]) {
        saved.pending.removeAll { identifiers.contains($0.identifier) }
        save()
    }

    func removeDeliveredNotifications(withIdentifiers identifiers: [String]) async {
        let shown = saved.delivered.filter(identifiers.contains)
        saved.delivered.removeAll(where: identifiers.contains)
        save()
        for identifier in shown { await withdraw(identifier) }
    }

    func removeAllPendingNotificationRequests() {
        saved.pending = []
        save()
    }

    func removeAllDeliveredNotifications() async {
        await removeDeliveredNotifications(withIdentifiers: saved.delivered)
    }
}
