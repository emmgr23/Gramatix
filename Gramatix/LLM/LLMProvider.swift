//
//  LLMProvider.swift
//  Gramatix
//
//  The core abstraction. Local (MLX) and cloud (Claude/OpenAI/…) backends both
//  implement this protocol so the UI never knows which engine is running.
//

import Foundation

/// The supported operations.
enum LLMTask: String, CaseIterable, Identifiable, Codable {
    case correct
    case rules
    case rephrase
    case translate
    case synonyms
    case antonyms
    case conjugate
    case tone      // rewrite in a chosen tone (one widget per selected tone)
    case define    // universal dictionary: word → entry, passage → meaning in context
    case custom    // user-defined instruction (name + prompt set on the action)
    case styleCheck // style analysis: repetition, wordiness, passive overuse…
    case explain   // plain-language meaning of a confusing word/phrase/reference
    // Word-only actions — shown only when a SINGLE word is selected (dropped for a
    // phrase, like Synonyms/Antonyms).
    case pronounce   // IPA transcription + native spoken audio
    case wordFamily  // base form + main derived / related words
    case falseFriends // translation traps and easily-confused words + usage nuance
    case etymology   // origin of the word + how common it is

    var id: String { rawValue }

    var title: String {
        switch self {
        case .correct:   return "Correction"
        case .rules:     return "Grammar rules"
        case .rephrase:  return "Rephrasing"
        case .translate: return "Translation"
        case .synonyms:  return "Synonyms"
        case .antonyms:  return "Antonyms"
        case .conjugate: return "Conjugation"
        case .tone:      return "Tone"
        case .define:    return "Define"
        case .custom:    return "Custom"
        case .styleCheck: return "Style check"
        case .pronounce:  return "Pronunciation"
        case .wordFamily: return "Word family"
        case .falseFriends: return "False friends"
        case .etymology:  return "Etymology"
        case .explain:    return "Explain"
        }
    }

    /// One-line description shown under the title in the card editor.
    var subtitle: String {
        switch self {
        case .correct:   return "Fixes spelling and grammar mistakes"
        case .rules:     return "Analyses and explains the rules"
        case .rephrase:  return "Improves style, clarity and flow"
        case .translate: return "Language priority order"
        case .synonyms:  return "Words with the same meaning"
        case .antonyms:  return "Words with the opposite meaning"
        case .conjugate: return "Verb conjugation tables"
        case .tone:      return "Rewrite in a chosen tone"
        case .define:    return "Meaning of the word or passage"
        case .custom:    return "Your own instruction"
        case .styleCheck: return "Repetition, wordiness, passive voice"
        case .pronounce:  return "Phonetics and spoken audio"
        case .wordFamily: return "Related and derived forms"
        case .falseFriends: return "Translation traps and nuance"
        case .etymology:  return "Origin and how common it is"
        case .explain:    return "Plain-language meaning of anything"
        }
    }

    var systemImage: String {
        switch self {
        case .correct:   return "checkmark.circle"
        case .rules:     return "book.closed"
        case .rephrase:  return "text.bubble"
        case .translate: return "globe"
        case .synonyms:  return "equal.circle"
        case .antonyms:  return "notequal.circle"
        case .conjugate: return "tablecells"
        case .tone:      return "theatermasks"
        case .define:    return "character.book.closed"
        case .custom:    return "wand.and.stars"
        case .styleCheck: return "text.magnifyingglass"
        case .pronounce:  return "speaker.wave.2"
        case .wordFamily: return "arrow.triangle.branch"
        case .falseFriends: return "exclamationmark.bubble"
        case .etymology:  return "scroll"
        case .explain:    return "lightbulb"
        }
    }
}

/// CE QUE CHAQUE MOTEUR SAIT VRAIMENT FAIRE (29/12).
///
/// Jusqu'ici la question ne se posait pas : tous les moteurs étaient de gros
/// modèles distants, et les seize actions marchaient partout. Le modèle
/// embarqué d'Apple change ça. Avec trois milliards de paramètres il corrige et
/// reformule très bien, parce que ce sont des tâches de FORME sur un texte
/// qu'on lui donne, et il invente sur l'étymologie ou les faux amis, parce que
/// ce sont des tâches de CONNAISSANCE.
///
/// UN PETIT MODÈLE NE DIT JAMAIS « JE NE SAIS PAS ». C'est ce qui rend la
/// dégradation silencieuse dangereuse : la personne reçoit une étymologie
/// fausse avec le même aplomb qu'une vraie, et rien à l'écran ne l'avertit.
/// Mieux vaut proposer six actions qui tiennent que seize dont quatre mentent.
///
/// `nil` veut dire « tout », et c'est le cas de tous les moteurs distants.
extension LLMBackend {
    var supportedTasks: Set<LLMTask>? {
        switch self {
        case .apple:
            return [.correct, .translate, .rephrase, .tone, .synonyms, .antonyms,
                    // La définition passe, de justesse : elle porte sur un mot
                    // qu'on lui donne, pas sur une connaissance à retrouver.
                    .define, .explain, .styleCheck, .custom]
        default:
            return nil
        }
    }

