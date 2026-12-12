import Foundation
import PokiCore
import XCTest
@testable import Poki

final class TaobaoReadOnlySearchPlanTests: XCTestCase {
    func testQueryTrimsOuterWhitespaceAndEnforcesLengthAndSingleLine() {
        XCTAssertEqual(TaobaoReadOnlySearchPlan.validatedQuery("  机械键盘  "), "机械键盘")
        XCTAssertNil(TaobaoReadOnlySearchPlan.validatedQuery(" \n "))
        XCTAssertNil(TaobaoReadOnlySearchPlan.validatedQuery("耳机\n价格"))
        XCTAssertNil(TaobaoReadOnlySearchPlan.validatedQuery(String(repeating: "a", count: 101)))
        XCTAssertEqual(TaobaoReadOnlySearchPlan.validatedQuery(String(repeating: "a", count: 100))?.count, 100)
    }

    func testSearchFieldRequiresTaobaoAndOneEnabledAccessibleField() {
        let search = element(type: "SearchField", label: nil, value: nil, identifier: nil)
        let other = element(type: "Button", label: "Search", value: nil, identifier: nil)
        XCTAssertEqual(TaobaoReadOnlySearchPlan.searchFieldReference(bundleID: TaobaoReadOnlySearchPlan.bundleID, elements: [4: search, 8: other]), 4)
        XCTAssertNil(TaobaoReadOnlySearchPlan.searchFieldReference(bundleID: "com.example.other", elements: [4: search]))
        XCTAssertNil(TaobaoReadOnlySearchPlan.searchFieldReference(bundleID: TaobaoReadOnlySearchPlan.bundleID, elements: [4: search, 5: search]))
        XCTAssertNil(TaobaoReadOnlySearchPlan.searchFieldReference(bundleID: TaobaoReadOnlySearchPlan.bundleID, elements: [4: element(type: "TextField", label: "Email", value: "account@example.test", identifier: "account")]))
        XCTAssertNil(TaobaoReadOnlySearchPlan.searchFieldReference(bundleID: TaobaoReadOnlySearchPlan.bundleID, elements: [4: element(type: "SearchField", label: nil, value: nil, identifier: nil, enabled: false)]))
    }

    func testTextFieldCanBeIdentifiedBySearchLabelIdentifierOrAccessiblePlaceholder() {
        let byLabel = element(type: "TextField", label: "搜索商品", value: nil, identifier: nil)
        let byIdentifier = element(type: "TextField", label: nil, value: nil, identifier: "search_input")
        let byChinesePlaceholder = element(type: "TextField", label: nil, value: "搜索宝贝", identifier: nil)
        let byEnglishPlaceholder = element(type: "TextField", label: nil, value: "Search items", identifier: nil)
        XCTAssertEqual(TaobaoReadOnlySearchPlan.searchFieldReference(bundleID: TaobaoReadOnlySearchPlan.bundleID, elements: [2: byLabel]), 2)
        XCTAssertEqual(TaobaoReadOnlySearchPlan.searchFieldReference(bundleID: TaobaoReadOnlySearchPlan.bundleID, elements: [3: byIdentifier]), 3)
        XCTAssertEqual(TaobaoReadOnlySearchPlan.searchFieldReference(bundleID: TaobaoReadOnlySearchPlan.bundleID, elements: [4: byChinesePlaceholder]), 4)
        XCTAssertEqual(TaobaoReadOnlySearchPlan.searchFieldReference(bundleID: TaobaoReadOnlySearchPlan.bundleID, elements: [5: byEnglishPlaceholder]), 5)
    }

    func testValueMustContainASearchHintAndDoesNotBroadenToOtherInputTypes() {
        let ordinaryValue = element(type: "TextField", label: nil, value: "猫粮", identifier: nil)
        let textView = element(type: "TextView", label: "搜索商品", value: nil, identifier: nil)
        let secureField = element(type: "SecureTextField", label: "Search", value: nil, identifier: nil)
        XCTAssertNil(TaobaoReadOnlySearchPlan.searchFieldReference(bundleID: TaobaoReadOnlySearchPlan.bundleID, elements: [1: ordinaryValue]))
        XCTAssertNil(TaobaoReadOnlySearchPlan.searchFieldReference(bundleID: TaobaoReadOnlySearchPlan.bundleID, elements: [2: textView]))
        XCTAssertNil(TaobaoReadOnlySearchPlan.searchFieldReference(bundleID: TaobaoReadOnlySearchPlan.bundleID, elements: [3: secureField]))
    }

