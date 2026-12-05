//
//  Card.swift
//  Grammatix
//
//  A "Card" is what the floating window shows when triggered. A workspace holds
//  several cards; the user composes each one from "actions" (nodes). One card is
//  active at a time (chosen from the menu bar) and is the one shown on trigger.
//
//  An action carries its own configuration:
//   • Translation — up to 6 target languages, in priority order.
//   • Synonyms / Antonyms — how many results to return (1...10).
//
//  At runtime a card is expanded into the flat list of `WidgetSpec`s the panel
//  and the prompt builder already understand (a translation action with 3
//  languages becomes 3 translation widgets, etc.).
//

import Foundation
import NaturalLanguage

/// A keyboard modifier that can be held together with the trigger gesture to
/// open a SPECIFIC card (raw values == NSEvent.ModifierFlags, kept here so the
/// model stays AppKit-free).
enum TriggerModifier: UInt, CaseIterable, Identifiable {
    case shift   = 131072    // 1 << 17
    case control = 262144    // 1 << 18
    case option  = 524288    // 1 << 19
    case command = 1048576   // 1 << 20

    var id: UInt { rawValue }
    var symbol: String {
        switch self {
        case .shift: return "⇧"; case .control: return "⌃"
        case .option: return "⌥"; case .command: return "⌘"
        }
    }
    var name: String {
        switch self {
        case .shift: return "Shift"; case .control: return "Control"
        case .option: return "Option"; case .command: return "Command"
        }
    }

    /// "⇧⌘" for a stored combination.
    static func symbols(for raw: UInt) -> String {
        allCases.filter { raw & $0.rawValue != 0 }.map { $0.symbol }.joined()
    }
}

/// The tones offered by the Tone action. Each selected tone becomes its own
/// on-demand section, exactly like translation languages. Organized in GROUPS
/// so the picker menu stays scannable.
enum ToneCatalog {
    static let groups: [(name: String, tones: [String])] = [
        ("Register", ["Professional", "Formal", "Academic", "Casual", "Slang"]),
        ("Attitude", ["Friendly", "Warm", "Empathetic", "Enthusiastic",
                      "Confident", "Direct", "Softer", "Neutral"]),
        ("Length & clarity", ["Concise", "Expanded", "Simplified"]),
        ("Style", ["Persuasive", "Diplomatic", "Humorous", "Playful",
                   "Poetic", "Dramatic"])
    ]
    static var all: [String] { groups.flatMap { $0.tones } }
    static let defaults = ["Professional", "Friendly", "Concise"]

    /// What each tone means, injected into the prompt (kept short and precise).
    static func instruction(for tone: String) -> String {
        switch tone {
        // Register
        case "Professional": return "a professional, polished business tone"
        case "Formal":       return "a formal, ceremonious register"
        case "Academic":     return "an academic register (precise terminology, measured claims, no colloquialisms)"
        case "Casual":       return "a relaxed, casual, everyday register"
        case "Slang":        return "an informal register with natural, current slang of that language (as natives actually text)"
        // Attitude
        case "Friendly":     return "a warm, friendly, approachable tone"
        case "Warm":         return "a warm, caring, personal tone"
        case "Empathetic":   return "an empathetic tone that acknowledges the reader's feelings and situation"
        case "Enthusiastic": return "an upbeat, enthusiastic, energetic tone"
        case "Confident":    return "a confident, self-assured tone (no hedging, no apologizing)"
        case "Direct":       return "a more direct, assertive tone (straight to the point, without being rude)"
        case "Softer":       return "a softer, more diplomatic and tactful tone (defuse anything abrasive)"
        case "Neutral":      return "a neutral, objective, factual tone (remove emotional colouring)"
        // Length & clarity
        case "Concise":      return "the same message in as few words as possible (cut filler, keep ALL essential information)"
        case "Expanded":     return "a more developed, detailed version (elaborate the ideas without inventing facts)"
        case "Simplified":   return "plain, simple language a 12-year-old understands (short sentences, common words, same meaning)"
        // Style
        case "Persuasive":   return "a persuasive tone that sells the idea (benefits first, confident calls to action)"
        case "Diplomatic":   return "a diplomatic tone suited to delicate situations (tactful, face-saving, constructive)"
        case "Humorous":     return "a lightly humorous tone (witty but tasteful, never mocking the reader)"
        case "Playful":      return "a playful, cheeky, fun tone"
        case "Poetic":       return "a lyrical, evocative, poetic style (imagery and rhythm, same message)"
        case "Dramatic":     return "a vivid, dramatic, intense style"
        default:             return "a \(tone.lowercased()) tone"
        }
    }
}

