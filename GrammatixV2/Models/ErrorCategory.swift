//
//  ErrorCategory.swift
//  GrammatixV2
//
//  Extrait de `LearningStore` de la version 1, qui n'existe plus ici.
//  Cette énumération n'appartenait pas à l'apprentissage : elle nomme le TYPE
//  d'une faute (orthographe, accord, conjugaison…), et le panneau de correction
//  s'en sert pour colorer et regrouper ce qu'il affiche. Elle reste donc, seule,
//  débarrassée du cerveau qui l'hébergeait.
//

import Foundation

/// A stable, language-agnostic category of mistake. Raw values are PERSISTED, so
/// they must never change. Display names are resolved separately.
enum ErrorCategory: String, Codable, CaseIterable {
    case spelling
    case accentuation     // accents (café vs cafe)
    case agreement        // gender / number agreement
    case subjectVerbAgreement  // verb doesn't agree with its subject
    case verbTense        // wrong tense
    case conjugation      // wrong conjugated form
    case infinitiveParticiple  // -er vs -é (FR infinitive vs past participle)
    case preposition
    case article          // a / an / the, le / la / un…
    case pronoun
    case contraction      // its/it's, l'/le, j'ai — contraction / elision / apostrophe
    case wordOrder
    case punctuation
    case capitalization
    case plural
    case negation         // incorrect negation
    case vocabulary       // wrong word choice / false friend
    case other

    /// Short human title (English UI).
    var title: String {
        switch self {
        case .spelling:       return "Spelling"
        case .accentuation:   return "Accents"
        case .agreement:      return "Agreement"
        case .subjectVerbAgreement: return "Subject–verb agreement"
        case .verbTense:      return "Verb tense"
        case .conjugation:    return "Conjugation"
        case .infinitiveParticiple: return "Infinitive vs participle (-er / -é)"
        case .preposition:    return "Prepositions"
        case .article:        return "Articles"
        case .pronoun:        return "Pronouns"
        case .contraction:    return "Contraction / apostrophe"
        case .wordOrder:      return "Word order"
        case .punctuation:    return "Punctuation"
        case .capitalization: return "Capitalization"
        case .plural:         return "Plural / singular"
        case .negation:       return "Negation"
        case .vocabulary:     return "Word choice"
        case .other:          return "Other"
        }
    }

    // (`localizedTitle` a été retiré le 2026-08-07 : ~100 lignes de
    //  traductions en 9 langues, plus aucun appelant depuis la V2.)

    /// Short description shown to the model so it can pick the right code.
    var promptDescription: String {
        switch self {
        case .spelling:       return "the word has WRONG LETTERS (not just a missing accent)"
        case .accentuation:   return "ONLY an accent/diacritic is wrong; the letters are otherwise correct (café, très, réponse)"
        case .agreement:      return "gender/number agreement of an ADJECTIVE, PARTICIPLE or DETERMINER with a noun (NOT the verb–subject)"
        case .subjectVerbAgreement: return "the VERB form is wrong because it doesn't match its SUBJECT's number/person (les enfants joue→jouent)"
        case .verbTense:      return "the wrong TENSE or MOOD was used"
        case .conjugation:    return "the verb's conjugated FORM is wrong for the intended person/tense (irregular form), and it is NOT a subject-agreement, tense, or -er/-é issue"
        case .infinitiveParticiple: return "infinitive vs past participle confusion (e.g. FR -er vs -é)"
        case .preposition:    return "wrong or missing preposition"
        case .article:        return "wrong or missing article/determiner"
        case .pronoun:        return "wrong or missing pronoun"
        case .contraction:    return "a missing/wrong apostrophe or elision (l', d', j', c'est; English its vs it's) — NOT punctuation"
        case .wordOrder:      return "words in the wrong order"
        case .punctuation:    return "commas, periods, question/exclamation marks, etc. (NOT apostrophes)"
        case .capitalization: return "wrong capitalization"
        case .plural:         return "wrong singular/plural FORM of a noun (des animal→animaux)"
        case .negation:       return "incorrect negation"
        case .vocabulary:     return "wrong word choice / false friend"
        case .other:          return "anything that doesn't fit the above"
        }
    }

    /// The closed list the model must choose a code from (code = description).
    static var promptList: String {
        allCases.map { "\($0.rawValue) (\($0.promptDescription))" }.joined(separator: "; ")
    }

    /// A reliable category purely from the wrong→fix shape (no model needed), or
    /// nil when the shape isn't decisive. Used by the consolidation pass.
    static func structuralCategory(wrong: String, fix: String) -> ErrorCategory? {
        if isErEConfusion(wrong, fix) { return .infinitiveParticiple }
        if accentsOnlyDiffer(wrong, fix) { return .accentuation }
        if apostropheOnlyDiffer(wrong, fix) { return .contraction }
        return nil
    }

