import XCTest
@testable import TaskMenu

/// The size of the panel with one list, two, and panes.
@MainActor
final class PanelSizesTests: XCTestCase {
    private func makeState() throws -> (AppState, UserDefaults) {
        let name = "PanelSizesTests"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defaults.removePersistentDomain(forName: name)
        addTeardownBlock { UserDefaults(suiteName: name)?.removePersistentDomain(forName: name) }
        return (AppState(api: TestingWindowTasksAPI(), userDefaults: defaults), defaults)
    }

    private static let screen = CGSize(width: 1900, height: 1000)

    func testThePanelHasASizeForEachWayItShowsLists() async throws {
        let (state, _) = try makeState()
        XCTAssertEqual(state.panelSize(screen: Self.screen), CGSize(width: 380, height: 520))
        state.setPanelSize(CGSize(width: 420, height: 600), for: .one)
        state.sideBySideListsEnabled = true
        XCTAssertEqual(state.panelMode, .two)
        XCTAssertEqual(state.panelSize(screen: Self.screen), CGSize(width: 761, height: 600), "its height is shared")
        state.popoverShowsPanes = true
        XCTAssertEqual(state.panelMode, .panes)
        state.setPanelSize(CGSize(width: 900, height: 800), for: .panes)
        XCTAssertEqual(state.panelSize(screen: CGSize(width: 800, height: 700)), CGSize(width: 800, height: 700))
        state.popoverShowsPanes = false
        state.sideBySideListsEnabled = false
        XCTAssertEqual(state.panelSize(screen: Self.screen), CGSize(width: 420, height: 600))
        state.resetPopoverSizes()
        XCTAssertEqual(state.panelSize(screen: Self.screen), CGSize(width: 380, height: 520))
    }

    func testThePanelGrowsForItsPanes() async throws {
        let (state, _) = try makeState()
        state.popoverShowsPanes = true
        state.windowPaneLayout = .initial(sideBySide: true)
        let needed = state.windowPaneLayout.minimumSize
        XCTAssertEqual(state.panelSize(screen: Self.screen).width, needed.width)
        // Dragged, it grows only for a pane command, and only for what shows.
        state.setPanelSize(CGSize(width: 600, height: 520), for: .panes)
        XCTAssertEqual(state.panelSize(screen: Self.screen).width, 600)
        state.changePanelPanes(hidden: [WindowPaneLayout.editorPaneID]) {
            state.splitWindowPane(.secondary, toward: .right)
        }
        XCTAssertEqual(
            state.panelSize(screen: Self.screen).width,
            state.windowPaneLayout.hiding([WindowPaneLayout.editorPaneID]).minimumSize.width
        )
    }

    func testTheSizeOfAnEarlierVersionStays() async throws {
        let (state, defaults) = try makeState()
        for (key, value) in [("ubuntuPanelWidth", 841), ("ubuntuPanelHeight", 610), ("ubuntuPanelOneListWidth", 420)] {
            defaults.set(value, forKey: key)
        }
        state.takeOverPanelSize(from: defaults)
        XCTAssertEqual(state.popoverSize(sideBySide: false), CGSize(width: 420, height: 610))
        XCTAssertEqual(state.popoverSize(sideBySide: true), CGSize(width: 841, height: 610))
        state.resetPopoverSizes()
        state.takeOverPanelSize(from: defaults)
        XCTAssertFalse(state.hasCustomPopoverSize, "taken over once")
    }
}
