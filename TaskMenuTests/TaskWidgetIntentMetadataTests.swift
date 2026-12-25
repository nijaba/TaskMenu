import XCTest
@testable import TaskMenu

/// Checks the App Intents metadata Xcode extracts for the widget extension.
/// macOS builds Edit Widget from this file, not from the code: a value it
/// could not extract leaves the panel saying "Unable to Load".
final class TaskWidgetIntentMetadataTests: XCTestCase {
    private func widgetActionsData() throws -> [String: Any] {
        let plugIns = try XCTUnwrap(Bundle.main.builtInPlugInsURL, "the test host embeds the widget")
        #if os(macOS)
        let metadata = "TaskMenuWidget.appex/Contents/Resources/Metadata.appintents"
        #else
        let metadata = "TaskMenuiOSWidget.appex/Metadata.appintents"
        #endif
        let url = plugIns.appendingPathComponent("\(metadata)/extract.actionsdata")
        let data = try Data(contentsOf: url)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    /// The Show menu hides Sort Order and Reverse Order for a saved view by
    /// comparing Show's identifier with "view:". That text must be in the
    /// metadata, or macOS cannot evaluate the rule and fails the panel.
    func testTheShowRuleKeepsItsViewPrefix() throws {
        let actions = try XCTUnwrap(widgetActionsData()["actions"] as? [String: Any])
        let intent = try XCTUnwrap(actions["TaskListWidgetConfigurationIntent"] as? [String: Any])
        let configuration = try XCTUnwrap(intent["actionConfiguration"])
        let json = String(decoding: try JSONSerialization.data(withJSONObject: configuration), as: UTF8.self)
        XCTAssertTrue(json.contains("\"parameterIdentifier\":\"show\""), json)
        XCTAssertTrue(json.contains(TaskWidgetSource.viewIdentifierPrefix), "the rule lost its comparison text: \(json)")
    }

    /// Second List is offered by the wide Extra Large size only, and the sort
    /// options stay for a view beside a list: both rules must be extracted.
    func testTheSecondListRulesKeepTheirValues() throws {
        let actions = try XCTUnwrap(widgetActionsData()["actions"] as? [String: Any])
        let intent = try XCTUnwrap(actions["TaskListWidgetConfigurationIntent"] as? [String: Any])
        let configuration = try XCTUnwrap(intent["actionConfiguration"])
        let json = String(decoding: try JSONSerialization.data(withJSONObject: configuration), as: UTF8.self)
        XCTAssertTrue(json.contains("\"parameterIdentifier\":\"second\""), json)
        XCTAssertTrue(json.contains(TaskWidgetSource.list("").identifier), "the rule lost its comparison text: \(json)")
        XCTAssertTrue(json.localizedCaseInsensitiveContains("extraLarge"), "the size rule is gone: \(json)")
    }

    func testTheShowMenuIsTheFirstSetting() throws {
        let actions = try XCTUnwrap(widgetActionsData()["actions"] as? [String: Any])
        let intent = try XCTUnwrap(actions["TaskListWidgetConfigurationIntent"] as? [String: Any])
        let parameters = try XCTUnwrap(intent["parameters"] as? [[String: Any]])
        XCTAssertEqual(parameters.first?["name"] as? String, "show")
    }
}
