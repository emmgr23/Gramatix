//
//  AIModuleCatalog.swift
//  Gramatix
//
//  Describes the available AI "modules" (integrations): cloud providers
//  configured with an API key, or a custom OpenAI-compatible endpoint.
//  Pure data — no side effects. (Local MLX models were removed: tested,
//  too weak for reliable correction.)
//

import Foundation

// MARK: - Module

struct AIModule: Identifiable, Hashable {
    enum Kind: Hashable {
        case cloud(LLMBackend)
        case customAPI
    }

    let id: String
    let name: String
    let iconSystem: String
    let kind: Kind
    // (`category` a été retiré le 2026-08-07 : renseigné partout, lu nulle part.
    //  Les groupes du catalogue sont déjà portés par les commentaires ci-dessous.)
    let summary: String

    var backend: LLMBackend {
        switch kind {
        case .cloud(let b): return b
        case .customAPI:    return .custom
        }
    }
}

// MARK: - Catalog

enum AIModuleCatalog {

    static let all: [AIModule] = [
        // ---- Sur cette machine, sans rien demander ----
        appleModule,

        // ---- Free cloud tiers (no payment required) ----
        AIModule(
            id: "gemini",
            name: "Gemini (Google)",
            iconSystem: "sparkle",
            kind: .cloud(.gemini),
            summary: "Free: 1,500 requests/day, no credit card. Excellent for correction and translation. Recommended default."
        ),
        AIModule(
            id: "groq",
            name: "Groq (Llama)",
            iconSystem: "bolt.fill",
            kind: .cloud(.groq),
            summary: "Free and very fast (Llama 3.3 70B), ~1,000 requests/day. Great no-cost alternative to Gemini."
        ),
        AIModule(
            id: "cerebras",
            name: "Cerebras",
            iconSystem: "cpu",
            kind: .cloud(.cerebras),
            summary: "Free and extremely fast (Llama 3.3 70B, GPT-OSS 120B). Generous free tier — a great independent failover connection."
        ),
        AIModule(
            id: "mistral",
            name: "Mistral",
            iconSystem: "wind",
            kind: .cloud(.mistral),
            summary: "Free tier from Mistral (France). Strong in French. Solid no-cost option."
        ),
        // ---- Paid cloud (use your own key for top quality) ----
        AIModule(
            id: "claude",
            name: "Claude (Anthropic)",
            iconSystem: "sparkles",
            kind: .cloud(.claude),
            summary: "Top-quality correction and translation. Paid API key required."
        ),
        AIModule(
            id: "openai",
            name: "ChatGPT (OpenAI)",
            iconSystem: "bubble.left.and.text.bubble.right",
            kind: .cloud(.openAI),
            summary: "GPT models via the OpenAI API. Paid API key required."
        ),
        AIModule(
            id: "grok",
            name: "Grok (xAI)",
            iconSystem: "bolt",
            kind: .cloud(.grok),
            summary: "Grok models via the xAI API. Paid API key required."
        ),
        // ---- Custom (any OpenAI-compatible endpoint) ----
        AIModule(
            id: "custom",
            name: "Custom API",
            iconSystem: "slider.horizontal.3",
            kind: .customAPI,
            summary: "Connect any OpenAI-compatible API (incl. self-hosted): enter the URL and key, the model list loads automatically."
        ),
    ]

    /// EN TÊTE DU CATALOGUE, ET C'EST VOULU. C'est la seule entrée qui ne
    /// demande ni compte, ni carte, ni clé, et elle doit donc être la première
    /// chose que voit quelqu'un qui vient d'installer l'application. Tout le
    /// reste de la liste suppose qu'on aille se créer un compte ailleurs.
    static let appleModule = AIModule(
        id: "apple",
        name: "Apple Intelligence",
        iconSystem: "apple.logo",
        kind: .cloud(.apple),
        summary: "Free, on this Mac, no key and no account. Corrects, translates and rephrases without anything leaving your machine. Grammar rules and explanations need a connected AI."
    )

    /// Suggested cloud model identifiers per backend (editable by the user).
    static func suggestedModels(for backend: LLMBackend) -> [String] {
        switch backend {
        // Rien à choisir : le modèle est celui qu'Apple a installé sur ce Mac.
        case .apple:   return []
        case .local:   return []
        case .claude:  return ["claude-opus-4-8", "claude-sonnet-4-6", "claude-haiku-4-5-20251001"]
        case .openAI:  return ["gpt-4o", "gpt-4o-mini", "o3-mini"]
        case .gemini:  return ["gemini-3-flash", "gemini-3.1-flash-lite", "gemini-2.0-flash"]
        // `llama-3.3-70b-versatile` a été retiré par Groq en février 2026 : le
        // proposer ne mène qu'à un 404, il n'est donc plus listé.
        case .groq:    return ["openai/gpt-oss-120b", "qwen/qwen3.6-27b", "llama-3.1-8b-instant"]
        case .cerebras: return ["gpt-oss-120b", "qwen-3-235b", "llama-4-scout-17b-16e-instruct", "llama3.1-8b"]
        case .mistral: return ["mistral-small-latest", "mistral-large-latest", "open-mistral-nemo"]
        case .grok:    return ["grok-2-latest", "grok-2-mini"]
        case .custom:  return []
        }
    }
}
