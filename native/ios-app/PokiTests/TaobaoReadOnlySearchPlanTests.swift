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
        XCTAssertNil(TaobaoReadOnlySearchPlan.searchFieldReference(bundleID: TaobaoReadOnlySearchPlan.bundleID, elements: [4: element(type: "TextField", label: "Email", value: "search", identifier: "account")]))
        XCTAssertNil(TaobaoReadOnlySearchPlan.searchFieldReference(bundleID: TaobaoReadOnlySearchPlan.bundleID, elements: [4: element(type: "SearchField", label: nil, value: nil, identifier: nil, enabled: false)]))
    }

    func testTextFieldCanBeIdentifiedBySearchLabelOrIdentifier() {
        let byLabel = element(type: "TextField", label: "搜索商品", value: nil, identifier: nil)
        let byIdentifier = element(type: "TextField", label: nil, value: nil, identifier: "search_input")
        XCTAssertEqual(TaobaoReadOnlySearchPlan.searchFieldReference(bundleID: TaobaoReadOnlySearchPlan.bundleID, elements: [2: byLabel]), 2)
        XCTAssertEqual(TaobaoReadOnlySearchPlan.searchFieldReference(bundleID: TaobaoReadOnlySearchPlan.bundleID, elements: [3: byIdentifier]), 3)
    }

    func testTypedQueryMustBePresentInOneEnabledTaobaoSearchField() {
        let query = "红色耳机"
        let matching = element(type: "SearchField", label: nil, value: query, identifier: nil)
        XCTAssertTrue(TaobaoReadOnlySearchPlan.confirmsTypedQuery(query, bundleID: TaobaoReadOnlySearchPlan.bundleID, elements: [1: matching]))
        XCTAssertFalse(TaobaoReadOnlySearchPlan.confirmsTypedQuery(query, bundleID: "com.example.other", elements: [1: matching]))
        XCTAssertFalse(TaobaoReadOnlySearchPlan.confirmsTypedQuery(query, bundleID: TaobaoReadOnlySearchPlan.bundleID, elements: [1: element(type: "SearchField", label: nil, value: "蓝牙音箱", identifier: nil)]))
        XCTAssertFalse(TaobaoReadOnlySearchPlan.confirmsTypedQuery(query, bundleID: TaobaoReadOnlySearchPlan.bundleID, elements: [1: element(type: "Button", label: "红色耳机", value: query, identifier: nil)]))
    }

    func testActionsAreLimitedToLaunchTypeAndReturnAndQueryIsJSONEncoded() throws {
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