/// The optional fields a Define section can show. MEANING is always present; the
/// user picks which of these to add per Define action. A single source of truth
/// for the display label, the prompt line and the output key.
enum DefineField: String, CaseIterable, Codable, Identifiable {
    case grammar, formality, examples, collocations
    case origin, pronunciation

    var id: String { rawValue }

    /// Displayed label AND the UPPERCASE key the model emits.
    var title: String {
        switch self {
        case .grammar:       return "Grammar"
        case .formality:     return "Formality"
        case .examples:      return "Examples"
        case .collocations:  return "Collocations"
        case .origin:        return "Origin"
        case .pronunciation: return "Pronunciation"
        }
    }
    var key: String { title.uppercased() }

    /// Rendered as tappable chips (a list) rather than a plain line.
    var isList: Bool {
        switch self {
        case .examples, .collocations: return true
        default: return false
        }
    }

    /// Written 100% in the INPUT's own language (word lists); the rest are in the
    /// explanation language (pronunciation is IPA, handled separately).
    var inInputLanguage: Bool {
        switch self {
        case .examples, .collocations: return true
        default: return false
        }
    }

    /// The line appended to the Define prompt describing what to output.
    func promptLine(explIn: String) -> String {
        switch self {
        case .grammar:
            return "GRAMMAR: <one short line, in \(explIn): the word's grammatical nature ONLY — its part of speech, plus gender and number when relevant (e.g. \"masculine plural noun\"). No formality here.>"
        case .formality:
            return "FORMALITY: <one short line, in \(explIn): the level of language ONLY — formal / neutral / informal / slang / vulgar — plus a notable regional usage if any. No grammar here.>"
        case .examples:
            return "EXAMPLES: <two short, natural example sentences using the (corrected) word, ENTIRELY in the input's own language, separated by \" | \". Each one is a COMPLETE sentence and ends with its own final punctuation (a full stop, or ? / ! when the sentence calls for it) — two examples where one ends with a full stop and the other does not is sloppy>"
        case .collocations:
            return "COLLOCATIONS: <3 to 5 GENUINELY ESTABLISHED combinations the word really occurs in — fixed expressions or typical pairings a native would recognise, NOT invented ones. ENTIRELY in the input's own language, comma-separated>"
        case .origin:
            return "ORIGIN: <one short line, in \(explIn): the word's brief etymology / origin>"
        case .pronunciation:
            return "PRONUNCIATION: <the word's pronunciation as IPA between slashes; add a simple phonetic respelling only if helpful>"
        }
    }

    /// The default Define entry — the four fields shipped before this was tunable.
    static var defaults: [DefineField] { [.grammar, .formality, .examples, .collocations] }
}