    func testAmbiguousFieldsDisabledFieldsAndPictureTextFailClosed() {
        let searchField = element(type: "SearchField", label: nil, value: nil, identifier: nil)
        let placeholderField = element(type: "TextField", label: nil, value: "搜索宝贝", identifier: nil)
        let disabled = element(type: "TextField", label: "搜索商品", value: nil, identifier: nil, enabled: false)
        var pictureText = element(type: "TextField", label: "搜索商品", value: nil, identifier: nil)
        pictureText.fromPicture = true
        XCTAssertNil(TaobaoReadOnlySearchPlan.searchFieldReference(bundleID: TaobaoReadOnlySearchPlan.bundleID, elements: [1: searchField, 2: placeholderField]))
        XCTAssertNil(TaobaoReadOnlySearchPlan.searchFieldReference(bundleID: TaobaoReadOnlySearchPlan.bundleID, elements: [3: disabled]))
        XCTAssertNil(TaobaoReadOnlySearchPlan.searchFieldReference(bundleID: TaobaoReadOnlySearchPlan.bundleID, elements: [4: pictureText]))
    }

    func testNonFieldSearchControlIsDiagnosticOnlyAndValuesAreNotLogged() {
        let button = element(type: "Button", label: "搜索", value: nil, identifier: "search_button")
        let field = element(type: "TextField", label: nil, value: "猫粮", identifier: nil)
        let summary = TaobaoReadOnlySearchPlan.searchFieldDiagnostics(elements: [2: button, 4: field])
        XCTAssertNil(TaobaoReadOnlySearchPlan.searchFieldReference(bundleID: TaobaoReadOnlySearchPlan.bundleID, elements: [2: button, 4: field]))
        XCTAssertTrue(summary.contains("eligibleSearchFields=0"))
        XCTAssertTrue(summary.contains("searchLikeNonFields=1"))
        XCTAssertTrue(summary.contains("2:Button"))
        XCTAssertTrue(summary.contains("labelHint=true"))
        XCTAssertFalse(summary.contains("猫粮"))
    }

    func testWideTopRowSearchEntryButtonCanBeOpenedBeforeTyping() throws {
        let mainSearch = element(type: "Button", label: "搜索商品", value: nil, identifier: "search_entry",
                                 frame: Rect(x: 73, y: 102, width: 228, height: 37))
        let imageSearch = element(type: "Button", label: "搜同款", value: nil, identifier: "image_search",
                                  frame: Rect(x: 339, y: 103, width: 77, height: 34))
        let elements = [21: mainSearch, 23: imageSearch]
        XCTAssertNil(TaobaoReadOnlySearchPlan.searchFieldReference(bundleID: TaobaoReadOnlySearchPlan.bundleID, elements: elements))
        XCTAssertEqual(TaobaoReadOnlySearchPlan.searchEntryButtonReference(bundleID: TaobaoReadOnlySearchPlan.bundleID, elements: elements), 21)

        let tap = try action(from: TaobaoReadOnlySearchPlan.searchEntryTapArguments(buttonRef: 21))
        XCTAssertEqual(Set(tap.keys), ["tap"])
        XCTAssertEqual(tap["tap"] as? Int, 21)
        XCTAssertNil(TaobaoReadOnlySearchPlan.searchEntryTapArguments(buttonRef: 0))
    }

    func testSearchEntryButtonRequiresAUniqueWideTopRowButtonInTaobao() {
        let main = element(type: "Button", label: "搜索商品", value: nil, identifier: "search_entry",
                           frame: Rect(x: 73, y: 102, width: 228, height: 37))
        let otherMain = element(type: "Button", label: "搜索店铺", value: nil, identifier: "shop_search",
                                frame: Rect(x: 70, y: 150, width: 220, height: 38))
        let small = element(type: "Button", label: "搜索", value: nil, identifier: "small_search",
                            frame: Rect(x: 339, y: 103, width: 77, height: 34))
        let low = element(type: "Button", label: "搜索", value: nil, identifier: "footer_search",
                          frame: Rect(x: 60, y: 500, width: 230, height: 38))
        XCTAssertNil(TaobaoReadOnlySearchPlan.searchEntryButtonReference(bundleID: "com.example.other", elements: [21: main]))
        XCTAssertNil(TaobaoReadOnlySearchPlan.searchEntryButtonReference(bundleID: TaobaoReadOnlySearchPlan.bundleID, elements: [23: small]))
        XCTAssertNil(TaobaoReadOnlySearchPlan.searchEntryButtonReference(bundleID: TaobaoReadOnlySearchPlan.bundleID, elements: [24: low]))
        XCTAssertNil(TaobaoReadOnlySearchPlan.searchEntryButtonReference(bundleID: TaobaoReadOnlySearchPlan.bundleID, elements: [21: main, 22: otherMain]))
        XCTAssertNil(TaobaoReadOnlySearchPlan.searchEntryButtonReference(bundleID: TaobaoReadOnlySearchPlan.bundleID, elements: [21: element(type: "Button", label: "搜索商品", value: nil, identifier: "search_entry", frame: Rect(x: 73, y: 102, width: 228, height: 37), enabled: false)]))

        var picture = main
        picture.fromPicture = true
        XCTAssertNil(TaobaoReadOnlySearchPlan.searchEntryButtonReference(bundleID: TaobaoReadOnlySearchPlan.bundleID, elements: [21: picture]))
    }

