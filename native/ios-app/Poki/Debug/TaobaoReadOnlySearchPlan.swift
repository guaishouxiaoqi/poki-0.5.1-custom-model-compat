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
        let fields = elements.filter { pair in
            !pair.value.fromPicture && pair.value.enabled && isSearchField(pair.value)
        }
        guard fields.count == 1 else { return nil }
        return fields.first?.key
    }

    /// Some Taobao home screens expose the wide search entry as a Button, not an editable field.
    /// Only tap one clearly search-labeled, wide top-row button; after opening it, the probe still
    /// requires a unique accessible search field before it can type anything.
    static func searchEntryButtonReference(bundleID: String, elements: [Int: Element]) -> Int? {
        guard bundleID == Self.bundleID else { return nil }
        let candidates = elements.filter { isSearchEntryButton($0.value) }
        guard candidates.count == 1 else { return nil }
        return candidates.first?.key
    }

    static func searchEntryTapArguments(buttonRef: Int) -> String? {
        guard buttonRef > 0 else { return nil }
        return encode(["tap": buttonRef], intent: "Open Taobao's search input only; do not open results or products.")
    }

    /// A bounded diagnostic that never writes the field's actual value, which may contain a prior query.
    /// SearchField is a strong role signal; TextField needs an explicit search hint in its label,
    /// identifier, or accessible value (the in-process snapshot exposes an empty field's placeholder there).
    static func searchFieldDiagnostics(elements: [Int: Element]) -> String {
        let ordered = elements.sorted { $0.key < $1.key }
        let textInputs = ordered.filter { !$0.value.fromPicture && isTextInput($0.value) }
        let eligible = textInputs.filter { $0.value.enabled && isSearchField($0.value) }
        let searchLikeControls = ordered.filter { pair in
            !pair.value.fromPicture && !isTextInput(pair.value) && hasSearchHint(pair.value.label, pair.value.identifier, pair.value.value)
        }
        let searchEntryButtons = ordered.filter { isSearchEntryButton($0.value) }
        let entrySummary = searchEntryButtons.prefix(8).map { pair in
            "\(pair.key):\(pair.value.type) frame=\(frameSummary(pair.value))"
        }.joined(separator: "; ")
        let fieldSummary = textInputs.prefix(8).map { pair in
            let element = pair.value
            return "\(pair.key):\(element.type) enabled=\(element.enabled) match=\(element.enabled && isSearchField(element)) " +
                "labelHint=\(hasSearchHint(element.label)) idHint=\(hasSearchHint(element.identifier)) " +
                "valueHint=\(hasSearchHint(element.value)) frame=\(frameSummary(element))"
        }.joined(separator: "; ")
        let controlSummary = searchLikeControls.prefix(8).map { pair in
            let element = pair.value
            return "\(pair.key):\(element.type) enabled=\(element.enabled) " +
                "labelHint=\(hasSearchHint(element.label)) idHint=\(hasSearchHint(element.identifier)) " +
                "valueHint=\(hasSearchHint(element.value)) frame=\(frameSummary(element))"
        }.joined(separator: "; ")
        let moreFields = textInputs.count > 8 ? "; +\(textInputs.count - 8) more" : ""
        let moreControls = searchLikeControls.count > 8 ? "; +\(searchLikeControls.count - 8) more" : ""
        let pictureTextCount = ordered.filter { $0.value.fromPicture }.count
        return "tree=\(elements.count), eligibleSearchFields=\(eligible.count), textInputs=\(textInputs.count) " +
            "[\(fieldSummary)\(moreFields)], searchLikeNonFields=\(searchLikeControls.count) " +
            "[\(controlSummary)\(moreControls)], searchEntryButtons=\(searchEntryButtons.count) " +
            "[\(entrySummary)], pictureText=\(pictureTextCount)"
    }

    /// After typing, the placeholder may be replaced by the query. Verify one unique enabled text input
    /// contains exactly that query; the query was sent only after the original search field was unique.
    static func confirmsTypedQuery(_ query: String, bundleID: String, elements: [Int: Element]) -> Bool {
        guard bundleID == Self.bundleID, let expected = validatedQuery(query) else { return false }
        let fields = elements.filter { pair in
            let element = pair.value
            return !element.fromPicture && element.enabled && isTextInput(element) &&
                element.value?.trimmingCharacters(in: .whitespacesAndNewlines) == expected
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

    private static func isTextInput(_ element: Element) -> Bool {
        element.type == "SearchField" || element.type == "TextField"
    }

    private static func isSearchField(_ element: Element) -> Bool {
        if element.type == "SearchField" { return true }
        guard element.type == "TextField" else { return false }
        return hasSearchHint(element.label) || hasSearchHint(element.identifier) || hasSearchHint(element.value)
    }

    private static func isSearchEntryButton(_ element: Element) -> Bool {
        guard element.type == "Button", !element.fromPicture, element.enabled,
              hasSearchHint(element.label, element.identifier, element.value) else { return false }
        let frame = element.frame
        return frame.width >= 160 && frame.height >= 24 && frame.height <= 64 &&
            frame.width / frame.height >= 3.2 && frame.y >= 40 && frame.y <= 280
    }

    private static func hasSearchHint(_ value: String?) -> Bool {
        guard let value, !value.isEmpty else { return false }
        let text = value.lowercased()
        return text.contains("search") || text.contains("搜索") || text.contains("搜") || text.contains("查找")
    }

    private static func hasSearchHint(_ first: String?, _ second: String?, _ third: String?) -> Bool {
        hasSearchHint(first) || hasSearchHint(second) || hasSearchHint(third)
    }

    private static func frameSummary(_ element: Element) -> String {
        let frame = element.frame
        return "[\(Int(frame.x.rounded())),\(Int(frame.y.rounded())),\(Int(frame.width.rounded())),\(Int(frame.height.rounded()))]"
    }

    private static func encode(_ action: [String: Any], intent: String) -> String? {
        let arguments: [String: Any] = ["actions": [action], "full": true, "intent": intent]
        guard JSONSerialization.isValidJSONObject(arguments),
              let data = try? JSONSerialization.data(withJSONObject: arguments),
              let string = String(data: data, encoding: .utf8) else { return nil }
        return string
    }
}