/// One configurable action placed on a Card.
struct CardAction: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var task: LLMTask
    /// For `.translate`: up to 6 target languages, in priority order.
    var languages: [String] = []
    /// For `.synonyms` / `.antonyms`: how many results to return (1...10).
    var count: Int = 6

    /// For `.rules`: the language the grammar explanation is written in.
    /// "" = Automatic (explain in the language of the analyzed text). This affects
    /// ONLY the explanation — never the correction or anything else.
    var explanationLanguage: String = ""

    /// Custom accent colour for this section, as a hex string ("#RRGGBB").
    /// "" = use the built-in default colour for the task.
    var colorHex: String = ""

    /// Whether this section is active. Disabled sections are kept in the card but
    /// not shown/queried — handy for quickly muting a section without deleting it.
    var enabled: Bool = true

    /// For `.conjugate`: the (universal) tenses to conjugate in. The language is
    /// NOT fixed — conjugation happens in whatever language the selected text is
    /// in. A tense with no equivalent in that language is flagged at runtime.
    var conjugationTenses: [String] = ConjugationCatalog.defaultTenses

    /// Legacy per-language conjugation specs. Kept only so old saved cards still
    /// decode; no longer used (conjugation is now language-agnostic).
    var conjugations: [ConjugationSpec] = []

    /// Hide this section when the selected text exceeds this many WORDS.
    /// 0 = no limit. Default 25 for Conjugation (rewriting a long selection per
    /// tense is meaningless), 0 for everything else.
    var wordLimit: Int = 0

    /// When the section runs: with the initial call, or only when its chip is
    /// clicked on the card (fast panel, tokens spent only on what's consulted).
    enum LoadMode: String, Codable { case instant, onDemand }
    var loadMode: LoadMode = .instant

    /// When ON and the selection is a SINGLE WORD, this section auto-shows inline
    /// (as if instant) even when its load mode is on-demand. Meant for Define: a
    /// lone word almost always wants its definition shown right away, while a whole
    /// sentence keeps it tucked away as an on-demand chip.
    var autoWordExpand: Bool = false

    /// When ON, this section runs ONLY for a phrase/sentence — a SINGLE-WORD selection
    /// skips it. Set it on Correction and Grammar rules so looking up a lone word is a
    /// pure dictionary (Define + Translations…), with no correction of a word that's
    /// valid in another language (e.g. "Reticent" wrongly "fixed" to "Réticent") and no
    /// phantom mistake recorded.
    var sentencesOnly: Bool = false

    /// For `.custom`: whether the result renders as a COPYABLE block (one-click copy +
    /// the ⇄ replace button, like a rewrite) or as plain read-only text (like Explain).
    /// ON by default (the historical behaviour); turn it off for prompts that just
    /// produce something to read, not to copy/insert.
    var customCopyable: Bool = true

    /// For `.define`: which optional fields to include (Meaning is always shown).
    /// Lets the user tailor the dictionary entry — e.g. drop Collocations, add
    /// Synonyms or Pronunciation.
    var defineFields: [DefineField] = DefineField.defaults

    /// For `.tone`: the tones offered on the card (each becomes its own section).
    var tones: [String] = ToneCatalog.defaults

    /// For `.translate`: the languages that are ON DEMAND (chip on the card),
    /// while the others run instantly. Per-language granularity — e.g. English
    /// and Portuguese instant, Spanish only when clicked.
    var onDemandLanguages: [String] = []

    /// For `.custom`: the user's own section (name + instruction).
    var customName: String = ""
    var customPrompt: String = ""

    /// The default word limit when the user hasn't chosen one.
    static func defaultWordLimit(for task: LLMTask) -> Int {
        task == .conjugate ? 25 : 0
    }

    /// New action types default to on-demand (they are "extras" by nature);
    /// the historical ones stay instant.
    static func defaultLoadMode(for task: LLMTask) -> LoadMode {
        switch task {
        case .tone, .define, .custom, .styleCheck, .explain: return .onDemand
        default: return .instant
        }
    }

    /// Define auto-shows for a lone word out of the box; everything else is off.
    static func defaultAutoWordExpand(for task: LLMTask) -> Bool {
        task == .define
    }

    init(id: UUID = UUID(), task: LLMTask, languages: [String] = [], count: Int = 6,
         explanationLanguage: String = "", colorHex: String = "", enabled: Bool = true,
         conjugationTenses: [String] = ConjugationCatalog.defaultTenses,
         conjugations: [ConjugationSpec] = [], wordLimit: Int? = nil,
         loadMode: LoadMode? = nil, autoWordExpand: Bool? = nil,
         defineFields: [DefineField]? = nil,
         tones: [String] = ToneCatalog.defaults,
         customName: String = "", customPrompt: String = "") {
        self.id = id
        self.task = task
        self.languages = languages
        self.count = count
        self.explanationLanguage = explanationLanguage
        self.colorHex = colorHex
        self.enabled = enabled
        self.conjugationTenses = conjugationTenses
        self.conjugations = conjugations
        self.wordLimit = wordLimit ?? Self.defaultWordLimit(for: task)
        self.loadMode = loadMode ?? Self.defaultLoadMode(for: task)
        self.autoWordExpand = autoWordExpand ?? Self.defaultAutoWordExpand(for: task)
        self.defineFields = defineFields ?? DefineField.defaults
        self.tones = tones
        self.customName = customName
        self.customPrompt = customPrompt
    }

    private enum CodingKeys: String, CodingKey {
        case id, task, languages, count, explanationLanguage, colorHex, enabled
        case conjugationTenses, conjugations, wordLimit
        case loadMode, autoWordExpand, sentencesOnly, defineFields, tones, customName, customPrompt, onDemandLanguages
        case customCopyable
    }

    // Robust decoding: missing fields fall back to defaults so adding new
    // properties never wipes the user's saved cards.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        task = try c.decode(LLMTask.self, forKey: .task)
        languages = try c.decodeIfPresent([String].self, forKey: .languages) ?? []
        count = try c.decodeIfPresent(Int.self, forKey: .count) ?? 6
        explanationLanguage = try c.decodeIfPresent(String.self, forKey: .explanationLanguage) ?? ""
        colorHex = try c.decodeIfPresent(String.self, forKey: .colorHex) ?? ""
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        conjugations = try c.decodeIfPresent([ConjugationSpec].self, forKey: .conjugations) ?? []
        // New unified field; fall back to the defaults for older saved cards.
        conjugationTenses = try c.decodeIfPresent([String].self, forKey: .conjugationTenses)
            ?? ConjugationCatalog.defaultTenses
        wordLimit = try c.decodeIfPresent(Int.self, forKey: .wordLimit)
            ?? Self.defaultWordLimit(for: task)
        loadMode = try c.decodeIfPresent(LoadMode.self, forKey: .loadMode)
            ?? Self.defaultLoadMode(for: task)
        autoWordExpand = try c.decodeIfPresent(Bool.self, forKey: .autoWordExpand)
            ?? Self.defaultAutoWordExpand(for: task)
        sentencesOnly = try c.decodeIfPresent(Bool.self, forKey: .sentencesOnly) ?? false
        customCopyable = try c.decodeIfPresent(Bool.self, forKey: .customCopyable) ?? true
        defineFields = try c.decodeIfPresent([DefineField].self, forKey: .defineFields)
            ?? DefineField.defaults
        tones = try c.decodeIfPresent([String].self, forKey: .tones) ?? ToneCatalog.defaults
        customName = try c.decodeIfPresent(String.self, forKey: .customName) ?? ""
        customPrompt = try c.decodeIfPresent(String.self, forKey: .customPrompt) ?? ""
        onDemandLanguages = try c.decodeIfPresent([String].self, forKey: .onDemandLanguages) ?? []
    }

    /// Expand this action into the runtime widgets shown/queried in the panel.
    /// `sourceLanguage` (the detected language of the selected text) is used to
    /// auto-deprioritize a translation target that equals the source language.
    func expandedWidgets(sourceLanguage: String? = nil, priorityLanguages: [String] = [],
                         forceInstant: Bool = false) -> [WidgetSpec] {
        let hex = colorHex.isEmpty ? nil : colorHex
        // `forceInstant` promotes an on-demand section to inline (used for the
        // single-word auto-show); it never demotes an instant one.
        let onDemand = forceInstant ? false : (loadMode == .onDemand)
        switch task {
        case .tone:
            // One widget per selected tone — the card shows one chip per tone.
            let list = tones.isEmpty ? ToneCatalog.defaults : tones
            return list.map {
                WidgetSpec(task: .tone, colorHex: hex, tone: $0, onDemand: onDemand)
            }
        case .define:
            // `language` carries the explanation language ("" = the text's own).
            return [WidgetSpec(task: .define,
                               language: explanationLanguage.isEmpty ? nil : explanationLanguage,
                               colorHex: hex, onDemand: onDemand,
                               defineFields: defineFields)]
        case .custom:
            guard !customPrompt.trimmingCharacters(in: .whitespaces).isEmpty else { return [] }
            return [WidgetSpec(task: .custom, colorHex: hex,
                               customName: customName.isEmpty ? "Custom" : customName,
                               customPrompt: customPrompt, onDemand: onDemand,
                               customCopyable: customCopyable)]
        case .styleCheck:
            // `language` carries the explanation language ("" = the text's own).
            return [WidgetSpec(task: .styleCheck,
                               language: explanationLanguage.isEmpty ? nil : explanationLanguage,
                               colorHex: hex, onDemand: onDemand)]
        case .translate:
            var langs = languages.isEmpty ? ["English"] : Array(languages.prefix(6))
            // Per-language mode, captured BY SLOT before any substitution below
            // (a swapped-in replacement target inherits its slot's mode). The
            // action-level onDemand (legacy) makes every language on-demand.
            let demand = langs.map { onDemand || onDemandLanguages.contains($0) }
            if let source = sourceLanguage {
                // A target equal to the input's language is redundant (it would just
                // echo the word). Swap it for the user's highest-priority language
                // that isn't already a target — avoiding duplicates.
                var avoid = Set(langs.map { $0.lowercased() })
                avoid.insert(source.lowercased())
                langs = langs.map { target in
                    guard target.caseInsensitiveCompare(source) == .orderedSame else { return target }
                    let fb = CardAction.substituteTarget(source: source, avoid: avoid,
                                                         priority: priorityLanguages)
                    avoid.insert(fb.lowercased())
                    return fb
                }
            }
            return zip(langs, demand).map {
                WidgetSpec(task: .translate, language: $0.0, colorHex: hex, onDemand: $0.1)
            }
        case .synonyms, .antonyms:
            return [WidgetSpec(task: task, count: min(max(count, 1), 10), colorHex: hex, onDemand: onDemand)]
        case .correct:
            // Correction always stays in the input's own language (no forcing).
            return [WidgetSpec(task: .correct, colorHex: hex, onDemand: onDemand)]
        case .rephrase:
            return [WidgetSpec(task: .rephrase, colorHex: hex, onDemand: onDemand)]
        case .rules:
            // `language` carries the EXPLANATION language (nil = Automatic).
            return [WidgetSpec(task: .rules, language: explanationLanguage.isEmpty ? nil : explanationLanguage, colorHex: hex, onDemand: onDemand)]
        case .conjugate:
            // Conjugate in the detected language of the selection (or English if
            // unknown). One widget carrying all the chosen universal tenses.
            guard !conjugationTenses.isEmpty else { return [] }
            let lang = (sourceLanguage?.isEmpty == false) ? sourceLanguage! : "English"
            return [WidgetSpec(task: .conjugate, language: lang, colorHex: hex, tenses: conjugationTenses, onDemand: onDemand)]
        case .pronounce:
            return [WidgetSpec(task: .pronounce, colorHex: hex, onDemand: onDemand)]
        case .wordFamily:
            return [WidgetSpec(task: .wordFamily, colorHex: hex, onDemand: onDemand)]
        case .falseFriends:
            return [WidgetSpec(task: .falseFriends, colorHex: hex, onDemand: onDemand)]
        case .etymology:
            return [WidgetSpec(task: .etymology, colorHex: hex, onDemand: onDemand)]
        case .explain:
            return [WidgetSpec(task: .explain, colorHex: hex, onDemand: onDemand)]
        }
    }

    /// The replacement for a redundant translation target: the user's HIGHEST-
    /// priority language that isn't already a target (or the source). Falls back to
    /// a sensible default if every priority language is already covered.
    static func substituteTarget(source: String, avoid: Set<String>, priority: [String]) -> String {
        if let p = priority.first(where: { !avoid.contains($0.lowercased()) }) {
            return p
        }
        return substituteLanguage(forSource: source, avoid: avoid)
    }

    /// Fallback replacement (no priority languages configured): English↔French
    /// swap, then the first common language not already used.
    static func substituteLanguage(forSource source: String, avoid: Set<String>) -> String {
        let preferred = source.caseInsensitiveCompare("English") == .orderedSame ? "French" : "English"
        if !avoid.contains(preferred.lowercased()) { return preferred }
        for lang in WidgetSpec.commonLanguages where !avoid.contains(lang.lowercased()) {
            return lang
        }
        return preferred
    }
}

