import XCTest
@testable import TaskMenu

/// Checks the App Intents metadata Xcode extracts for the widget extension.
/// Edit Widget is built from this file, not from the code: a value Xcode could
/// not extract leaves the settings saying "Unable to Load".
final class TaskWidgetIntentMetadataTests: XCTestCase {
    private func configurationIntent() throws -> [String: Any] {
        let plugIns = try XCTUnwrap(Bundle.main.builtInPlugInsURL, "the test host embeds the widget")
        #if os(macOS)
        let metadata = "TaskMenuWidget.appex/Contents/Resources/Metadata.appintents"
        #else
        let metadata = "TaskMenuiOSWidget.appex/Metadata.appintents"
        #endif
        let data = try Data(contentsOf: plugIns.appendingPathComponent("\(metadata)/extract.actionsdata"))
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let actions = try XCTUnwrap(json["actions"] as? [String: Any])
        return try XCTUnwrap(actions["TaskListWidgetConfigurationIntent"] as? [String: Any])
    }

    /// The settings leave out the sort options for a view by comparing Show's
    /// identifier with "view:". That text must be in the metadata.
    func testTheShowRuleKeepsItsViewPrefix() throws {
        let configuration = try XCTUnwrap(configurationIntent()["actionConfiguration"])
        let json = String(decoding: try JSONSerialization.data(withJSONObject: configuration), as: UTF8.self)
        XCTAssertTrue(json.contains("\"parameterIdentifier\":\"show\""), json)
        XCTAssertTrue(json.contains(TaskWidgetSource.viewPrefix), "the rule lost its comparison text: \(json)")
    }

    func testShowIsTheFirstSetting() throws {
        let parameters = try XCTUnwrap(configurationIntent()["parameters"] as? [[String: Any]])
        XCTAssertEqual(parameters.first?["name"] as? String, "show")
    }
}
