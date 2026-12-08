import XCTest

/// Covers the Settings page Poki users open from the chat, not only the Agents tab.
final class PokiDetailsSkillFilesUITests: XCTestCase {
    func testSkillFilesOpensFromSettingsBesideMemory() {
        let app = XCUIApplication()
        app.launchArguments += ["-pokiUITestConversationSearch", "YES",
                                "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()

        let memory = app.descendants(matching: .any)["moreSettings.memory"]
        let skillFiles = app.descendants(matching: .any)["details.skillFiles"]
        XCTAssertTrue(memory.waitForExistence(timeout: 20), "The chat Settings page must show Memory")
        XCTAssertTrue(skillFiles.waitForExistence(timeout: 10), "Skill Files must be visible beside Memory")
        XCTAssertTrue(skillFiles.isHittable, "The Skill Files row must be available to open")

        skillFiles.tap()

        XCTAssertTrue(app.navigationBars["Skill Files"].waitForExistence(timeout: 10),
                      "The Settings row must open the existing Skill Files page")
        XCTAssertTrue(app.buttons["skillFiles.import"].waitForExistence(timeout: 10),
                      "The opened page must expose the SKILL.md import action")
    }
}
