import Foundation
import PiSwiftAI

/// Which OpenAI API a custom address is spoken to in: the Responses API (what the official OpenAI
/// account uses, with reasoning carried between turns), chat completions (what most local servers and
/// gateways speak), or Automatic, which tries Responses first when the connection is tested and uses
/// chat completions where the address has no Responses API.
enum CustomAPIStyle: String, CaseIterable, Identifiable, Codable, Sendable {
    case automatic, responses, chatCompletions
    var id: String { rawValue }

    var name: String {
        switch self {
        case .automatic: AppLocalization.text(LocalizedStringResource("Automatic"))
        case .responses: AppLocalization.text(LocalizedStringResource("Responses"))
        case .chatCompletions: AppLocalization.text(LocalizedStringResource("Chat Completions"))
        }
    }

    /// The API a request goes out in. Automatic takes what the last test found, else chat completions,
    /// what every custom address used before Responses was offered.
    func resolved(found: CustomAPIStyle?) -> CustomAPIStyle {
        switch self {
        case .automatic: found == .responses ? .responses : .chatCompletions
        case .responses, .chatCompletions: self
        }
    }

    var piAPI: Api { self == .responses ? .openAIResponses : .openAICompletions }
}

/// One address of a custom provider, with the API it speaks there.
struct CustomEndpoint: Codable, Hashable, Identifiable, Sendable {
    var id = UUID()
    var url: String
    var api: CustomAPIStyle = .automatic
    /// What Automatic found here at the last passing test. Forgotten when the address changes.
    var found: CustomAPIStyle?

    /// The API requests to this address go out in now.
    var sent: CustomAPIStyle { api.resolved(found: found) }
    var normalized: String { ModelCatalog.normalizedAddress(url) }
}

/// One optional HTTP header sent only to a custom provider's own addresses.
struct CustomRequestHeader: Equatable, Sendable {
    let name: String
    let value: String

    init?(name: String?, value: String?) {
        let name = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let value = value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard Self.validName(name), Self.validValue(value) else { return nil }
        self.name = name
        self.value = value
    }

    static func validName(_ name: String) -> Bool {
        guard !name.isEmpty, name.utf8.count <= 255 else { return false }
        let allowed = CharacterSet(charactersIn: "!#$%&'*+-.^_`|~0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz")
        return name.unicodeScalars.allSatisfy(allowed.contains)
    }

    static func validValue(_ value: String) -> Bool {
        guard !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        return value.unicodeScalars.allSatisfy { scalar in
            scalar.value == 0x09 || (scalar.value >= 0x20 && scalar.value != 0x7f)
        }
    }

    func applying(to request: URLRequest) -> URLRequest {
        var request = request
        request.setValue(value, forHTTPHeaderField: name)
        return request
    }
}

enum CustomRequestHeaderError: Error {
    case invalidName
    case invalidValue
}

/// An OpenAI-compatible service the owner added (a gateway, a local server, another lab's OpenAI API):
/// its name, one or more addresses, its own key, the model typed in by hand, and whether it thinks and
/// runs live voice. The first address is used first; the others, in order, when it can't be reached.
/// There can be as many as the owner likes, each with its own key in the keychain.
struct CustomProvider: Codable, Hashable, Identifiable, Sendable {
    var id = UUID()
    var name = ""
    var endpoints: [CustomEndpoint] = []
    var model = ""
    /// The owner's choice, or nil for Automatic: on for a model pi's catalog lists as reasoning.
    var reasoning: Bool?
    /// Live voice through this service's Realtime API, at its first address.
    var liveVoice = false
    /// The optional header name; its value is kept in the Keychain, not in this settings record.
    var requestHeaderName: String?
    /// Missing means enabled, preserving the behavior of providers saved before this switch existed.
    var requestHeaderEnabled: Bool?
    var sendsRequestHeader: Bool { requestHeaderEnabled ?? true }
    /// Models added by hand beside `model`, for a service that lists none (nil in what was saved
    /// before there could be more than one).
    var added: [String]?

    /// The address used first.
    var primary: CustomEndpoint? { endpoints.first { !$0.normalized.isEmpty } }
    /// The addresses after the first that speak the same API, tried in order when the first can't be
    /// reached.
    var backups: [CustomEndpoint] {
        guard let primary else { return [] }
        return endpoints.filter { $0.id != primary.id && !$0.normalized.isEmpty && $0.sent == primary.sent }
    }

    /// The provider name pi sees: the id, so the key, the backups and the log find this service again.
    var piProvider: String { CustomProviders.piPrefix + id.uuidString }

