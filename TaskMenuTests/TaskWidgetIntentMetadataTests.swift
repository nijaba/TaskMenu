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

    /// Second List is left out for the sizes too small for it only: iPadOS 26.4
    /// calls Extra Large `systemLarge`, so naming either would hide it there.
    /// The sort options stay for a view beside a list. Both rules must be extracted.
    func testTheSecondListRulesKeepTheirValues() throws {
        let actions = try XCTUnwrap(widgetActionsData()["actions"] as? [String: Any])
        let intent = try XCTUnwrap(actions["TaskListWidgetConfigurationIntent"] as? [String: Any])
        let configuration = try XCTUnwrap(intent["actionConfiguration"])
        let json = String(decoding: try JSONSerialization.data(withJSONObject: configuration), as: UTF8.self)
        XCTAssertTrue(json.contains("\"parameterIdentifier\":\"second\""), json)
        XCTAssertTrue(json.contains(TaskWidgetSource.list("").identifier), "the rule lost its comparison text: \(json)")
        let rule = try XCTUnwrap((configuration as? [String: Any])?["whenClause"] as? [String: Any])
        let wrapper = try XCTUnwrap(rule["wrapper"] as? [String: Any])
        func text(_ key: String) throws -> String {
            String(decoding: try JSONSerialization.data(withJSONObject: XCTUnwrap(wrapper[key])), as: UTF8.self)
        }
        let sizes = try text("condition")
        XCTAssertTrue(sizes.contains("widgetFamily"), "the size rule is gone: \(sizes)")
        for size in ["systemSmall", "systemMedium"] { XCTAssertTrue(sizes.contains(size), sizes) }
        XCTAssertFalse(sizes.contains("Large"), "Extra Large would lose its second list: \(sizes)")
        XCTAssertFalse(try text("when").contains("\"second\""), "the small sizes ask for a second list")
        XCTAssertTrue(try text("otherwise").contains("\"second\""), "Extra Large does not ask for a second list")
    }

    /// An iPhone has no size that shows a second list, and a rule cannot ask for
    /// the device: its widgets hold "phone" there (`TaskWidgetSecondSourceEntity.phone`),
    /// which leaves the setting out and keeps the sort. Any other value keeps it.
    func testAnIPhonesWidgetHasNoSecondList() throws {
        func rule(_ value: Any?) throws -> [String: Any] {
            let clause = try XCTUnwrap((value as? [String: Any])?["whenClause"] as? [String: Any])
            return try XCTUnwrap(clause["wrapper"] as? [String: Any])
        }
        func text(_ value: Any?) throws -> String {
            String(decoding: try JSONSerialization.data(withJSONObject: XCTUnwrap(value)), as: UTF8.self)
        }
        let actions = try XCTUnwrap(widgetActionsData()["actions"] as? [String: Any])
        let intent = try XCTUnwrap(actions["TaskListWidgetConfigurationIntent"] as? [String: Any])
        let phone = try rule(rule(intent["actionConfiguration"])["otherwise"])
        let condition = try text(phone["condition"])
        XCTAssertTrue(condition.contains("\"parameterIdentifier\":\"second\""), condition)
        XCTAssertTrue(condition.contains("\"phone\""), "the rule lost its comparison text: \(condition)")
        XCTAssertFalse(try text(phone["when"]).contains("\"second\""), "an iPhone's widget asks for a second list")
        XCTAssertTrue(try text(phone["when"]).contains("\"sortOrder\""), "an iPhone's widget lost its sort")
        XCTAssertTrue(try text(phone["otherwise"]).contains("\"second\""), "an iPad's widget does not ask for a second list")
    }

    /// Every size asks for the text size but the Lock Screen's, which have the
    /// system's own.
    func testOnlyTheLockScreenSizesHaveNoTextSize() throws {
        func rule(_ value: Any?) throws -> [String: Any] {
            let clause = try XCTUnwrap((value as? [String: Any])?["whenClause"] as? [String: Any])
            return try XCTUnwrap(clause["wrapper"] as? [String: Any])
        }
        func text(_ value: Any?) throws -> String {
            String(decoding: try JSONSerialization.data(withJSONObject: XCTUnwrap(value)), as: UTF8.self)
        }
        let actions = try XCTUnwrap(widgetActionsData()["actions"] as? [String: Any])
        let intent = try XCTUnwrap(actions["TaskListWidgetConfigurationIntent"] as? [String: Any])
        let sizes = try rule(intent["actionConfiguration"])
        let small = try rule(sizes["when"])
        XCTAssertTrue(try text(small["condition"]).contains("accessoryRectangular"))
        for size in ["systemSmall", "systemMedium", "systemLarge"] { XCTAssertFalse(try text(small["condition"]).contains(size)) }
        XCTAssertFalse(try text(small["when"]).contains("\"textSize\""), "the Lock Screen asks for a text size")
        // For a view and for a list.
        let choices = try rule(small["otherwise"])
        XCTAssertTrue(try text(choices["when"]).contains("\"textSize\""))
        XCTAssertTrue(try text(choices["otherwise"]).contains("\"textSize\""))
        let large = try rule(sizes["otherwise"])
        XCTAssertTrue(try text(large["when"]).contains("\"textSize\""))
        XCTAssertTrue(try text(large["otherwise"]).contains("\"textSize\""))
    }

    func testTheShowMenuIsTheFirstSetting() throws {
        let actions = try XCTUnwrap(widgetActionsData()["actions"] as? [String: Any])
        let intent = try XCTUnwrap(actions["TaskListWidgetConfigurationIntent"] as? [String: Any])
        let parameters = try XCTUnwrap(intent["parameters"] as? [[String: Any]])
        XCTAssertEqual(parameters.first?["name"] as? String, "show")
    }
}
