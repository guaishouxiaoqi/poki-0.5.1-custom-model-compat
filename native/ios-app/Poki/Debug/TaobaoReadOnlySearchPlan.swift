import Foundation
import PokiCore

/// The narrow action plan used by the manual Taobao probe. Search input is allowed only after the
/// app bundle and one accessible search field have been confirmed; no product or checkout actions exist here.
enum TaobaoReadOnlySearchPlan {
    static let bundleID = "com.taobao.taobao4iphone"

    static func validatedQuery(_ raw: String) -> String? {
        let query = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty, query.count <= 100,
              !query.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else { return nil }
        return query
    }

    static func searchFieldReference(bundleID: String, elements: [Int: Element]) -> Int? {
        guard bundleID == Self.bundleID else { return nil }
        let fields = elements.filter { pair in pair.value.enabled && isSearchField(pair.value) }
        guard fields.count == 1 else { return nil }
        return fields.first?.key
    }

    static func confirmsTypedQuery(_ query: String, bundleID: String, elements: [Int: Element]) -> Bool {
        guard bundleID == Self.bundleID, let expected = validatedQuery(query) else { return false }
        let fields = elements.values.filter { element in
            guard element.enabled, isSearchField(element), let value = element.value else { return false }
            return value.trimmingCharacters(in: .whitespacesAndNewlines) == expected
        }
        return fields.count == 1
    }

    static func launchArguments() -> String? {
        encode(["launch": ["bundle": bundleID]], intent: "Open Taobao for one read-only search.")
    }

    static func typeArguments(query: String, searchFieldRef: Int) -> String? {
        guard let query = validatedQuery(query), searchFieldRef > 0 else { return nil }
        return encode(["type": query, "ref": searchFieldRef, "clear": true],
                      intent: "Enter the provided query in Taobao's accessible search field only.")
    }

    static func submitArguments() -> String? {
        encode(["key": "return"], intent: "Submit the verified Taobao search query.")
    }

    private static func isSearchField(_ element: Element) -> Bool {
        if element.type == "SearchField" { return true }
        guard element.type == "TextField" else { return false }
        let text = ([element.label ?? "", element.identifier ?? ""]).joined(separator: " ").lowercased()
        return text.contains("search") || text.contains("搜")
    }

    private static func encode(_ action: [String: Any], intent: String) -> String? {
        let arguments: [String: Any] = ["actions": [action], "full": true, "intent": intent]
        guard JSONSerialization.isValidJSONObject(arguments),
              let data = try? JSONSerialization.data(withJSONObject: arguments),
              let string = String(data: data, encoding: .utf8) else { return nil }
        return string
    }
}
