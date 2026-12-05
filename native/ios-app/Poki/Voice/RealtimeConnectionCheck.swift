import Foundation

/// Exercises the complete custom Realtime path without recording or playing microphone audio.
enum RealtimeConnectionCheck {
    enum Result: Equatable {
        case passed(model: String)
        case failed(reason: String)

        var passed: Bool {
            if case .passed = self { return true }
            return false
        }

        var message: String {
            switch self {
            case .passed(let model): AppLocalization.text(LocalizedStringResource("Realtime test works with \(model)."))
            case .failed(let reason): AppLocalization.text(LocalizedStringResource("Realtime test failed: \(reason)"))
            }
        }
    }

    @MainActor
    static func run(address: String, providerID: UUID, model: String, apiKey: String,
                    header: CustomRequestHeader?) async -> Result {
        guard let base = URL(string: ModelCatalog.normalizedAddress(address)),
              let scheme = base.scheme?.lowercased(), ["http", "https"].contains(scheme),
              base.host != nil, base.user == nil, base.password == nil else {
            return .failed(reason: AppLocalization.text("Enter a valid HTTP or HTTPS service address."))
        }
        let model = model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !model.isEmpty else { return .failed(reason: AppLocalization.text("No Realtime model is selected.")) }

        let link = VoiceLink(onEvent: { _ in }, onClosed: { _ in })
        link.setRemoteVolume(0)
        defer { link.close() }

        var ephemeralKey: String?
        do {
            let token = try await VoiceDirect.token(apiKey: apiKey, account: .custom(providerID), base: base,
                                                    model: model, header: header)
            ephemeralKey = token.value
            guard let secret = token.value, !secret.isEmpty else {
                return .failed(reason: AppLocalization.text("The service returned no temporary Realtime credential."))
            }
            try await link.connect(secret: secret, base: base, microphone: false, direct: false,
                                   customHeader: header)
            return .passed(model: token.model)
        } catch {
            return .failed(reason: safeReason(error, apiKey: apiKey, ephemeralKey: ephemeralKey))
        }
    }

    private static func safeReason(_ error: Error, apiKey: String, ephemeralKey: String?) -> String {
        var reason: String
        if let voice = error as? VoiceError, case .realtime(let status, let detail) = voice {
            reason = "HTTP \(status): \(detail)"
        } else {
            reason = error.localizedDescription
        }
        reason = VoiceDirect.scrubSecrets(reason)
        for secret in [apiKey, ephemeralKey].compactMap({ $0 }) where secret.count >= 4 {
            reason = reason.replacingOccurrences(of: secret, with: "[redacted]")
        }
        reason = reason.split(whereSeparator: \.isNewline).joined(separator: " ")
        return reason.count > 180 ? String(reason.prefix(179)) + "…" : reason
    }
}