    /// Resolve the final category: reliable structural patterns win (they override
    /// a mislabel), then the model's closed-list code, then the keyword heuristic.
    static func resolve(code: String, type: String, wrong: String, fix: String) -> ErrorCategory {
        if let s = structuralCategory(wrong: wrong, fix: fix) { return s }
        if let c = ErrorCategory(rawValue: code.trimmingCharacters(in: .whitespaces)) { return c }
        return classify(type: type, wrong: wrong, fix: fix)
    }

    /// True when the only difference is inserting/removing an apostrophe
    /// (e.g. "dun" → "d'un", "cest" → "c'est").
    private static func apostropheOnlyDiffer(_ a: String, _ b: String) -> Bool {
        guard a != b else { return false }
        func strip(_ s: String) -> String {
            s.replacingOccurrences(of: "'", with: "")
             .replacingOccurrences(of: "\u{2019}", with: "")
             .lowercased()
        }
        let hadApostrophe = [a, b].contains { $0.contains("'") || $0.contains("\u{2019}") }
        return hadApostrophe && strip(a) == strip(b)
    }

    var systemImage: String {
        switch self {
        case .spelling:       return "textformat.abc"
        case .accentuation:   return "a.circle"
        case .agreement:      return "equal.circle"
        case .subjectVerbAgreement: return "person.2"
        case .verbTense:      return "clock.arrow.circlepath"
        case .conjugation:    return "tablecells"
        case .infinitiveParticiple: return "arrow.triangle.branch"
        case .preposition:    return "arrow.left.arrow.right"
        case .article:        return "a.square"
        case .pronoun:        return "person.circle"
        case .contraction:    return "quote.opening"
        case .wordOrder:      return "arrow.up.arrow.down"
        case .punctuation:    return "questionmark.circle"
        case .capitalization: return "characters.uppercase"
        case .plural:         return "plus.forwardslash.minus"
        case .negation:       return "nosign"
        case .vocabulary:     return "book.closed"
        case .other:          return "ellipsis.circle"
        }
    }

    /// Map a (possibly free-form, multilingual) Grammar-rules TYPE — plus the
    /// wrong/fix pair — into one stable category. Falls back to a light heuristic
    /// when no type is given (e.g. correction-only data).
    static func classify(type: String, wrong: String, fix: String) -> ErrorCategory {
        // Structural check FIRST (overrides a misleading TYPE): the very common
        // French "-er ↔ -é" infinitive/past-participle confusion.
        if isErEConfusion(wrong, fix) { return .infinitiveParticiple }

        let t = type.lowercased()
        func has(_ keys: [String]) -> Bool { keys.contains { t.contains($0) } }

        if t.isEmpty {
            if accentsOnlyDiffer(wrong, fix) { return .accentuation }
            // A single token swapped → most likely a spelling slip.
            return wrong.contains(where: { $0.isWhitespace }) ? .other : .spelling
        }
        if has(["accent"])                                   { return .accentuation }
        if has(["agree", "accord", "concord"])               { return .agreement }
        if has(["gender", "genre"])                          { return .agreement }
        if has(["tense", "temps"])                           { return .verbTense }
        if has(["conjug"])                                   { return .conjugation }
        if has(["prepos", "préposition", "preposizione"])    { return .preposition }
        if has(["article", "articolo"])                      { return .article }
        if has(["pronoun", "pronom", "pronome"])             { return .pronoun }
        if has(["order", "ordre", "syntax", "syntaxe", "ordine"]) { return .wordOrder }
        if has(["punctuat", "ponctuat", "comma", "virgule", "punteggiat"]) { return .punctuation }
        if has(["capital", "majuscule", "uppercase", "maiuscol"]) { return .capitalization }
        if has(["plural", "pluriel", "singular", "singulier", "plurale"]) { return .plural }
        if has(["vocab", "word choice", "wrong word", "lexical", "lessic"]) { return .vocabulary }
        if has(["spell", "orthograph", "typo", "misspell", "ortograf"]) { return .spelling }
        return .other
    }

    /// True when one form ends in "-er" and the other in "-é" with the SAME stem
    /// (e.g. "ramasser" ↔ "ramassé") — infinitive vs past participle.
    private static func isErEConfusion(_ a: String, _ b: String) -> Bool {
        func parts(_ s: String) -> (stem: String, end: String)? {
            let w = s.lowercased().trimmingCharacters(in: .whitespaces)
            guard !w.contains(where: { $0.isWhitespace }) else { return nil }
            if w.hasSuffix("er") { return (String(w.dropLast(2)), "er") }
            if w.hasSuffix("é")  { return (String(w.dropLast(1)), "é") }
            return nil
        }
        guard let pa = parts(a), let pb = parts(b),
              pa.end != pb.end, !pa.stem.isEmpty else { return false }
        return pa.stem == pb.stem
    }

    /// True when the two strings differ ONLY by diacritics (e.g. "cafe" → "café").
    private static func accentsOnlyDiffer(_ a: String, _ b: String) -> Bool {
        guard a != b else { return false }
        let fa = a.folding(options: .diacriticInsensitive, locale: .current).lowercased()
        let fb = b.folding(options: .diacriticInsensitive, locale: .current).lowercased()
        return fa == fb
    }
}