    func testSearchEntryDiagnosticsHideActualButtonLabels() {
        let main = element(type: "Button", label: "搜索商品", value: nil, identifier: "search_entry",
                           frame: Rect(x: 73, y: 102, width: 228, height: 37))
        let small = element(type: "Button", label: "搜同款", value: nil, identifier: "image_search",
                            frame: Rect(x: 339, y: 103, width: 77, height: 34))
        let summary = TaobaoReadOnlySearchPlan.searchFieldDiagnostics(elements: [21: main, 23: small])
        XCTAssertTrue(summary.contains("searchEntryButtons=1"))
        XCTAssertTrue(summary.contains("21:Button frame=[73,102,228,37]"))
        XCTAssertFalse(summary.contains("搜索商品"))
        XCTAssertFalse(summary.contains("搜同款"))
    }

    func testUnlabeledEmptyTextFieldIsDiagnosedButNeverGuessedAsSearch() {
        let field = element(type: "TextField", label: nil, value: nil, identifier: nil)
        XCTAssertNil(TaobaoReadOnlySearchPlan.searchFieldReference(bundleID: TaobaoReadOnlySearchPlan.bundleID, elements: [6: field]))
        let summary = TaobaoReadOnlySearchPlan.searchFieldDiagnostics(elements: [6: field])
        XCTAssertTrue(summary.contains("eligibleSearchFields=0"))
        XCTAssertTrue(summary.contains("6:TextField enabled=true match=false"))
        XCTAssertTrue(summary.contains("labelHint=false idHint=false valueHint=false"))
    }

    func testTypedQueryMustAppearInOneEnabledTaobaoTextInput() {
        let query = "红色耳机"
        let matching = element(type: "TextField", label: nil, value: query, identifier: nil)
        XCTAssertTrue(TaobaoReadOnlySearchPlan.confirmsTypedQuery(query, bundleID: TaobaoReadOnlySearchPlan.bundleID, elements: [1: matching]))
        XCTAssertFalse(TaobaoReadOnlySearchPlan.confirmsTypedQuery(query, bundleID: "com.example.other", elements: [1: matching]))
        XCTAssertFalse(TaobaoReadOnlySearchPlan.confirmsTypedQuery(query, bundleID: TaobaoReadOnlySearchPlan.bundleID, elements: [1: element(type: "TextField", label: nil, value: "蓝牙音箱", identifier: nil)]))
        XCTAssertFalse(TaobaoReadOnlySearchPlan.confirmsTypedQuery(query, bundleID: TaobaoReadOnlySearchPlan.bundleID, elements: [1: element(type: "Button", label: query, value: query, identifier: nil)]))
        XCTAssertFalse(TaobaoReadOnlySearchPlan.confirmsTypedQuery(query, bundleID: TaobaoReadOnlySearchPlan.bundleID, elements: [1: matching, 2: matching]))
    }

    func testActionsAreLimitedToLaunchSearchEntryTypeAndReturnAndQueryIsJSONEncoded() throws {
        let launch = try action(from: TaobaoReadOnlySearchPlan.launchArguments())
        XCTAssertEqual(Set(launch.keys), ["launch"])
        let launchTarget = launch["launch"] as? [String: Any]
        XCTAssertEqual(launchTarget?["bundle"] as? String, TaobaoReadOnlySearchPlan.bundleID)

        let query = "耳机 \"红色\" \\ 45"
        let typing = try action(from: TaobaoReadOnlySearchPlan.typeArguments(query: query, searchFieldRef: 7))
        XCTAssertEqual(Set(typing.keys), ["type", "ref", "clear"])
        XCTAssertEqual(typing["type"] as? String, query)
        XCTAssertEqual(typing["ref"] as? Int, 7)
        XCTAssertEqual(typing["clear"] as? Bool, true)
        XCTAssertNil(TaobaoReadOnlySearchPlan.typeArguments(query: "\n", searchFieldRef: 7))
        XCTAssertNil(TaobaoReadOnlySearchPlan.typeArguments(query: query, searchFieldRef: 0))

        let submit = try action(from: TaobaoReadOnlySearchPlan.submitArguments())
        XCTAssertEqual(Set(submit.keys), ["key"])
        XCTAssertEqual(submit["key"] as? String, "return")
    }

    private func element(type: String, label: String?, value: String?, identifier: String?, enabled: Bool = true) -> Element {
        Element(type: type, label: label, value: value, identifier: identifier,
                frame: Rect(x: 0, y: 0, width: 100, height: 40), depth: 1, enabled: enabled)
    }

    private func element(type: String, label: String?, value: String?, identifier: String?, frame: Rect, enabled: Bool = true) -> Element {
        Element(type: type, label: label, value: value, identifier: identifier,
                frame: frame, depth: 1, enabled: enabled)
    }

    private func action(from arguments: String?) throws -> [String: Any] {
        let string = try XCTUnwrap(arguments)
        let data = Data(string.utf8)
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(root["full"] as? Bool, true)
        XCTAssertNotNil(root["intent"] as? String)
        let actions = try XCTUnwrap(root["actions"] as? [[String: Any]])
        XCTAssertEqual(actions.count, 1)
        return try XCTUnwrap(actions.first)
    }
}