/// A composable card: a name and an ordered list of actions.
/// Per-card look & behaviour of the floating card. Each card carries its own, so
/// one card can be black and auto-dismissing while another is grey and sticky.
/// Defaults match what used to be the single global setting.
struct CardAppearance: Codable, Equatable {
    var showColors: Bool = true
    var dismissOnOutsideClick: Bool = true
    var closeAfterReplace: Bool = true
    var closeButtonOnLeft: Bool = false
    var backgroundShade: Double = 0.13
    var backgroundOpacity: Double = 0.45
    var backgroundBlur: Double = 22
    /// Apple Liquid Glass look for THIS card (macOS 26). Off (default) = the
    /// current translucent-blur card. On = the card floats as a real Liquid Glass
    /// panel; the opacity/shade still tints it (readability), the blur is owned by
    /// the glass material so its slider is disabled.
    var liquidGlass: Bool = false

    init(showColors: Bool = true, dismissOnOutsideClick: Bool = true,
         closeAfterReplace: Bool = true, closeButtonOnLeft: Bool = false,
         backgroundShade: Double = 0.13, backgroundOpacity: Double = 0.45,
         backgroundBlur: Double = 22, liquidGlass: Bool = false) {
        self.showColors = showColors
        self.dismissOnOutsideClick = dismissOnOutsideClick
        self.closeAfterReplace = closeAfterReplace
        self.closeButtonOnLeft = closeButtonOnLeft
        self.backgroundShade = backgroundShade
        self.backgroundOpacity = backgroundOpacity
        self.backgroundBlur = backgroundBlur
        self.liquidGlass = liquidGlass
    }

