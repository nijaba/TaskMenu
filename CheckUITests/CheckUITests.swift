import XCTest

/// Temporary: tries the three changes by tapping. Not for merging.
final class CheckUITests: XCTestCase {
    private var app: XCUIApplication!
    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    override func setUp() { continueAfterFailure = true }

    @MainActor private func launch(_ arguments: String..., turned: Bool = true) {
        XCUIDevice.shared.orientation = turned && isPad ? .landscapeLeft : .portrait
        app = XCUIApplication()
        app.launchArguments = ["--testing-window"] + arguments
        app.launch()
    }

    @MainActor private func picture(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name + (isPad ? "-ipad" : "-iphone"); shot.lifetime = .keepAlways; add(shot)
    }

    @MainActor private func expect(_ element: XCUIElement, _ what: String, line: UInt = #line) {
        if !element.waitForExistence(timeout: 10) {
            picture("missing-\(line)")
            let tree = XCTAttachment(string: app.debugDescription); tree.name = "tree-\(line)"; tree.lifetime = .keepAlways; add(tree)
            XCTFail("missing: " + what, line: line)
        }
    }

    @MainActor private func text(_ part: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", part)).firstMatch
    }

    @MainActor private func back() -> XCUIElement {
        let named = app.navigationBars.buttons["Seeded Tasks"]
        return named.exists ? named : app.navigationBars.buttons["BackButton"].firstMatch
    }

    @MainActor func testDetailsTakeTheListsPlaceAndBackSaves() throws {
        try XCTSkipUnless(isPad)
        launch("--list", "seeded-list")
        let info = app.buttons["Details of Another active task"]
        expect(info, "info button"); picture("list")
        info.tap()
        expect(app.navigationBars["Details"], "details"); sleep(1); picture("details")
        XCTAssertFalse(app.navigationBars["Details"].buttons["Close"].exists)
        XCTAssertFalse(info.exists && info.isHittable, "the list is covered")
        let title = app.textViews.matching(NSPredicate(format: "value CONTAINS 'Another active task'")).firstMatch
        let field = title.exists ? title : app.textFields.matching(NSPredicate(format: "value CONTAINS 'Another active task'")).firstMatch
        expect(field, "title field"); field.tap(); field.typeText(" typed")
        expect(back(), "back"); back().tap()
        let saved = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Details of' AND label CONTAINS 'typed'")).firstMatch
        expect(saved, "saved title"); picture("saved")
        // The sidebar's row of the list that shows goes back to it as well.
        saved.tap(); expect(app.navigationBars["Details"], "details again")
        let row = app.cells.containing(NSPredicate(format: "label CONTAINS 'Seeded Tasks'")).firstMatch
        expect(row, "sidebar row"); row.tap()
        XCTAssertTrue(app.navigationBars["Details"].waitForNonExistence(timeout: 5), "the list's row goes back")
        // Another list closes the details.
        if !app.navigationBars["Details"].exists { saved.tap(); expect(app.navigationBars["Details"], "details a third time") }
        app.cells.containing(NSPredicate(format: "label CONTAINS 'Due Dates'")).firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Details"].waitForNonExistence(timeout: 5))
        expect(app.buttons["Details of Standalone due today"], "other list"); picture("other-list")
    }

    @MainActor func testASubtaskOpensOverItsParent() throws {
        try XCTSkipUnless(isPad)
        launch("--list", "seeded-list", "--task", "active-parent")
        expect(app.navigationBars["Details"], "details from launch"); sleep(1)
        let subtask = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Active subtask aligned left'")).firstMatch
        expect(subtask, "subtask row"); subtask.tap()
        expect(text("Subtask of"), "parent row"); sleep(1); picture("subtask")
        let back = app.navigationBars.buttons["Details"].exists ? app.navigationBars.buttons["Details"] : back()
        back.tap()
        expect(subtask, "the parent again"); picture("parent-again")
    }

    @MainActor func testASearchResultInTheSidebarOpens() throws {
        try XCTSkipUnless(isPad)
        for turned in [true, false] {
            launch("--list", "seeded-list", turned: turned)
            if !turned {
                sleep(2)
                let toggle = app.navigationBars.buttons.firstMatch
                toggle.tap()
            }
            let field = app.searchFields["Search"].firstMatch
            expect(field, "search"); field.tap(); field.typeText("due in two")
            let result = text("Standalone due in two weeks")
            expect(result, "result"); result.tap()
            expect(app.navigationBars["Details"], "details of the result"); sleep(1); picture("search-\(turned ? "wide" : "upright")")
        }
    }

    @MainActor func testUpright() throws {
        try XCTSkipUnless(isPad)
        launch("--list", "seeded-list", "--task", "markdown-task", turned: false)
        expect(app.navigationBars["Details"], "details"); sleep(1); picture("upright-details")
    }

    @MainActor func testNoTwoListsAndTheMoveNote() {
        launch("--list", "seeded-list")
        let menu = app.buttons["List Options"].firstMatch
        expect(menu, "menu"); menu.tap(); sleep(1); picture("menu")
        XCTAssertFalse(app.buttons["Show Two Lists"].exists)
        app.buttons["Select Tasks"].tap(); sleep(1)
        for title in ["Active subtask aligned left", "Another active task"] {
            app.buttons[title].firstMatch.tap()
        }
        app.buttons["Move"].firstMatch.tap(); sleep(1); picture("move-note")
        expect(text("1 subtask stays with its parent"), "note")
    }

    @MainActor func testOnIPhoneDetailsStayASheetWithClose() throws {
        try XCTSkipIf(isPad)
        launch("--list", "seeded-list", "--task", "markdown-task")
        expect(app.buttons["Close"], "close"); sleep(1); picture("details")
        app.buttons["Close"].tap()
        XCTAssertTrue(app.buttons["Close"].waitForNonExistence(timeout: 5))
    }
}
