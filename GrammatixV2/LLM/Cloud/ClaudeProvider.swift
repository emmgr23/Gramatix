//
//  ClaudeProvider.swift
//  Grammatix
//
//  Anthropic Messages API with SSE streaming.
//  Docs: https://docs.claude.com/en/api/messages
//

import Foundation

nonisolated struct ClaudeProvider: LLMProvider {
    let backend: LLMBackend = .claude
    let apiKey: String
    let model: String

    var isReady: Bool { !apiKey.isEmpty }

    private let endpoint = URL(string: "https://api.anthropic.com/v1/messages")!

    func complete(
        system: String,
        user: String,
        onToken: @Sendable @escaping (String) -> Void,
        onUsage: (@Sendable (Int?, Int?, Int) -> Void)? = nil
    ) async throws -> String {
        guard !apiKey.isEmpty else { throw LLMError.missingAPIKey }

        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")

        let body: [String: Any] = [
            "model": model,
            // Generous cap: a combined call (correction + rules + rephrase +
            // conjugation + translations) can easily exceed 1024 tokens — a low
            // cap silently TRUNCATES the response and later sections come back
            // empty in the panel. 8192 aligne (à peu près) ce chemin sur le cap
            // du chemin OpenAI ; tous les modèles Claude actuels l'acceptent.
            "max_tokens": 8192,
            "stream": true,
            "system": system,
            "messages": [["role": "user", "content": user]]
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (bytes, response) = try await URLSession.shared.bytes(for: request)
        try await Self.validate(response, bytes: bytes)

        var full = ""
        var inputTokens: Int? = nil
        var outputTokens: Int? = nil
        for try await line in bytes.lines {
            guard line.hasPrefix("data:") else { continue }
            let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
            guard let data = payload.data(using: .utf8),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            else { continue }

            let type = json["type"] as? String
            // ERREUR MI-STREAM : Anthropic peut émettre un événement `error`
            // (p.ex. overloaded_error) EN COURS de flux, avec un HTTP 200.
            // L'ignorer rendait une réponse partielle comme un succès, sans
            // log ni failover. On la remonte comme une vraie erreur.
            if type == "error" {
                let err = json["error"] as? [String: Any]
                let message = err?["message"] as? String ?? "unknown mid-stream error"
                let kind = err?["type"] as? String ?? "error"
                GrammatixLog.llm("⚠️ Claude mid-stream error (\(kind)): \(message)")
                throw LLMError.http(200, "Anthropic \(kind): \(message)")
            }
            // message_start carries the input (prompt) token count.
            if type == "message_start",
               let message = json["message"] as? [String: Any],
               let usage = message["usage"] as? [String: Any] {
                inputTokens = usage["input_tokens"] as? Int ?? inputTokens
            }
            // content_block_delta → delta.text
            if type == "content_block_delta",
               let delta = json["delta"] as? [String: Any],
               let chunk = delta["text"] as? String {
                full += chunk
                onToken(chunk)
            }
            // message_delta carries the running output token count AND the stop reason.
            if type == "message_delta" {
                if let usage = json["usage"] as? [String: Any] {
                    outputTokens = usage["output_tokens"] as? Int ?? outputTokens
                }
                if let delta = json["delta"] as? [String: Any],
                   let stop = delta["stop_reason"] as? String, stop != "end_turn" {
                    GrammatixLog.llm("⚠️ Claude stop_reason=\(stop)"
                        + (stop == "max_tokens" ? " — response TRUNCATED (raise max_tokens)" : ""))
                }
            }
        }
        // Anthropic always reports usage in the stream → exact token counts.
        let estimate = LLMUsage.estimate(system, user, full)
        LLMUsage.shared.record(backend: "Anthropic", model: model,
                               promptTokens: inputTokens, completionTokens: outputTokens,
                               estimatedTokens: estimate)
        onUsage?(inputTokens, outputTokens, estimate)
        return full.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Valide le statut HTTP en lisant le CORPS de l'erreur (borné) : « Network
    /// error (400): Anthropic » ne dit pas quoi corriger, le message du serveur
    /// (modèle inconnu, clé invalide…) si.
    static func validate(_ response: URLResponse, bytes: URLSession.AsyncBytes) async throws {
        guard let http = response as? HTTPURLResponse else { return }
        guard (200...299).contains(http.statusCode) else {
            var detail = ""
            for try await line in bytes.lines {
                if !detail.isEmpty { detail += " " }
                detail += line
                if detail.count > 600 { break }
            }
            GrammatixLog.llm("Claude HTTP \(http.statusCode): \(detail.prefix(600))")
            throw LLMError.http(http.statusCode,
                                detail.isEmpty ? "Anthropic" : String(detail.prefix(300)))
        }
    }
}
