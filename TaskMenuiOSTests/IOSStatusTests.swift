import SwiftUI
import XCTest
@testable import TaskMenu

/// The line under the title, the two cards of a conflict, and the search on
/// the home screen.
@MainActor
final class IOSStatusTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func note(
        error: String? = nil, offline: Bool = false, saved: Date? = nil, waiting: Int = 0, conflicts: Int = 0,
        signingOut: Bool = false
    ) -> StatusNote? {
        StatusNote.make(
            error: error, isOffline: offline, savedAt: saved, waitingCount: waiting, conflictCount: conflicts,
            isSigningOut: signingOut, now: now
        )
    }

    func testItSaysNothingWhileAllIsWell() {
        XCTAssertNil(note())
        XCTAssertNil(note(saved: now, waiting: 2), "changes on their way are not news")
    }

    func testTheMostUrgentComesFirst() {
        XCTAssertEqual(note(error: "No", offline: true, conflicts: 1)?.kind, .error)
        XCTAssertEqual(note(offline: true, waiting: 1, conflicts: 1, signingOut: true)?.kind, .signingOut)
        XCTAssertEqual(note(offline: true, waiting: 1, conflicts: 1)?.kind, .conflicts)
        XCTAssertEqual(note(offline: true, waiting: 1)?.kind, .offline)
    }

    func testItCounts() {
        XCTAssertEqual(note(offline: true, waiting: 1)?.text, "Offline. 1 change will be sent later.")
        XCTAssertEqual(note(offline: true, waiting: 3)?.text, "Offline. 3 changes will be sent later.")
        XCTAssertEqual(note(conflicts: 1)?.text, "1 change needs your review.")
        XCTAssertEqual(note(offline: true)?.text, "Offline.")
    }

    func testTheReviewShowsBothVersions() throws {
        func task(_ title: String, due: String?) -> TaskItem {
            TaskItem(
                id: "t", title: title, notes: nil, status: .needsAction, due: due, selfLink: nil, parent: nil,
                position: nil, updated: "2026-12-29T09:00:00.000Z"
            )
        }
        let before = task("Call", due: nil)
        let mine = task("Call Ana", due: "2026-12-31T00:00:00.000Z"), theirs = task("Call Ben", due: nil)
        let conflict = PendingEditConflict(
            edit: PendingEdit(id: UUID(), kind: .update(listID: "l", before: before, after: mine)),
            serverTask: theirs, reason: .changedElsewhere
        )
        let review = ConflictReview(conflict, accountEmail: nil, listTitle: "Home")
        XCTAssertEqual(review.place, "Home")
        XCTAssertEqual(review.mine.title, "Call Ana")
        XCTAssertEqual(review.googles.title, "Call Ben")
        XCTAssertEqual(review.googles.details, ["No date"])
        XCTAssertTrue(review.googles.heading.hasPrefix("Google Tasks · "))
        XCTAssertNotNil(review.mine.button)
        XCTAssertNotNil(review.googles.button)
    }

    func testTheSearchLooksInEveryList() async throws {
        let state = AppStateFactory.testing(LaunchOptions(arguments: ["TaskMenu", "--testing-window", "--accounts", "2"]))
        await state.refreshEverything()
        // The lists that are not on screen come after it.
        await state.refreshInBackground()
        XCTAssertTrue(state.findTasks("  ").isEmpty)
        let title = try XCTUnwrap(state.tasks(in: "seeded-due-dates").first).title
        let found = state.findTasks(" " + title.uppercased() + " ")
        XCTAssertEqual(found.first?.list.id, "seeded-due-dates")
        let all = state.findTasks("a")
        XCTAssertGreaterThan(Set(all.map(\.list.id)).count, 1)
        let firstDone = all.firstIndex(where: \.task.isCompleted) ?? all.endIndex
        XCTAssertTrue(all[firstDone...].allSatisfy(\.task.isCompleted), "open ones first")
        XCTAssertEqual(Set(all.map(\.id)).count, all.count)
    }

    func testARowNamesTheNewDay() async throws {
        let state = AppStateFactory.testing(LaunchOptions(arguments: ["TaskMenu", "--testing-window"]))
        await state.refreshEverything()
        await state.selectList("seeded-due-dates")
        let task = try XCTUnwrap(state.tasks.first { $0.id == "due-today" })
        func host(_ day: ShownDay) -> UIHostingController<DayHost<TaskRowDetails>> {
            UIHostingController(rootView: DayHost(
                day: day, content: TaskRowDetails(task: task, showsNotes: false, isPending: false)
            ))
        }
        // "Today" and "Yesterday" differ in width.
        func width(_ host: UIHostingController<DayHost<TaskRowDetails>>) -> CGFloat {
            host.sizeThatFits(in: CGSize(width: 1000, height: 1000)).width
        }
        let day = ShownDay()
        let row = host(day)
        let before = width(row)
        day.today = try XCTUnwrap(Calendar.current.date(byAdding: .day, value: 1, to: day.today))
        let expected = width(host(day))
        XCTAssertNotEqual(before, expected)
        for _ in 0..<400 where width(row) != expected { try await Task.sleep(for: .milliseconds(25)) }
        XCTAssertEqual(width(row), expected)
    }
}

@MainActor
@Observable
private final class ShownDay {
    var today = Calendar.current.startOfDay(for: Date())
}

/// Passes the day down as `RootView` does; `content` itself stays the same.
private struct DayHost<Content: View>: View {
    let day: ShownDay
    let content: Content

    var body: some View { content.environment(\.today, day.today) }
}
