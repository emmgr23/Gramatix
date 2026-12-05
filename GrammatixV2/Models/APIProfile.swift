//
//  APIProfile.swift
//  Grammatix
//
//  A saved API connection ("profile"). The user can create several — one per
//  provider/account — and connect to any of them at any time. Exactly one is
//  connected (active) at a time. The API key lives in the Keychain, keyed by the
//  profile's id; never stored here.
//

import Foundation

struct APIProfile: Identifiable, Codable, Equatable, Hashable {
    var id: UUID = UUID()
    var name: String
    var backend: LLMBackend
    var model: String
    var baseURL: String = ""     // only used when backend == .custom

    init(id: UUID = UUID(), name: String, backend: LLMBackend, model: String, baseURL: String = "") {
        self.id = id
        self.name = name
        self.backend = backend
        self.model = model
        self.baseURL = baseURL
    }

    private enum CodingKeys: String, CodingKey { case id, name, backend, model, baseURL }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? "Connection"
        // DÉCODAGE TOLÉRANT DU BACKEND. En strict, un rawValue inconnu (profil
        // créé par une version plus récente, downgrade…) faisait échouer le
        // décodage de TOUT le tableau de profils ; Preferences repartait alors
        // en migration et la première sauvegarde écrasait définitivement toutes
        // les connexions de l'utilisateur. Un backend inconnu devient `.custom`
        // (jamais prêt sans baseURL, mais le profil et sa clé survivent).
        if let raw = try c.decodeIfPresent(String.self, forKey: .backend),
           let known = LLMBackend(rawValue: raw) {
            backend = known
        } else {
            backend = .custom
        }
        model = try c.decodeIfPresent(String.self, forKey: .model) ?? ""
        baseURL = try c.decodeIfPresent(String.self, forKey: .baseURL) ?? ""
    }

    /// Keychain account under which this profile's API key is stored.
    var keychainAccount: String { "profile.\(id.uuidString)" }

    /// Short label for the card subtitle, e.g. "Gemini · gemini-3-flash".
    var subtitle: String {
        let provider = backend == .custom ? "Custom" : backend.displayName
        return model.isEmpty ? provider : "\(provider) · \(model)"
    }
}
