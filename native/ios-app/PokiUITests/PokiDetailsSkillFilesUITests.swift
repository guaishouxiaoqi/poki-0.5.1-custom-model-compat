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

    func testSkillFilesListAndDetailUseSimplifiedChineseForUI() {
        let app = XCUIApplication()
        app.launchArguments += ["-pokiUITestConversationSearch", "YES", "-pokiUITestSkillFiles", "YES",
                                "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()

        let skillFiles = app.descendants(matching: .any)["details.skillFiles"]
        XCTAssertTrue(skillFiles.waitForExistence(timeout: 20), "The chat Settings page must expose Skill Files")
        skillFiles.tap()

        XCTAssertTrue(app.staticTexts["已导入的技能"].waitForExistence(timeout: 10),
                      "The list section title must use Simplified Chinese")
        let importButton = app.buttons["skillFiles.import"]
        XCTAssertTrue(importButton.waitForExistence(timeout: 10), "The list must expose its import action")
        XCTAssertEqual(importButton.label, "导入 SKILL.md")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "导入的 Markdown 文件保存在此 iPhone 上"))
            .firstMatch.waitForExistence(timeout: 10), "The list footer must use Simplified Chinese")

        let validRow = app.descendants(matching: .any)["skillFiles.row.uitest-valid"]
        XCTAssertTrue(validRow.waitForExistence(timeout: 10), "The seeded skill must appear in the list")
        validRow.tap()
        XCTAssertTrue(app.navigationBars["uitest-valid"].waitForExistence(timeout: 10),
                      "The imported skill name must remain unchanged in the detail title")
        let removeButton = app.buttons["skillFiles.detail.remove"]
        for _ in 0..<4 where !removeButton.isHittable { app.swipeUp() }
        XCTAssertTrue(removeButton.isHittable, "The detail page must expose its remove action")
        XCTAssertEqual(removeButton.label, "移除技能")
    }

    func testSkillFilesCanRemoveValidAndUnreadableEntries() {
        let app = XCUIApplication()
        app.launchArguments += ["-pokiUITestConversationSearch", "YES", "-pokiUITestSkillFiles", "YES",
                                "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()

        let skillFiles = app.descendants(matching: .any)["details.skillFiles"]
        XCTAssertTrue(skillFiles.waitForExistence(timeout: 20), "The chat Settings page must expose Skill Files")
        skillFiles.tap()

        let orphanRemove = app.buttons["skillFiles.unavailable.remove.uitest-orphan"]
        XCTAssertTrue(orphanRemove.waitForExistence(timeout: 10), "An orphaned same-name entry must have a visible Remove action")
        orphanRemove.tap()
        XCTAssertFalse(app.staticTexts["uitest-orphan"].exists, "Removing an unreadable entry must refresh the list")

        let validRow = app.descendants(matching: .any)["skillFiles.row.uitest-valid"]
        XCTAssertTrue(validRow.waitForExistence(timeout: 10), "A saved valid skill must appear in the list")
        validRow.tap()
        XCTAssertTrue(app.navigationBars["uitest-valid"].waitForExistence(timeout: 10), "The skill detail must open")

        let detailRemove = app.buttons["skillFiles.detail.remove"]
        for _ in 0..<4 where !detailRemove.isHittable { app.swipeUp() }
        XCTAssertTrue(detailRemove.isHittable, "The detail page must expose a direct Remove action")
        detailRemove.tap()

        XCTAssertTrue(app.buttons["skillFiles.import"].waitForExistence(timeout: 10), "Removing the last skill must return to the list")
        XCTAssertTrue(app.staticTexts["No Skill Files Yet"].exists, "The empty state must match the removed skill")
        XCTAssertFalse(app.descendants(matching: .any)["skillFiles.row.uitest-valid"].exists)
    }
}