    /// The owner's name for it, else the first address's host.
    var displayName: String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
        if let host = primary.flatMap({ URLComponents(string: $0.normalized)?.host }), !host.isEmpty { return host }
        return AppLocalization.text(LocalizedStringResource("Custom Endpoint"))
    }
}

/// The owner's custom providers, in the app's settings (their keys in the keychain, one account each).
/// The chat names a custom model by its provider and model id together (`choiceID`), so two services
/// that serve a model of the same name stay apart.
enum CustomProviders {
    static let storeKey = "custom.providers"
    static let selectedKey = "chat.customProvider"
    static let piPrefix = "poki-custom:"
    private static let choicePrefix = "custom:"
    private static let legacyProviderID = UUID(uuidString: "998487A3-20B9-4A56-AE79-A71F3A5291CB")!

    // MARK: Store

    static var all: [CustomProvider] {
        get { all(in: .live) }
        set { setAll(newValue, in: .live) }
    }

    static func all(in storage: PokiStorage = .live) -> [CustomProvider] {
        migrateIfNeeded(in: storage)
        guard let data = storage.defaults.data(forKey: storeKey),
              let providers = try? JSONDecoder().decode([CustomProvider].self, from: data) else { return [] }
        return providers
    }

    static func setAll(_ providers: [CustomProvider], in storage: PokiStorage = .live) {
        if let data = try? JSONEncoder().encode(providers) { storage.defaults.set(data, forKey: storeKey) }
    }

    static func provider(_ id: UUID, storage: PokiStorage = .live) -> CustomProvider? { all(in: storage).first { $0.id == id } }

    /// The provider behind one of pi's models (`Model.provider`).
    static func provider(piProvider: String, storage: PokiStorage = .live) -> CustomProvider? {
        guard piProvider.hasPrefix(piPrefix), let id = UUID(uuidString: String(piProvider.dropFirst(piPrefix.count))) else { return nil }
        return provider(id, storage: storage)
    }

    /// Adds the provider, or replaces the one with its id. An address that changed forgets what
    /// Automatic found there and the model list read from it.
    @discardableResult
    static func upsert(_ provider: CustomProvider, storage: PokiStorage = .live) -> CustomProvider {
        var provider = provider
        var list = all(in: storage)
        if let index = list.firstIndex(where: { $0.id == provider.id }) {
            let old = list[index]
            for i in provider.endpoints.indices {
                let before = old.endpoints.first { $0.id == provider.endpoints[i].id }
                if before?.normalized != provider.endpoints[i].normalized || before?.api != provider.endpoints[i].api {
                    provider.endpoints[i].found = nil
                }
            }
            if old.primary?.normalized != provider.primary?.normalized || old.requestHeaderName != provider.requestHeaderName ||
                old.sendsRequestHeader != provider.sendsRequestHeader {
                ModelCatalog.invalidateCustom(provider.id, storage: storage)
            }
            list[index] = provider
            setAll(list, in: storage)
            if old.model != provider.model, !old.model.isEmpty, !ModelCatalog.listedCustom(provider.id, storage: storage).contains(old.model) {
                ModelCatalog.set(choiceID(provider.id, old.model), on: false, for: .custom, notify: false, storage: storage)
            }
        } else {
            list.append(provider)
            setAll(list, in: storage)
        }
        if !provider.model.isEmpty { ModelCatalog.set(choiceID(provider.id, provider.model), on: true, for: .custom, notify: false, storage: storage) }
        ModelKeys.saved += 1
        return provider
    }

    /// Keeps what Automatic found at an address after a passing test.
    static func record(found: CustomAPIStyle, endpoint: CustomEndpoint, provider id: UUID, storage: PokiStorage = .live) {
        var list = all(in: storage)
        guard endpoint.api == .automatic, let p = list.firstIndex(where: { $0.id == id }),
              let e = list[p].endpoints.firstIndex(where: {
                  $0.id == endpoint.id && $0.normalized == endpoint.normalized && $0.api == .automatic
              }), list[p].endpoints[e].found != found else { return }
        list[p].endpoints[e].found = found
        setAll(list, in: storage)
        ModelKeys.saved += 1
    }

