import Foundation
import XCTest
@testable import TaskMenu

/// The shortcut for every app, and the timer for reminders while closed.
final class UbuntuDesktopTests: XCTestCase {
    func testShortcutOfTheMacIsTakenByTheKeysPlace() {
        XCTAssertEqual(ShortcutKeys.accelerator(.defaultShortcut), "<Alt><Shift><Super>0x1c")
        XCTAssertEqual(ShortcutKeys.name(.defaultShortcut), "Alt+Shift+Super+T")
    }

    func testPressedKeysMakeTheMacsShortcut() {
        // 28 is T: Linux's 20, and the 8 between its numbers and GTK's.
        XCTAssertEqual(
            ShortcutKeys.shortcut(key: 28, typing: "t", control: false, alt: true, shift: true, superKey: true),
            .defaultShortcut
        )
        let space = ShortcutKeys.shortcut(key: 65, typing: " ", control: true, alt: false, shift: false, superKey: false)
        XCTAssertEqual(space.map(ShortcutKeys.name), "Ctrl+Space")
        XCTAssertEqual(space.flatMap(ShortcutKeys.accelerator), "<Control>0x41")
    }

    func testKeysThatWouldTakeOrdinaryTypingAreRefused() {
        XCTAssertNil(ShortcutKeys.shortcut(key: 28, typing: "t", control: false, alt: false, shift: true, superKey: false))
        // Alt itself, pressed on the way to a shortcut.
        XCTAssertNil(ShortcutKeys.shortcut(key: 64, typing: "", control: false, alt: true, shift: false, superKey: false))
    }

    private final class Calls: @unchecked Sendable {
        var all: [[String]] = []
        var works = true
    }

    private func timer(_ calls: Calls, program: String = "/home/me/.local/bin/taskmenu") -> ReminderTimer {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return ReminderTimer(folder: folder, program: program) { calls.all.append($0); return calls.works }
    }

    func testTimerIsWrittenOnceAndRemovedWithTheLastReminder() throws {
        let calls = Calls()
        let timer = timer(calls)
        let file = timer.folder.appendingPathComponent("\(ReminderTimer.name).timer")
        XCTAssertTrue(timer.set([]))
        XCTAssertEqual(calls.all, [])

        XCTAssertTrue(timer.set(["2026-12-28 09:00:00", "2026-12-27 09:00:00", "2026-12-28 09:00:00"]))
        let text = try String(contentsOf: file, encoding: .utf8)
        XCTAssertTrue(text.contains("[Timer]\nOnCalendar=2026-12-27 09:00:00\nOnCalendar=2026-12-28 09:00:00\nAccuracySec"))
        XCTAssertEqual(calls.all.map(\.first), ["daemon-reload", "enable", "restart"])

        XCTAssertTrue(timer.set(["2026-12-27 09:00:00", "2026-12-28 09:00:00"]))
        XCTAssertEqual(calls.all.count, 3)

        XCTAssertTrue(timer.set([]))
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        XCTAssertEqual(calls.all[3], ["disable", "--now", "\(ReminderTimer.name).timer"])
    }

    func testTimerThatFailedIsTriedAgain() {
        let calls = Calls()
        calls.works = false
        let timer = timer(calls)
        XCTAssertFalse(timer.set(["2026-12-27 09:00:00"]))
        calls.works = true
        XCTAssertTrue(timer.set(["2026-12-27 09:00:00"]))
    }

    func testServiceStartsAProgramInAnOddFolder() {
        let text = timer(Calls(), program: "/opt/My 100% $Apps/taskmenu").serviceContents
        XCTAssertTrue(text.contains("ExecStart=\"/opt/My 100%% $$Apps/taskmenu\" --remind\n"))
    }

    func testTimesAreTheUsersOwnOrFixed() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Paris")!
        var reminder = ReminderSchedule.Reminder(identifier: "a", title: "A", body: "")
        reminder.components = DateComponents(year: 2026, month: 3, day: 5, hour: 9)
        XCTAssertEqual(ReminderTimer.time(of: reminder, in: calendar), "2026-03-05 09:00:00")
        reminder.moment = Date(timeIntervalSince1970: 1_772_700_000)
        XCTAssertEqual(ReminderTimer.time(of: reminder, in: calendar), "2026-03-05 08:40:00 UTC")
    }

    func testScheduleHandsItsTimesToTheTimer() async throws {
        let calls = Calls()
        let timer = timer(calls)
        let suite = "UbuntuDesktopTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        addTeardownBlock { UserDefaults.standard.removePersistentDomain(forName: suite) }
        let schedule = ReminderSchedule(defaults: defaults, timer: timer, show: { _ in }, withdraw: { _ in })
        await schedule.add(DueDateNotificationRequestData(
            identifier: "a", title: "A", body: "",
            trigger: .calendar(DateComponents(year: 2099, month: 3, day: 5, hour: 9))
        ))
        await schedule.planNow()
        let text = try String(
            contentsOf: timer.folder.appendingPathComponent("\(ReminderTimer.name).timer"), encoding: .utf8
        )
        XCTAssertTrue(text.contains("OnCalendar=2099-03-05 09:00:00\n"))
    }

    func testRemindIsNotPassedToGTK() {
        let options = LaunchOptions(arguments: ["taskmenu", "--remind"])
        XCTAssertTrue(options.onlyReminds)
        XCTAssertEqual(options.applicationArguments, ["taskmenu"])
    }
}
