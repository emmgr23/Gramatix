//
//  ModelListFetcher.swift
//  Grammatix
//
//  Fetches the available model ids from any OpenAI-compatible API
//  (GET {baseURL}/models with a Bearer token). Used by the custom-API module so
//  the user just picks a model from the live list.
//

import Foundation

enum ModelListFetcher {

    /// Returns the sorted list of model ids exposed by the endpoint.
    nonisolated static func fetchModels(baseURLString: String, apiKey: String) async throws -> [String] {
        let trimmed = baseURLString.trimmingCharacters(in: .whitespaces)
        guard var base = URL(string: trimmed) else { throw LLMError.notReady("Invalid URL.") }
        // Normalize: drop a trailing slash so appending "models" is clean.
        if base.absoluteString.hasSuffix("/") {
            base = URL(string: String(base.absoluteString.dropLast())) ?? base
        }
        let url = base.appendingPathComponent("models")

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        if !apiKey.isEmpty {
            request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        }
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            // Joindre le début du corps : « Network error (401): Model list »
            // ne dit pas si la clé est invalide ou l'URL fausse ; le serveur, si.
            let detail = String(data: data.prefix(300), encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            throw LLMError.http(http.statusCode,
                                detail.isEmpty ? "Model list" : "Model list — \(detail)")
        }

        return try parseModelIDs(from: data)
    }

    /// Handles the common response shapes:
    ///   { "data": [ { "id": "..." }, ... ] }   (OpenAI standard)
    ///   { "models": [ { "id": "..." } | "..." ] }
    ///   [ { "id": "..." } | "..." ]
    nonisolated static func parseModelIDs(from data: Data) throws -> [String] {
        // Un seul parse (l'ancien code parsait le JSON deux fois), et un
        // dédoublonnage identique pour les TROIS formes de réponse (avant, seule
        // la forme tableau nu était dédoublonnée).
        let json = try? JSONSerialization.jsonObject(with: data)

        func ids(from array: [Any]) -> [String] {
            let raw: [String] = array.compactMap { element in
                if let s = element as? String { return s }
                if let dict = element as? [String: Any] {
                    return (dict["id"] ?? dict["name"] ?? dict["model"]) as? String
                }
                return nil
            }
            return Array(Set(raw)).sorted()
        }

        if let dict = json as? [String: Any] {
            if let arr = dict["data"] as? [Any] { return ids(from: arr) }
            if let arr = dict["models"] as? [Any] { return ids(from: arr) }
            throw LLMError.notReady("Response received but no models found.")
        }
        if let arr = json as? [Any] { return ids(from: arr) }
        throw LLMError.decoding
    }
}
