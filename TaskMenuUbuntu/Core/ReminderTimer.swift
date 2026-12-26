import Foundation

/// Reminders while TaskMenu is closed: the desktop's own scheduler (systemd)
/// starts `taskmenu --remind` when one is due, or soon after if the computer
/// was off then.
struct ReminderTimer: Sendable {
    static let name = "dev.nijaba.TaskMenu.reminders"
    /// The next ones; later ones come in as these pass while the app runs.
    static let most = 100
    let folder: URL
    let program: String
    /// Runs `systemctl --user` with these arguments.
    let control: @Sendable ([String]) -> Bool

    init(
        folder: URL = LoginItem.configFolder().appendingPathComponent("systemd/user"),
        program: String = LoginItem.program,
        control: @escaping @Sendable ([String]) -> Bool = ReminderTimer.systemctl
    ) {
        self.folder = folder
        self.program = program
        self.control = control
    }

    private var timer: URL { folder.appendingPathComponent("\(Self.name).timer") }
    private var service: URL { folder.appendingPathComponent("\(Self.name).service") }

    /// False when this desktop has no such scheduler.
    @discardableResult
    func set(_ times: [String]) -> Bool {
        let times = Array(Set(times)).sorted().prefix(Self.most)
        let files = FileManager.default
        guard !times.isEmpty else {
            guard files.fileExists(atPath: timer.path) else { return true }
            _ = control(["disable", "--now", timer.lastPathComponent])
            try? files.removeItem(at: timer)
            try? files.removeItem(at: service)
            return control(["daemon-reload"])
        }
        let contents = (timer: timerContents(Array(times)), service: serviceContents)
        if (try? String(contentsOf: timer, encoding: .utf8)) == contents.timer,
           (try? String(contentsOf: service, encoding: .utf8)) == contents.service { return true }
        do {
            try files.createDirectory(at: folder, withIntermediateDirectories: true)
            try contents.timer.write(to: timer, atomically: true, encoding: .utf8)
            try contents.service.write(to: service, atomically: true, encoding: .utf8)
        } catch {
            return false
        }
        guard control(["daemon-reload"]), control(["enable", timer.lastPathComponent]),
              control(["restart", timer.lastPathComponent])
        else {
            // Else the next try would take the files for a timer that runs.
            try? files.removeItem(at: timer)
            return false
        }
        return true
    }

    /// Runs only while the user is at the desktop, which has to show them.
    func timerContents(_ times: [String]) -> String {
        """
        [Unit]
        Description=Reminders of TaskMenu
        PartOf=graphical-session.target
        After=graphical-session.target

        [Timer]
        \(times.map { "OnCalendar=\($0)" }.joined(separator: "\n"))
        AccuracySec=10s
        Persistent=true

        [Install]
        WantedBy=graphical-session.target

        """
    }

    var serviceContents: String {
        // The escapes of systemd, for a folder with odd characters.
        let path = program.replacingOccurrences(of: "%", with: "%%")
        let quoted = path.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "$", with: "$$")
        return """
            [Unit]
            Description=Reminders of TaskMenu
            ConditionPathExists=\(path)

            [Service]
            Type=oneshot
            TimeoutStartSec=60
            ExecStart="\(quoted)" --remind

            """
    }

    /// As systemd writes a time: the user's own, or UTC for a fixed moment.
    static func time(of reminder: ReminderSchedule.Reminder, in calendar: Calendar) -> String? {
        guard let date = reminder.fireDate(in: calendar) else { return nil }
        var calendar = calendar
        if reminder.moment != nil { calendar.timeZone = .gmt }
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        let numbers = [parts.year, parts.month, parts.day, parts.hour, parts.minute, parts.second].compactMap(\.self)
        guard numbers.count == 6 else { return nil }
        let two = numbers.dropFirst().map { $0 < 10 ? "0\($0)" : "\($0)" }
        return "\(numbers[0])-\(two[0])-\(two[1]) \(two[2]):\(two[3]):\(two[4])" + (reminder.moment != nil ? " UTC" : "")
    }

    /// Whether this desktop has such a scheduler.
    static var isPossible: Bool {
        guard let folder = ProcessInfo.processInfo.environment["XDG_RUNTIME_DIR"] else { return false }
        return FileManager.default.fileExists(atPath: folder + "/systemd/private")
    }

    static func systemctl(_ arguments: [String]) -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = ["systemctl", "--user", "--quiet"] + arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return false }
        process.waitUntilExit()
        return process.terminationStatus == 0
    }
}