    func supports(_ task: LLMTask) -> Bool {
        supportedTasks?.contains(task) ?? true
    }

    /// Les actions qu'il ne sait PAS faire, pour pouvoir le dire.
    var unsupportedTasks: [LLMTask] {
        guard let supported = supportedTasks else { return [] }
        return LLMTask.allCases.filter { !supported.contains($0) }
    }
}

/// Identifies which backend family a provider belongs to.
enum LLMBackend: String, CaseIterable, Identifiable, Codable {
    case local
    /// Le modèle embarqué d'Apple, sur ce Mac, sans clé et sans réseau.
    case apple
    case claude
    case openAI
    case gemini
    case groq
    case cerebras
    case mistral
    case grok
    case custom

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .local:    return "Local model (MLX)"
        case .apple:    return "Apple Intelligence"
        case .claude:   return "Claude"
        case .openAI:   return "ChatGPT (OpenAI)"
        case .gemini:   return "Gemini"
        case .groq:     return "Groq"
        case .cerebras: return "Cerebras"
        case .mistral:  return "Mistral"
        case .grok:     return "Grok (xAI)"
        case .custom:   return "Custom API"
        }
    }

    /// Whether the provider offers a usable free tier (no payment required).
    var hasFreeTier: Bool {
        switch self {
        case .apple: return true
        case .gemini, .groq, .cerebras, .mistral: return true
        default: return false
        }
    }

    /// OpenAI-compatible base URL for fetching the model list (GET /models).
    /// nil when the provider isn't compatible (Claude, local) or is user-defined.
    var apiBaseURL: URL? {
        switch self {
        case .openAI:   return URL(string: "https://api.openai.com/v1")
        case .grok:     return URL(string: "https://api.x.ai/v1")
        case .gemini:   return URL(string: "https://generativelanguage.googleapis.com/v1beta/openai")
        case .groq:     return URL(string: "https://api.groq.com/openai/v1")
        case .cerebras: return URL(string: "https://api.cerebras.ai/v1")
        case .mistral:  return URL(string: "https://api.mistral.ai/v1")
        // Apple n'a pas d'API web : le modèle est sur la machine, et il n'y a
        // aucune liste de modèles à aller chercher.
        case .claude, .custom, .local, .apple: return nil
        }
    }

    /// Where to get an API key (free tiers link to their free console).
    var apiKeyURL: URL? {
        switch self {
        case .gemini:   return URL(string: "https://aistudio.google.com/apikey")
        case .groq:     return URL(string: "https://console.groq.com/keys")
        case .cerebras: return URL(string: "https://cloud.cerebras.ai")
        case .mistral:  return URL(string: "https://console.mistral.ai/api-keys")
        case .claude:   return URL(string: "https://console.anthropic.com/settings/keys")
        case .openAI:   return URL(string: "https://platform.openai.com/api-keys")
        case .grok:     return URL(string: "https://console.x.ai")
        default:        return nil
        }
    }

    var isCloud: Bool { self != .local }
}

enum LLMError: LocalizedError {
    case missingAPIKey
    case notReady(String)
    case http(Int, String)
    case decoding
    // (`.cancelled` retiré le 2026-08-07 : jamais construit — l'annulation
    //  passe par `CancellationError` de Swift.)

    var errorDescription: String? {
        switch self {
        case .missingAPIKey:        return "Missing API key. Add it in Settings."
        case .notReady(let why):    return why
        case .http(let code, let m): return "Network error (\(code)): \(m)"
        case .decoding:             return "Unreadable response from the model."
        }
    }
}

/// A streaming LLM backend.
protocol LLMProvider: Sendable {
    var backend: LLMBackend { get }
    /// True when the provider can run (key present / model loaded).
    var isReady: Bool { get }

    /// Core call: send a system + user message, stream tokens via `onToken`,
    /// and return the full text when finished. `onUsage` (optional) reports this
    /// call's token usage — exact prompt/completion counts when the API returns
    /// them (nil otherwise), plus a character-based estimate — so callers can meter
    /// spend per connection WITHOUT any extra request.
    func complete(
        system: String,
        user: String,
        onToken: @Sendable @escaping (String) -> Void,
        onUsage: (@Sendable (_ promptTokens: Int?, _ completionTokens: Int?, _ estimated: Int) -> Void)?
    ) async throws -> String
}

extension LLMProvider {
    /// Backward-compatible 3-argument call for sites that don't need usage.
    func complete(
        system: String,
        user: String,
        onToken: @Sendable @escaping (String) -> Void
    ) async throws -> String {
        try await complete(system: system, user: user, onToken: onToken, onUsage: nil)
    }

    // La commodité « une tâche, un prompt » a disparu avec `PromptBuilder` :
    // depuis l'appel combiné, tout passe par `CombinedPromptBuilder`, et cette
    // fonction n'était plus appelée par personne.
}
