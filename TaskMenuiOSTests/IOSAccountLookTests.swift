import SwiftUI
import XCTest
@testable import TaskMenu

/// An account's name, color, icon and place, as set in Settings.
@MainActor
final class IOSAccountLookTests: XCTestCase {
    private var state: AppState!
    private let first = TestingWindowAccountProvider.firstAccountID

    override func setUp() async throws {
        state = AppStateFactory.testing(
            LaunchOptions(arguments: ["TaskMenu", "--testing-window", "--accounts", "2"])
        )
        await state.refreshEverything()
    }

    func testNameColorAndIconShow() throws {
        let other = try XCTUnwrap(state.accounts.last?.id)
        state.setAccountShortName("Work", for: other)
        state.setAccountColor("#30D158", for: other)
        state.setAccountIcon("briefcase", for: other)
        let account = try XCTUnwrap(state.accounts.last)
        XCTAssertEqual(account.displayName, "Work")
        XCTAssertEqual(account.colorHex, "#30D158")
        XCTAssertEqual(account.iconName, "briefcase")
        state.setAccountShortName(" ", for: other)
        XCTAssertEqual(state.accounts.last?.displayName, "work@example.com", "without a name, the email")
    }

    func testDraggingMovesTheAccountAndItsLists() throws {
        let ids = state.accounts.map(\.id)
        XCTAssertEqual(ids.first, first)
        state.moveAccounts(from: IndexSet(integer: 0), to: 2)
        XCTAssertEqual(state.accounts.map(\.id), ids.reversed())
        XCTAssertEqual(state.taskLists.first?.accountID, ids.last)
        XCTAssertEqual(state.accounts.last?.isDefault, true, "the default account stays the default")
        state.moveAccounts(from: IndexSet(integer: 1), to: 0)
        XCTAssertEqual(state.accounts.map(\.id), ids)
        state.moveAccounts(from: IndexSet(integer: 0), to: 1)
        XCTAssertEqual(state.accounts.map(\.id), ids, "dropped where it was")
    }

    func testPickedColorsKeepTheirValue() {
        for hex in AccountPalette.colors {
            XCTAssertEqual(Color(hex: hex)?.accountHex, hex)
        }
        XCTAssertEqual(Color(.displayP3, red: 1, green: 0, blue: 0).accountHex, "#FF0000", "the nearest sRGB color")
        XCTAssertEqual(Color(white: 0.5).accountHex, "#808080")
    }

    func testEveryChoiceHasASpokenName() {
        XCTAssertEqual(Set(AccountPalette.colors.map(AccountPalette.name(of:))).count, AccountPalette.colors.count)
        XCTAssertEqual(AccountPalette.name(of: "#123456"), "Other color")
        XCTAssertEqual(AccountIcon.spokenName(of: "building.2"), "Building")
        XCTAssertEqual(AccountIcon.spokenName(of: "heart"), "Heart")
    }
}
