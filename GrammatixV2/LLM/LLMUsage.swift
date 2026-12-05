//
//  LLMUsage.swift
//  Grammatix
//
//  Session-wide tally of API calls and tokens, so the log can TRACK spend and make
//  a runaway (or a background loop) obvious. EVERY provider call reports here right
//  after it finishes; the per-call line AND the running session totals are printed
//  on the [usage] channel.
//
//  Token accuracy: the request COUNT is always exact. Token counts are EXACT when
//  the API reports usage (Anthropic always does; OpenAI/Groq do via
//  stream_options.include_usage) and an ESTIMATE (≈ characters ÷ 4) otherwise — in
//  particular for custom aggregators (AlterHQ) where we deliberately don't send the
//  usage flag so we never risk their request format. Estimated lines are marked "~".
//
//  Thread-safe: providers run off the main actor and may overlap (the failover
//  pool). Totals reset when the app restarts.
//

import Foundation

final class LLMUsage: @unchecked Sendable {
    static let shared = LLMUsage()
    private init() {}

    private let lock = NSLock()
    private(set) var requests = 0
    private(set) var tokens = 0        // running total (exact where reported, else estimated)

    /// Record ONE completed API call. Pass the API's exact `promptTokens` /
    /// `completionTokens` when available; otherwise pass nil and an `estimatedTokens`
    /// fallback. Logs the per-call breakdown and the session running totals.
    func record(backend: String, model: String,
                promptTokens: Int?, completionTokens: Int?, estimatedTokens: Int) {
        let exact = promptTokens != nil || completionTokens != nil
        let callTokens = exact ? ((promptTokens ?? 0) + (completionTokens ?? 0)) : estimatedTokens

        lock.lock()
        requests += 1
        tokens += callTokens
        let reqSnapshot = requests
        let totalSnapshot = tokens
        lock.unlock()

        let callDesc: String
        if exact {
            callDesc = "prompt=\(promptTokens ?? 0) + completion=\(completionTokens ?? 0) = \(callTokens) tokens"
        } else {
            callDesc = "~\(estimatedTokens) tokens (estimated — provider gave no usage)"
        }
        GrammatixLog.log("usage", "\(backend)/\(model) — call #\(reqSnapshot): \(callDesc) · session total: \(reqSnapshot) request(s), \(totalSnapshot) tokens")
    }

    /// A rough token estimate from raw text (≈ 4 characters per token for FR/EN).
    static func estimate(_ parts: String...) -> Int {
        max(1, parts.reduce(0) { $0 + $1.count } / 4)
    }
}

/// A tiny thread-safe holder so a caller can receive ONE call's token usage back
/// from a provider (which runs off the main actor) and read it afterwards on its
/// own actor. `tokens` returns the EXACT total when the API reported usage, else
/// the character-based estimate — so the per-profile meter shows real numbers
/// wherever the provider gives them, with a safe fallback.
final class UsageBox: @unchecked Sendable {
    private let lock = NSLock()
    private var prompt: Int?
    private var completion: Int?
    private var estimated = 0

    func set(prompt p: Int?, completion c: Int?, estimated e: Int) {
        lock.lock(); prompt = p; completion = c; estimated = e; lock.unlock()
    }
    /// Exact total when usage was reported, otherwise the estimate.
    var tokens: Int {
        lock.lock(); defer { lock.unlock() }
        return (prompt != nil || completion != nil) ? ((prompt ?? 0) + (completion ?? 0)) : estimated
    }
}