    @MainActor
    static func testConnection(to endpoint: CustomEndpoint, key: String, draft: CustomProvider, headerValue: String? = nil, storage: PokiStorage = .live) async -> (result: ConnectionCheck.Result, api: CustomAPIStyle) {
        let model = draft.model.trimmingCharacters(in: .whitespacesAndNewlines)
        let header = requestHeader(for: draft.id, name: draft.requestHeaderName, typedValue: headerValue,
                                   enabled: draft.sendsRequestHeader, storage: storage)
        let run = await ConnectionCheck.runCustom(url: endpoint.normalized, key: key, modelID: model,
                                                  api: endpoint.api, reasoning: draft.reasoning, header: header)
        guard !Task.isCancelled, run.result.passed, endpoint.api == .automatic, let saved = provider(draft.id, storage: storage),
              saved.model == model, saved.reasoning == draft.reasoning else { return run }
        let keyData = try? (Keychain.read(keyAccount(saved.id), storage: storage) ?? Data())
        let savedKey = keyData.flatMap { String(data: $0, encoding: .utf8) }
        guard savedKey?.trimmingCharacters(in: .whitespacesAndNewlines) == key.trimmingCharacters(in: .whitespacesAndNewlines) else { return run }
        record(found: run.api, endpoint: endpoint, provider: saved.id, storage: storage)
        return run
    }

    /// Removes the provider, its key, its model lists and its models from the chat's menu.
    static func remove(_ id: UUID, storage: PokiStorage = .live) {
        let wasSelected = ModelKeys.selectedProvider(in: storage) == .custom && parse(ModelKeys.selectedModel(in: storage))?.provider == id
        removeKey(id, storage: storage)
        removeHeaderValue(for: id, storage: storage)
        ModelCatalog.invalidateCustom(id, storage: storage)
        storage.defaults.removeObject(forKey: "models.listed.voice.custom.\(id.uuidString)")
        setAll(all(in: storage).filter { $0.id != id }, in: storage)
        if storage.defaults.string(forKey: selectedKey) == id.uuidString { storage.defaults.removeObject(forKey: selectedKey) }
        if wasSelected, let next = ModelCatalog.available(.custom, storage: storage).first {
            ModelKeys.setSelectedModel(next.id, in: storage)
        }
        ModelKeys.saved += 1
    }

    /// The provider the chat uses now: the one of the chosen custom model, else the last chosen, else
    /// the first.
    static var current: CustomProvider? { current(in: .live) }

    static func current(in storage: PokiStorage = .live) -> CustomProvider? {
        let list = all(in: storage)
        if let chosen = parse(ModelKeys.model(for: .custom, storage: storage)), let match = list.first(where: { $0.id == chosen.provider }) { return match }
        if let saved = storage.defaults.string(forKey: selectedKey).flatMap(UUID.init(uuidString:)),
           let match = list.first(where: { $0.id == saved }) { return match }
        return list.first
    }

    // MARK: Keys

    private static func keyAccount(_ id: UUID) -> String { "model-key.custom.\(id.uuidString)" }

    static func key(_ id: UUID, storage: PokiStorage = .live) -> String? {
        guard let data = try? Keychain.read(keyAccount(id), storage: storage), let key = String(data: data, encoding: .utf8), !key.isEmpty else { return nil }
        return key
    }

    static func saveKey(_ key: String, for id: UUID, storage: PokiStorage = .live) throws {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        let changed = Self.key(id, storage: storage) != trimmed
        try Keychain.write(Data(trimmed.utf8), account: keyAccount(id), storage: storage)
        if changed { ModelCatalog.invalidateCustom(id, storage: storage) }
        ModelKeys.saved += 1
    }

    static func removeKey(_ id: UUID, storage: PokiStorage = .live) {
        let had = key(id, storage: storage) != nil
        Keychain.delete(keyAccount(id), storage: storage)
        if had { ModelCatalog.invalidateCustom(id, storage: storage) }
        ModelKeys.saved += 1
    }

    // MARK: Custom request header

    private static func headerAccount(_ id: UUID) -> String { "model-header.custom.\(id.uuidString)" }

    static func requestHeaderValue(for id: UUID, storage: PokiStorage = .live) -> String? {
        guard let data = try? Keychain.read(headerAccount(id), storage: storage),
              let value = String(data: data, encoding: .utf8),
              !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return value
    }

    static func requestHeader(for id: UUID, storage: PokiStorage = .live) -> CustomRequestHeader? {
        guard let provider = provider(id, storage: storage), provider.sendsRequestHeader else { return nil }
        return requestHeader(for: id, name: provider.requestHeaderName, typedValue: nil,
                             enabled: provider.sendsRequestHeader, storage: storage)
    }

    /// Uses a typed value for a draft, or the saved value when the field was left blank.
    static func requestHeader(for id: UUID, name: String?, typedValue: String?, enabled: Bool = true,
                              storage: PokiStorage = .live) -> CustomRequestHeader? {
        guard enabled else { return nil }
        let typed = typedValue?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let value = typed.isEmpty ? requestHeaderValue(for: id, storage: storage) : typed
        return CustomRequestHeader(name: name, value: value)
    }