    private enum CodingKeys: String, CodingKey {
        case showColors, dismissOnOutsideClick, closeAfterReplace, closeButtonOnLeft
        case backgroundShade, backgroundOpacity, backgroundBlur, liquidGlass
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        showColors = try c.decodeIfPresent(Bool.self, forKey: .showColors) ?? true
        dismissOnOutsideClick = try c.decodeIfPresent(Bool.self, forKey: .dismissOnOutsideClick) ?? true
        closeAfterReplace = try c.decodeIfPresent(Bool.self, forKey: .closeAfterReplace) ?? true
        closeButtonOnLeft = try c.decodeIfPresent(Bool.self, forKey: .closeButtonOnLeft) ?? false
        backgroundShade = try c.decodeIfPresent(Double.self, forKey: .backgroundShade) ?? 0.13
        backgroundOpacity = try c.decodeIfPresent(Double.self, forKey: .backgroundOpacity) ?? 0.45
        backgroundBlur = try c.decodeIfPresent(Double.self, forKey: .backgroundBlur) ?? 22
        liquidGlass = try c.decodeIfPresent(Bool.self, forKey: .liquidGlass) ?? false
    }
}

struct Card: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var name: String = "New Card"
    var actions: [CardAction] = []
    /// Modifier keys (TriggerModifier bits) that open THIS card when held during
    /// the trigger gesture (e.g. ⇧ + right-click hold). 0 = no shortcut: the
    /// bare gesture opens the default card.
    var triggerModifiers: UInt = 0
    /// This card's own look & behaviour for the floating panel.
    var appearance: CardAppearance = CardAppearance()

    init(id: UUID = UUID(), name: String = "New Card", actions: [CardAction] = [],
         triggerModifiers: UInt = 0, appearance: CardAppearance = CardAppearance()) {
        self.id = id
        self.name = name
        self.actions = actions
        self.triggerModifiers = triggerModifiers
        self.appearance = appearance
    }

    private enum CodingKeys: String, CodingKey { case id, name, actions, triggerModifiers, appearance }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? "Card"
        actions = try c.decodeIfPresent([CardAction].self, forKey: .actions) ?? []
        triggerModifiers = try c.decodeIfPresent(UInt.self, forKey: .triggerModifiers) ?? 0
        appearance = try c.decodeIfPresent(CardAppearance.self, forKey: .appearance) ?? CardAppearance()
    }

    /// Flatten the card into the runtime widget list (no source-language hints).
    var expandedWidgets: [WidgetSpec] { actions.flatMap { $0.expandedWidgets() } }

    /// Flatten the card, using the selected text to:
    ///  • auto-prioritize translation targets (a target equal to the detected
    ///    source language goes last);
    ///  • drop Synonyms / Antonyms when the selection is a phrase, not a single
    ///    word (they only make sense for one word).
    func expandedWidgets(sourceText: String, priorityLanguages: [String] = []) -> [WidgetSpec] {
        let trimmed = sourceText.trimmingCharacters(in: .whitespacesAndNewlines)
        let isSingleWord = !trimmed.isEmpty && !trimmed.contains { $0.isWhitespace }
        // Decide the input language UP FRONT (tolerant of misspellings) so a
        // redundant translation target is swapped before the card is built.
        let source: String? = isSingleWord
            ? CombinedPromptBuilder.sourceLanguageUpfront(forWord: trimmed, priority: priorityLanguages)
            : CombinedPromptBuilder.detectLanguageName(sourceText, priority: priorityLanguages)
        let wordCount = trimmed.split(whereSeparator: { $0.isWhitespace }).count
        return actions.flatMap { action -> [WidgetSpec] in
            // Word-only sections — Synonyms / Antonyms, and the dedicated
            // single-word lookups (Pronunciation, Word family, False friends,
            // Etymology) — only make sense for ONE word, so drop them on a phrase.
            if !isSingleWord && (action.task == .synonyms || action.task == .antonyms
                                 || action.task == .pronounce || action.task == .wordFamily
                                 || action.task == .falseFriends || action.task == .etymology) {
                return []
            }
            // …and Rephrasing / Tone / Style check / Grammar rules only make sense
            // for a phrase: a lone word has no sentence to rewrite or rules to
            // analyse (Define already gives the word's grammatical category), so
            // these are dropped automatically for a single-word lookup.
            if isSingleWord && (action.task == .rephrase || action.task == .tone
                                || action.task == .styleCheck || action.task == .rules) {
                return []
            }
            // User opted this section to "sentences only" → skip it for a lone word,
            // turning a word lookup into a pure dictionary (no correction of a word
            // valid in another language, no phantom mistake recorded).
            if isSingleWord && action.sentencesOnly {
                return []
            }
            // …and Conjugation only makes sense for a single verb (full table) or
            // ONE sentence (rewritten per tense). On a multi-sentence selection
            // the task is ill-defined — models conjugate one fragment and drop
            // the rest — so the section is not shown at all.
            if action.task == .conjugate && !isSingleWord && !Self.isSingleSentence(trimmed) {
                return []
            }
            // Per-action word limit (user-configurable in the card editor):
            // beyond it the section is simply not shown. 0 = no limit.
            if action.wordLimit > 0 && wordCount > action.wordLimit {
                return []
            }
            // Single word + opted in → promote this section to inline, even if it
            // is normally on-demand (e.g. Define for a lone word).
            let forceInstant = isSingleWord && action.autoWordExpand
            return action.expandedWidgets(sourceLanguage: source,
                                          priorityLanguages: priorityLanguages,
                                          forceInstant: forceInstant)
        }
    }

    /// True when the text is ONE sentence (linguistic tokenizer, not naive
    /// period-counting — "M. Dupont est là." is one sentence).
    static func isSingleSentence(_ text: String) -> Bool {
        let tokenizer = NLTokenizer(unit: .sentence)
        tokenizer.string = text
        var count = 0
        tokenizer.enumerateTokens(in: text.startIndex..<text.endIndex) { _, _ in
            count += 1
            return count < 2   // stop as soon as a second sentence is found
        }
        return count <= 1
    }

    // MARK: Templates — ready-made blueprints the user personalizes.

    /// A ready-made card blueprint shown in the "new card" gallery. `build()`
    /// returns FRESH actions each time (new UUIDs), so two cards created from
    /// the same template never share identity.
    struct Template: Identifiable {
        var id: String { name }
        let name: String
        let icon: String
        let tagline: String
        let build: () -> [CardAction]
    }

    static var templates: [Template] {
        [
            Template(name: "Quick fix", icon: "bolt.fill",
                     tagline: "Correction only — small card, instant answer.",
                     build: { [CardAction(task: .correct)] }),
            Template(name: "Writing coach", icon: "pencil.and.outline",
                     tagline: "Fix the text, learn the rules, get a better phrasing.",
                     build: { [CardAction(task: .correct),
                               CardAction(task: .rules),
                               CardAction(task: .rephrase)] }),
            Template(name: "Translator", icon: "globe",
                     tagline: "Correct first, then translate into your languages.",
                     build: { [CardAction(task: .correct),
                               CardAction(task: .translate, languages: ["English", "French", "Spanish"])] }),
            Template(name: "Vocabulary", icon: "book.fill",
                     tagline: "Synonyms, antonyms and a translation — best on a word.",
                     build: { [CardAction(task: .synonyms, count: 6),
                               CardAction(task: .antonyms, count: 6),
                               CardAction(task: .translate, languages: ["English"])] }),
            Template(name: "Conjugation", icon: "tablecells",
                     tagline: "Fix a sentence and drill its verb across tenses.",
                     build: { [CardAction(task: .correct),
                               CardAction(task: .conjugate)] }),
            Template(name: "Email", icon: "envelope.fill",
                     tagline: "Fix it, then reshape the tone in one click.",
                     build: { [CardAction(task: .correct),
                               CardAction(task: .tone,
                                          tones: ["Professional", "Friendly", "Softer", "Concise"]),
                               CardAction(task: .rephrase, loadMode: .onDemand)] }),
            Template(name: "Deep dive", icon: "square.stack.3d.up.fill",
                     tagline: "Correction up front — everything else one click away.",
                     build: { [CardAction(task: .correct),
                               CardAction(task: .rules),
                               CardAction(task: .rephrase, loadMode: .onDemand),
                               CardAction(task: .translate, languages: ["English"], loadMode: .onDemand),
                               CardAction(task: .define),
                               CardAction(task: .tone),
                               CardAction(task: .synonyms, count: 6, loadMode: .onDemand),
                               CardAction(task: .antonyms, count: 6, loadMode: .onDemand),
                               CardAction(task: .conjugate, loadMode: .onDemand)] }),
            Template(name: "Blank", icon: "square.dashed",
                     tagline: "Start from scratch and compose your own.",
                     build: { [] })
        ]
    }

    /// Default workspace: one well-rounded card.
    static var defaults: [Card] {
        [
            Card(name: "Writing", actions: [
                CardAction(task: .correct),
                CardAction(task: .rules),
                CardAction(task: .translate, languages: ["English"]),
                CardAction(task: .synonyms, count: 6),
                CardAction(task: .antonyms, count: 6),
            ])
        ]
    }

    /// Migration helper: turn a legacy flat widget list into card actions.
    static func actions(fromWidgets widgets: [WidgetSpec]) -> [CardAction] {
        widgets.map { w in
            switch w.task {
            case .translate:
                return CardAction(task: .translate, languages: [w.language ?? "English"])
            case .synonyms, .antonyms:
                return CardAction(task: w.task, count: w.count ?? 6)
            case .tone:
                return CardAction(task: .tone, tones: w.tone.map { [$0] } ?? ToneCatalog.defaults)
            case .custom:
                return CardAction(task: .custom, customName: w.customName ?? "Custom",
                                  customPrompt: w.customPrompt ?? "")
            case .correct, .rules, .rephrase, .conjugate, .define, .styleCheck,
                 .pronounce, .wordFamily, .falseFriends, .etymology, .explain:
                return CardAction(task: w.task)
            }
        }
    }
}

