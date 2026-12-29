//
//  LLMRouter.swift
//  Gramatix
//
//  Resolves the active backend (from Preferences) into a concrete LLMProvider,
//  reading the API key from the Keychain. The UI asks the router for a provider
//  and never touches backend-specific details.
//
//  Le failover réel (essai de chaque connexion en ordre de priorité) vit dans
//  ResultViewModel.execute — l'ancienne machinerie de pool du routeur
//  (round-robin, throttle free-tier) n'était appelée par personne et a été
//  supprimée le 2026-08-07.
//

import Foundation

// `ModelCapability` (frontier / mid / small) lives in ModelCapability.swift —
// its own file, with a launch-time self-check, because it's a fragile string
// heuristic that bit us twice.

@MainActor
final class LLMRouter {

    private let preferences: Preferences

    init(preferences: Preferences) {
        self.preferences = preferences
    }

    /// The provider for the PRIMARY (highest-priority) active connection. Falls
    /// back to the global active backend if no profile is connected.
    func currentProvider() -> LLMProvider {
        if let primary = preferences.activeProfiles.first { return provider(for: primary) }
        return provider(for: preferences.activeBackend)
    }

    /// Every active connection resolved to a provider, in PRIORITY order — the
    /// pool the caller tries in turn (failover). Empty when nothing is connected.
    func activeProviders() -> [(profile: APIProfile, provider: LLMProvider)] {
        preferences.activeProfiles.map { ($0, provider(for: $0)) }
    }

    /// Build a provider from a specific saved profile — using ITS OWN key (from the
    /// profile's Keychain slot), model and base URL, independent of the global
    /// active settings. This is what makes pooling several connections possible.
    ///
    /// `failFast` makes an OpenAI-compatible provider throw on a 429 immediately
    /// (no wait-and-retry) so the pool can move to the next connection instantly.
    func provider(for profile: APIProfile, failFast: Bool = false) -> LLMProvider {
        let key = KeychainService.loadSecret(account: profile.keychainAccount) ?? ""
        let model = profile.model
        switch profile.backend {
        case .apple:
            // Aucune clé à charger : il n'y en a pas, et c'est tout l'intérêt.
            return AppleProvider()
        case .local:
            return RemovedLocalProvider()
        case .claude:
            return ClaudeProvider(apiKey: key, model: model)
        case .custom:
            let base = URL(string: profile.baseURL) ?? URL(string: "https://example.invalid")!
            return OpenAICompatibleProvider(backend: .custom, baseURL: base,
                                            apiKey: key, model: model, failFast: failFast)
        default:
            return openAICompatible(profile.backend, apiKey: key, model: model, failFast: failFast)
        }
    }

    func provider(for backend: LLMBackend) -> LLMProvider {
        let key = KeychainService.load(for: backend) ?? ""
        let model = preferences.cloudModel.isEmpty
            ? preferences.defaultModel(for: backend)
            : preferences.cloudModel

        switch backend {
        case .apple:
            return AppleProvider()
        case .local:
            // Local (MLX) models were removed from the product — tested, too
            // weak for reliable correction. The enum case survives only so old
            // saved profiles still decode; any such profile gets this stub.
            return RemovedLocalProvider()
        case .claude:
            return ClaudeProvider(apiKey: key, model: model)
        case .custom:
            let base = URL(string: preferences.customBaseURL)
                ?? URL(string: "https://example.invalid")!
            return OpenAICompatibleProvider(backend: .custom, baseURL: base,
                                            apiKey: key, model: preferences.customModel)
        default:
            return openAICompatible(backend, apiKey: key, model: model, failFast: false)
        }
    }

    /// Source de vérité UNIQUE pour les URLs de base : `LLMBackend.apiBaseURL`.
    /// Avant, la même table était écrite trois fois (ici deux fois + LLMProvider),
    /// et un changement d'endpoint devait être répliqué à la main.
    private func openAICompatible(_ backend: LLMBackend, apiKey: String,
                                  model: String, failFast: Bool) -> LLMProvider {
        let base = backend.apiBaseURL ?? URL(string: "https://example.invalid")!
        return OpenAICompatibleProvider(backend: backend, baseURL: base,
                                        apiKey: apiKey, model: model, failFast: failFast)
    }
}

/// Stub for the removed local (MLX) engine: never ready, always explains
/// itself. Exists only because old saved profiles may still carry `.local`.
private struct RemovedLocalProvider: LLMProvider {
    var backend: LLMBackend { .local }
    var isReady: Bool { false }
    func complete(system: String, user: String,
                  onToken: @Sendable @escaping (String) -> Void,
                  onUsage: (@Sendable (Int?, Int?, Int) -> Void)? = nil) async throws -> String {
        throw NSError(domain: "Gramatix", code: 410, userInfo: [
            NSLocalizedDescriptionKey: "Local models were removed. Pick a cloud engine in the API tab."
        ])
    }
}