    static func saveHeaderValue(_ value: String, name: String, for id: UUID, storage: PokiStorage = .live) throws {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedValue = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard CustomRequestHeader.validName(trimmedName) else { throw CustomRequestHeaderError.invalidName }
        guard CustomRequestHeader.validValue(trimmedValue) else { throw CustomRequestHeaderError.invalidValue }
        let changed = requestHeaderValue(for: id, storage: storage) != trimmedValue
        try Keychain.write(Data(trimmedValue.utf8), account: headerAccount(id), storage: storage)
        if changed { ModelCatalog.invalidateCustom(id, storage: storage) }
        ModelKeys.saved += 1
    }

    static func removeHeaderValue(for id: UUID, storage: PokiStorage = .live) {
        let hadValue = requestHeaderValue(for: id, storage: storage) != nil
        Keychain.delete(headerAccount(id), storage: storage)
        if hadValue {
            ModelCatalog.invalidateCustom(id, storage: storage)
            ModelKeys.saved += 1
        }
    }

    // MARK: The chat's model ids

    /// The chat's id for a provider's model: `custom:<provider id>:<model id>`. The provider id has a
    /// fixed length, so a model id with colons in it (`llama3:8b`) reads back whole.
    static func choiceID(_ provider: UUID, _ model: String) -> String {
        choicePrefix + provider.uuidString + ":" + model
    }

    static func parse(_ choice: String) -> (provider: UUID, model: String)? {
        guard choice.hasPrefix(choicePrefix) else { return nil }
        let rest = choice.dropFirst(choicePrefix.count)
        guard rest.count > 37, let id = UUID(uuidString: String(rest.prefix(36))), rest.dropFirst(36).first == ":" else { return nil }
        let model = String(rest.dropFirst(37))
        return model.isEmpty ? nil : (id, model)
    }

    /// A model's name in the chat's menu: its id, with the service's name once there is more than one.
    static func choiceName(_ provider: CustomProvider, _ model: String, among count: Int) -> String {
        count > 1 ? "\(model) (\(provider.displayName))" : model
    }

    // MARK: Migration

    /// Before custom providers, one address, model and key lived in `chat.customURL`,
    /// `chat.customModel` and the keychain's `model-key.custom`. They become the first provider, with
    /// its model list, its switched-on models and the chat's choice carried over.
    private static func migrateIfNeeded(in storage: PokiStorage) {
        let defaults = storage.defaults
        let stored = defaults.data(forKey: storeKey)
        let url = defaults.string(forKey: "chat.customURL") ?? ""
        let model = defaults.string(forKey: "chat.customModel") ?? ""
        guard stored == nil || !url.isEmpty || !model.isEmpty else { return }
        let legacyAccount = "model-key.custom"
        let id = legacyProviderID
        do {
            let providers = try stored.map { try JSONDecoder().decode([CustomProvider].self, from: $0) } ?? []
            // Reuse the same ID if the app exits before cleaning up the old settings.
            if !providers.contains(where: { $0.id == id }) {
                let key = try Keychain.read(legacyAccount, storage: storage)
                if let key, String(data: key, encoding: .utf8) == nil { return }
                guard !url.isEmpty || !model.isEmpty || key?.isEmpty == false else { return }
                let provider = CustomProvider(id: id, endpoints: url.isEmpty ? [] : [CustomEndpoint(url: url)], model: model)
                let data = try JSONEncoder().encode([provider] + providers)
                if let key, !key.isEmpty { try Keychain.write(key, account: keyAccount(id), storage: storage) }

                let wrap = { (model: String) in parse(model) == nil ? choiceID(id, model) : model }
                if let listed = defaults.stringArray(forKey: "models.listed.custom") {
                    defaults.set(listed, forKey: "models.listed.custom.\(id.uuidString)")
                }
                if let enabled = defaults.stringArray(forKey: "models.enabled.custom") {
                    defaults.set(enabled.map(wrap), forKey: "models.enabled.custom")
                }
                if let chosen = defaults.string(forKey: "chat.model.custom") { defaults.set(wrap(chosen), forKey: "chat.model.custom") }
                if defaults.string(forKey: selectedKey) == nil { defaults.set(id.uuidString, forKey: selectedKey) }
                defaults.set(data, forKey: storeKey)
            }
        } catch {
            return
        }
        Keychain.delete(legacyAccount, storage: storage)
        for old in ["chat.customURL", "chat.customModel", "models.listed.custom", "models.revision.custom"] {
            defaults.removeObject(forKey: old)
        }
    }
}