/// One language + its chosen tenses, for the Conjugation action.
struct ConjugationSpec: Identifiable, Codable, Equatable, Hashable {
    var id: UUID = UUID()
    var language: String
    var tenses: [String] = []

    init(id: UUID = UUID(), language: String, tenses: [String] = []) {
        self.id = id
        self.language = language
        self.tenses = tenses
    }

    private enum CodingKeys: String, CodingKey { case id, language, tenses }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        language = try c.decode(String.self, forKey: .language)
        tenses = try c.decodeIfPresent([String].self, forKey: .tenses) ?? []
    }
}

/// The tenses offered per language in the Conjugation editor (and used to ask the
/// model). Native names so the conjugation reads naturally.
enum ConjugationCatalog {
    /// Universal tense names offered in the editor. They are language-agnostic: at
    /// runtime the model maps each to the equivalent tense of the text's language
    /// (and flags any that the language doesn't have).
    static let universalTenses: [String] = [
        "Present",
        "Present continuous",
        "Present perfect",
        "Past",
        "Past continuous",
        "Imperfect",
        "Pluperfect",
        "Future",
        "Future perfect",
        "Conditional",
        "Conditional perfect",
        "Present subjunctive",
        "Past subjunctive",
        "Imperative",
        "Infinitive",
        "Gerund / Present participle",
        "Past participle",
    ]

    /// Sensible default selection for a new Conjugation action.
    static let defaultTenses: [String] = [
        "Present", "Past", "Future", "Conditional", "Present subjunctive",
    ]

    // (`byLanguage`, `languages` et `tenses(for:)` ont été retirés le
    //  2026-08-07 : l'éditeur n'offre que les temps universels ci-dessus, les
    //  listes par langue n'étaient plus référencées nulle part.)
}
