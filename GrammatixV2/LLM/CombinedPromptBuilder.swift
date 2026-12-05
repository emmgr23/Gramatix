//
//  CombinedPromptBuilder.swift
//  Grammatix
//
//  Builds ONE prompt that asks the model to produce every configured widget's
//  result in a single labelled response, plus a parser that splits the response
//  back into per-widget text. One generation instead of N → much faster.
//

import Foundation
import NaturalLanguage
import AppKit

enum CombinedPromptBuilder {

    /// A label that maps a widget to its section in the response.
    struct Mapping {
        let id: UUID
        let label: String
    }

    /// Detects the dominant language of `text` and returns its English name
    /// (e.g. "French"), or nil if it can't be determined confidently.
    ///
    /// Detection is biased toward the user's own languages (system preferred
    /// languages) so a short, ambiguous word like "clics" is read as French or
    /// English rather than an exotic guess (e.g. Romanian). When confidence is
    /// low — typically very short input — we return nil and let the prompt simply
    /// ask the model to keep the input's language, instead of forcing a wrong one.
    static func detectLanguageName(_ text: String, priority: [String] = []) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 2 else { return nil }

        // Non-Latin scripts (Chinese, Japanese, Korean, Thai, Cyrillic, Greek,
        // Arabic…) are unambiguous from the script alone. Critically, CJK and Thai
        // write WITHOUT spaces, so the whole sentence looks like one "word" to the
        // heuristics below and used to fall back to the primary language (French).
        // Detect these straight from Apple's recognizer instead.
        if isNonLatinScript(trimmed) {
            return recognizeDirect(trimmed)
        }

        let wordCount = trimmed.split(whereSeparator: { $0.isWhitespace }).count

        // A single word is the hard case: NLLanguageRecognizer leans English on
        // short tokens. The macOS spell checker is far better here — "foret" is a
        // valid French word but not English, so we can resolve it deterministically.
        if wordCount == 1, let byDictionary = languageBySpellCheck(trimmed, priority: priority) {
            return byDictionary
        }

        // LE TEXTE DÉCIDE, LES PRÉFÉRENCES DÉPARTAGENT (2026-08-10).
        //
        // « La política de la empresa sobre el trabajo remoto ha cambiado
        // recientemente » a été détectée comme du FRANÇAIS. Le filet
        // orthographique a suivi, et il a « corrigé » política en politisa,
        // empresa en empressa, remoto en remote : une phrase espagnole
        // irréprochable est ressortie massacrée, avec trois fausses règles.
        //
        // Le reconnaisseur d'Apple n'y était pour rien, il voit parfaitement
        // l'espagnol. C'était nous : `languageHints` recevait 1.0 pour chaque
        // langue de l'utilisateur et RIEN pour les autres. Ce n'est pas un
        // penchant, c'est une exclusion — une langue absente de la liste ne
        // pouvait pratiquement plus être élue, quelle que soit l'évidence.
        //
        // L'ordre est donc inversé. On demande d'abord au texte, sans aucun a
        // priori ; s'il répond avec assurance, c'est réglé, une phrase
        // espagnole reste espagnole chez quelqu'un qui écrit surtout français.
        // Les préférences ne reviennent que devant une vraie hésitation, et
        // c'est exactement là qu'elles sont légitimes.
        let neutral = NLLanguageRecognizer()
        neutral.processString(trimmed)
        if let (lang, confidence) = neutral.languageHypotheses(withMaximum: 3)
            .max(by: { $0.value < $1.value }),
           confidence >= (wordCount <= 3 ? 0.85 : 0.55),
           let name = Locale(identifier: "en").localizedString(forLanguageCode: lang.rawValue) {
            return name
        }

        let recognizer = NLLanguageRecognizer()
        recognizer.languageHints = preferredLanguageHints(priority: priority)
        recognizer.processString(trimmed)

        let hypotheses = recognizer.languageHypotheses(withMaximum: 3)
        guard let (lang, confidence) = hypotheses.max(by: { $0.value < $1.value }) else { return nil }

        // For short input require solid confidence; longer input is reliable.
        let threshold = wordCount <= 3 ? 0.65 : 0.50
        guard confidence >= threshold else { return nil }

        return Locale(identifier: "en").localizedString(forLanguageCode: lang.rawValue)
    }

    /// True when the text is written mostly in a NON-Latin script (CJK, Hangul,
    /// Thai, Cyrillic, Greek, Arabic, Hebrew, Devanagari…). For these the Latin
    /// spell-check / priority-language heuristics don't apply.
    static func isNonLatinScript(_ text: String) -> Bool {
        var latin = 0, other = 0
        for s in text.unicodeScalars where CharacterSet.letters.contains(s) {
            let v = s.value
            // Basic Latin + Latin-1 Supplement + Latin Extended-A/B (accents).
            if (0x41...0x5A).contains(v) || (0x61...0x7A).contains(v) || (0xC0...0x24F).contains(v) {
                latin += 1
            } else {
                other += 1
            }
        }
        return other > latin
    }

    /// Detect the language straight from Apple's recognizer, with no Latin bias —
    /// for non-Latin scripts, where the script makes the language unambiguous.
    /// Returns a clean English language name (e.g. "Chinese", not "zh-Hant").
    static func recognizeDirect(_ text: String) -> String? {
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(text)
        guard let lang = recognizer.dominantLanguage else { return nil }
        let base = lang.rawValue.split(separator: "-").first.map(String.init) ?? lang.rawValue
        return Locale(identifier: "en").localizedString(forLanguageCode: base)
    }

    /// Resolves a single word's language by spell-checking it against the user's
    /// languages: if it's a valid spelling in exactly one of them, that's the
    /// language. Returns nil when ambiguous (valid in several / none).
    private static func languageBySpellCheck(_ word: String, priority: [String] = []) -> String? {
        let checker = NSSpellChecker.shared
        let available = checker.availableLanguages

        // Prefer the user's configured languages (so pt/es are considered), then
        // the system languages, then sensible fallbacks.
        var codes = priority.compactMap { spellCode(forName: $0) }
        codes += Locale.preferredLanguages.compactMap {
            Locale(identifier: $0).language.languageCode?.identifier
        }
        for fallback in ["en", "fr"] where !codes.contains(fallback) { codes.append(fallback) }
        // De-duplicate, preserving order.
        var seen = Set<String>()
        codes = codes.filter { seen.insert($0).inserted }

        var validIn: [String] = []
        for code in codes {
            guard let tag = available.first(where: {
                $0 == code || $0.hasPrefix(code + "_") || $0.hasPrefix(code + "-")
            }) else { continue }
            let range = checker.checkSpelling(of: word, startingAt: 0, language: tag,
                                              wrap: false, inSpellDocumentWithTag: 0, wordCount: nil)
            if range.location == NSNotFound { validIn.append(code) }   // not misspelled = known word
        }
        guard validIn.count == 1 else { return nil }
        return Locale(identifier: "en").localizedString(forLanguageCode: validIn[0])
    }

    /// Best-effort source language for a SINGLE word, decided UP FRONT (before the
    /// LLM runs) so the card is built with the right translation targets — no
    /// last-moment switch. Priority-aware, and it tolerates misspellings by asking
    /// the macOS spell-checker for a close correction:
    /// 1) the word is validly spelled in a priority language → that language;
    /// 2) it's a common typo of a word in a priority language (close correction) →
    ///    that language (checked in priority order);
    /// 3) it's a clean word in some other language → detect normally;
    /// 4) last resort → the user's primary language.
    static func sourceLanguageUpfront(forWord word: String, priority: [String]) -> String? {
        let w = word.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !w.isEmpty else { return nil }

        // Non-Latin scripts (CJK, Thai, Cyrillic…) never map to a Latin priority
        // language — detect them by script and never fall back to French.
        if isNonLatinScript(w) {
            return recognizeDirect(w) ?? detectLanguageName(w) ?? priority.first
        }

        // Scan the priority languages IN ORDER and accept the FIRST where the word
        // is either validly spelled OR a close typo. This mirrors the correction's
        // rule: a word that is a plausible (possibly misspelled) word in a HIGHER-
        // priority language wins over an exact match in a lower-priority one. So
        // "Antonym" with French before English reads as French (a 1-letter typo of
        // « antonyme »), exactly as the correction concludes — which lets the
        // redundant French translation target be swapped for English. Doing valid-
        // then-typo per language (instead of all-valid first, then all-typo) is what
        // gives the higher-priority language precedence.
        let checker = NSSpellChecker.shared
        let range = NSRange(location: 0, length: (w as NSString).length)
        for name in priority {
            if isValidSpelling(w, languageName: name) { return name }
            guard let tag = spellTag(forName: name) else { continue }
            let guesses = checker.guesses(forWordRange: range, in: w, language: tag,
                                          inSpellDocumentWithTag: 0) ?? []
            if guesses.contains(where: { editDistance(w.lowercased(), $0.lowercased()) <= 2 }) {
                return name
            }
        }

        if WidgetSpec.commonLanguages.contains(where: { isValidSpelling(w, languageName: $0) }) {
            return detectLanguageName(w)
        }
        return priority.first
    }

    /// The macOS spell-checker language tag for an English language name.
    private static func spellTag(forName name: String) -> String? {
        guard let code = spellCode(forName: name) else { return nil }
        return NSSpellChecker.shared.availableLanguages.first {
            $0 == code || $0.hasPrefix(code + "_") || $0.hasPrefix(code + "-")
        }
    }

    /// Levenshtein edit distance (small words only).
    static func editDistance(_ a: String, _ b: String) -> Int {
        let s = Array(a), t = Array(b)
        let n = s.count, m = t.count
        if n == 0 { return m }
        if m == 0 { return n }
        var d = Array(0...m)
        for i in 1...n {
            var prev = d[0]
            d[0] = i
            for j in 1...m {
                let tmp = d[j]
                d[j] = Swift.min(d[j] + 1, d[j - 1] + 1, prev + (s[i - 1] == t[j - 1] ? 0 : 1))
                prev = tmp
            }
        }
        return d[m]
    }

    /// Whether `word` is a valid spelling in the given (English-named) language.
    static func isValidSpelling(_ word: String, languageName: String) -> Bool {
        guard let code = spellCode(forName: languageName) else { return false }
        let checker = NSSpellChecker.shared
        guard let tag = checker.availableLanguages.first(where: {
            $0 == code || $0.hasPrefix(code + "_") || $0.hasPrefix(code + "-")
        }) else { return false }
        let range = checker.checkSpelling(of: word, startingAt: 0, language: tag,
                                          wrap: false, inSpellDocumentWithTag: 0, wordCount: nil)
        return range.location == NSNotFound
    }

    private static func spellCode(forName name: String) -> String? {
        ["english": "en", "french": "fr", "spanish": "es", "portuguese": "pt",
         "german": "de", "italian": "it", "dutch": "nl", "russian": "ru"][name.lowercased()]
    }

    /// Soft bias toward the languages the user actually reads/writes. When the user
    /// has configured priority languages, we hint EQUALLY for all of them (so no
    /// single language — e.g. French — drowns out a clear Portuguese phrase); the
    /// text itself then decides. Falls back to the system languages otherwise.
    private static func preferredLanguageHints(priority: [String] = []) -> [NLLanguage: Double] {
        var hints: [NLLanguage: Double] = [:]
        for name in priority {
            if let code = spellCode(forName: name) { hints[NLLanguage(rawValue: code)] = 1.0 }
        }
        if !hints.isEmpty { return hints }

        for id in Locale.preferredLanguages {
            let code = Locale(identifier: id).language.languageCode?.identifier ?? String(id.prefix(2))
            hints[NLLanguage(rawValue: code), default: 0] += 1.0
        }
        for lang in [NLLanguage.english, .french] where hints[lang] == nil {
            hints[lang] = 0.3
        }
        return hints
    }

    static func label(for widget: WidgetSpec) -> String {
        switch widget.task {
        case .correct:   return "CORRECTION"
        case .rules:     return "RULES"
        case .rephrase:  return "REPHRASE"
        case .translate: return "TRANSLATION:\(widget.language ?? "English")"
        case .synonyms:  return "SYNONYMS"
        case .antonyms:  return "ANTONYMS"
        case .conjugate: return "CONJUGATION:\(widget.language ?? "English")"
        case .tone:      return "TONE:\(widget.tone ?? "Neutral")"
        case .define:    return "DEFINE"
        case .custom:
            // Assaini : un crochet ou un saut de ligne dans le nom d'une action
            // personnalisée casserait tout le protocole de marqueurs « [LABEL] »
            // (section jamais retrouvée, appel repayé pour rien).
            let raw = (widget.customName ?? "Custom").uppercased()
            let cleaned = raw
                .components(separatedBy: CharacterSet(charactersIn: "[]\n\r"))
                .joined()
                .trimmingCharacters(in: .whitespaces)
            return "CUSTOM:\(cleaned.isEmpty ? "CUSTOM" : cleaned)"
        case .styleCheck: return "STYLE"
        case .pronounce:    return "PRONOUNCE"
        case .wordFamily:   return "WORDFAMILY"
        case .falseFriends: return "FALSEFRIENDS"
        case .etymology:    return "ETYMOLOGY"
        case .explain:      return "EXPLAIN"
        }
    }

    // La chaîne « known keys » (Phase 1b, vocabulaire de clés de règles injecté
    // dans le prompt RULES) a été retirée le 2026-08-07 : aucun appelant ne
    // fournissait jamais de clés, le bloc était donc toujours vide. Voir
    // l'historique git pour la machinerie (knownKeysBudget, vocabularyForPrompt,
    // knownKeysNote) et les mesures de coût qui avaient déjà conduit à la
    // plafonner à 60 clés.

    static func build(widgets: [WidgetSpec], text: String,
                      priorityLanguages: [String] = [], forcedLanguage: String? = nil,
                      appLanguage: String = "English", immersion: Bool = false,
                      memory: String = "")
        -> (prompt: LLMPrompt, mappings: [Mapping]) {
        // The language explanations (Grammar-rules WHY, Define, Style) are written
        // in — driven GLOBALLY by the app language and the immersion toggle, NOT
        // per card: immersion ON → the corrected text's own language; OFF → the
        // app's interface language.
        //
        // NAME THE LANGUAGE, NEVER POINT AT IT. Immersion used to be expressed as
        // "the SAME language as the input text", which asks the model to resolve a
        // reference instead of following an instruction. It resolves it wrong often
        // enough to matter: on 2026-08-02, with the app set to English and immersion
        // on, English sentences came back with « Le style est clair et direct » under
        // Style check and French rule explanations under Grammar rules, because the
        // prompt also requests French and Portuguese translations and the model drifts
        // toward the languages it sees most. We already detect the input language
        // deterministically, so we spell it out. The vague phrasing survives only as a
        // fallback for text too short to identify.
        let detected = forcedLanguage ?? Self.detectLanguageName(text, priority: priorityLanguages)
        let globalExplIn = immersion
            ? (detected ?? "the SAME language as the input text")
            : appLanguage
        var mappings: [Mapping] = []
        var lines: [String] = []
        let hasTranslation = widgets.contains { $0.task == .translate }
        let otherLang = hasTranslation ? "the translation language" : "English"

        // A user-forced language (manual override) wins; otherwise the model
        // keeps the input's own language.
        // Same disease as globalExplIn above, one more place: "the SAME language as
        // the input text" is a reference the model has to resolve, and it resolved
        // it to French for an English sentence on 2026-08-02 (« La phrase est
        // désormais grammaticalement correcte » under Rephrasing, in an otherwise
        // fully English card). We know the language, so we name it.
        let sourceLang = detected ?? "the SAME language as the input text (detect it from the text itself)"

        // When the user has active memory, REPHRASE and TRANSLATION may emit an
        // optional "MEMORY:" line naming what a memory preference changed (e.g.
        // vouvoiement) — rendered as a discreet blue note so the user SEES the
        // memory acting. Costs a few output tokens only when a preference actually
        // applies; no extra request.
        let memoryActive = !memory.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty

        // UN LABEL PAR SECTION, MÊME QUAND DEUX SECTIONS FONT LA MÊME CHOSE.
        //
        // Une carte peut parfaitement contenir deux fois la même tâche : deux
        // Corrections, deux Traductions vers la même langue. Sans ce compteur,
        // les deux portent le label « [CORRECTION] », le prompt demande deux
        // fois la même section, et le parseur ci-dessous retrouve la MÊME
        // position pour les deux. Il calculait alors un intervalle à l'envers,
        // et la bibliothèque standard tuait le processus sur-le-champ :
        // « Range requires lowerBound <= upperBound ». La carte restait sur
        // « Generating… », puis l'application disparaissait.
        var labelSeen: [String: Int] = [:]

        for widget in widgets {
            let base = label(for: widget)
            let occurrence = (labelSeen[base] ?? 0) + 1
            labelSeen[base] = occurrence
            let label = occurrence == 1 ? base : "\(base) \(occurrence)"
            mappings.append(Mapping(id: widget.id, label: label))
            switch widget.task {
            case .correct:
                lines.append("[\(label)] → the text with every spelling, accent, apostrophe, agreement, conjugation and clear word mistake fixed, written in \(sourceLang). NEVER translate it or change its language. Do NOT change the input's REGISTER or form of address: « tu » stays « tu », « vous » stays « vous », « ton » stays « ton ».\(memoryActive ? " A vouvoiement or register preference from USER MEMORY does NOT apply to this section: it affects only REPHRASE and TRANSLATION." : "") Swapping tu↔vous is NEVER a correction because « tu vas » is perfectly correct. Do NOT add, remove or change quotation marks or guillemets («»), do NOT change the capitalization of the first word, and KEEP the input's final punctuation exactly as it is — do not add a final period if the input has none (it may be a fragment), and do not remove the final period or other end punctuation if the input has one. Fix mid-sentence punctuation only when it is a GENUINE error (e.g. a clearly missing comma), not for optional/stylistic reasons. PUNCTUATION THAT THE LANGUAGE ITSELF MAKES OBLIGATORY IS A GENUINE ERROR WHEN IT IS MISSING, and you MUST add it: in Spanish, a direct question or exclamation MUST open with ¿ or ¡, and the same applies to any comparable obligatory mark in another language. The ¿ opens the QUESTION, not necessarily the sentence: put it immediately before the interrogative part and nowhere else — «Desde cuando estas aqui?» → «¿Desde cuándo estás aquí?», but «No se si vino, pero cuanto llevas esperando?» → «No sé si vino, pero ¿cuánto llevas esperando?», never «¿No sé si vino…». REGIONAL VARIANTS ARE NOT MISTAKES: never \"correct\" a spelling that is standard in another variety of the same language. British and American English are both correct (realise/realize, colour/color, centre/center, travelled/traveled, organisation/organization), and so are European and Brazilian Portuguese, or Iberian and Latin-American Spanish. Keep the variety the writer is using and never report it in the RULES section. Change ONLY genuine spelling, grammar and punctuation mistakes; if there is no genuine mistake, repeat the text EXACTLY, character for character. SCAN THE WHOLE INPUT, CLAUSE BY CLAUSE. A sentence very often carries the SAME kind of mistake twice — two subjunctive triggers, two agreements, two accents — and fixing only the first occurrence is a FAILURE. Before you answer, re-read your correction against the input and check that EVERY clause has been examined, not just the opening one. If a RULES section is also requested, the CORRECTION must APPLY every fix reported there — the two sections must never contradict each other.")
            case .rules:
                // KEY ET NAME ONT ÉTÉ RETIRÉS DU GABARIT (2026-08-09).
                //
                // Ils appartenaient à la fonctionnalité d'apprentissage, retirée
                // depuis : KEY était l'identifiant stable d'une règle curée, NAME
                // son titre de flashcard. `RulesView` les analyse encore et les
                // range dans son bloc, où deux commentaires disent d'ailleurs
                // « hidden from the card » — personne ne les lit ensuite.
                //
                // La consigne de KEY faisait à elle seule 2 800 caractères, soit
                // environ sept cents tokens payés à CHAQUE correction, et elle se
                // terminait par « avant d'inventer une clé, lis la LISTE DES CLÉS
                // CONNUES ci-dessous » — une liste supprimée le 7 août. On
                // demandait donc au modèle de consulter un contenu absent.
                //
                // CAT RESTE, et ce n'est pas une inconséquence : `ErrorCategory`
                // le consomme réellement (RulesView le résout, LookupStatsStore
                // en fait le classement des fautes du Profil). Retirer les trois
                // d'un bloc, comme la symétrie y invitait, aurait cassé cette
                // statistique.
                // `language` carries the chosen EXPLANATION language (nil = the
                // language of the analyzed text). It affects only this section.
                let explIn = globalExplIn
                lines.append("""
                [\(label)] → For EACH real mistake, output one block with EXACTLY these lines (keep the field keys WRONG/FIX/TYPE/CAT/WHY in English and in this order), and separate blocks with a blank line. If ONE phrase contains SEVERAL distinct errors (e.g. a missing accent AND a missing apostrophe, like "a cause dun" → "à cause d'un"), output a SEPARATE block for EACH error, each with its own precise TYPE/CAT, and keep WRONG/FIX as narrow as possible (the smallest span that shows that single error: "a" → "à", then "dun" → "d'un").
                WRONG: <the incorrect word or phrase, exactly as written in the text>
                FIX: <the corrected word or phrase>
                TYPE: <the SINGLE most precise grammatical category for the mistake, written in English. Prefer one of: Spelling, Accent, Apostrophe, Agreement, Conjugation, Punctuation, Capitalization, Syntax, Word choice (a missing apostrophe is "Apostrophe", a missing accent is "Accent"). But if the language doesn't use those concepts (e.g. Japanese, Chinese, Korean, Thai), use the category that actually fits that language instead — for example: Particle, Politeness, Word order, Character choice, Okurigana, Counter, Tone, Spacing.>
                CAT: <ONE code that best classifies THIS mistake, chosen EXACTLY from this closed list (output only the code, lowercase, no spaces): \(ErrorCategory.promptList). Disambiguation: a verb wrong because it doesn't match its subject in number/person = subjectVerbAgreement (NOT conjugation); a wrong tense/mood = verbTense; an irregular wrong verb form = conjugation; gender/number of an adjective/participle/determiner = agreement; ONLY an accent differs = accentuation (NOT spelling); a missing apostrophe/elision (l', d', j', c'est) = contraction (NOT punctuation). If none fits, use "other".>
                WHY: <TEACH the underlying grammar or spelling RULE — the general principle the user should learn — then show how it applies here, and end with a short example. Do NOT just say the word is misspelled or only give the correct form: explain the rule itself so the mistake is understood and never repeated. BE DECISIVE AND BRIEF: state the rule as a fact, in THREE SENTENCES AT MOST. Never hedge and never contradict yourself inside one WHY (« although X, however Y, but in this case Z » is a failure), never argue for a form you are rejecting, and never list conjugations or tenses that have nothing to do with the mistake. If you are unsure of the rule's technical NAME, describe the rule in plain words instead of guessing a label. A WHY that wanders is worse than a short one: the reader stops trusting it. Write in \(explIn)>
                NEVER output a block whose WRONG and FIX are identical: if a word is already correct, do not mention it at all — report ONLY real changes. NEVER report a change of REGISTER or form of address (« tu » → « vous », « ton » → « votre », « toi » → « vous », « te » → « vous »…) as a mistake: it is a preference, NOT a grammar error — « tu vas » is correct and must never be flagged.\(memoryActive ? " A vouvoiement/register preference from USER MEMORY affects ONLY the REPHRASE and TRANSLATION sections, never this one." : "") Write the WHY entirely in \(explIn), never mixing in words from another language. Every mistake reported here must ALSO be fixed in the CORRECTION section (stay consistent). A DEFENSIBLE VARIANT IS NOT A MISTAKE, BUT THE LIST OF DEFENSIBLE VARIANTS IS CLOSED. Only these four count as defensible and must NOT produce a WRONG/FIX block: an optional plural on a mass noun (« beaucoup d'effort » vs « beaucoup d'efforts »); a genuinely ambiguous parse where BOTH readings are correct in context (« quoique » vs « quoi que »); a regional variety of the same language; a register or form of address. EVERYTHING ELSE THAT A GRAMMAR DESCRIBES AS A RULE IS A MISTAKE AND MUST BE REPORTED, even when the wrong form is extremely common in speech, even when it is widely tolerated in the press, and even when the correct form sounds stiff. In particular, these ARE mistakes and must produce a WRONG/FIX block, never a mere rephrasing suggestion: the past participle after « en » (« des photos, j'en ai prises » → « j'en ai pris »); a gérondif whose subject differs from the main verb's (« En ouvrant le courrier, une mauvaise nouvelle m'attendait »); « amener » used for an object where the verb is « apporter »; the mood required after a conjunction; and any agreement rule. When you hesitate between « defensible » and « wrong », report it as a MISTAKE. A mistake left unreported teaches the writer nothing; a mistake reported can still be discussed.
                Punctuation errors ARE real mistakes you MUST report (TYPE "Punctuation"): a missing or misplaced comma, a needed question mark or exclamation mark, a wrong period, etc. — explain WHY the punctuation belongs there. Report EVERY change the correction makes, including punctuation. But do NOT report missing quotation marks/guillemets, first-word capitalization, or a missing FINAL period as mistakes. Do not add anything else. If the text has NO mistake, output exactly one line: OK: <one short sentence in \(explIn) saying there is no spelling or grammar mistake in this selection>
                """)
            case .rephrase:
                lines.append("""
                [\(label)] → Offer a better way to phrase the text, in \(sourceLang) (NEVER translate it to another language). Follow these rules strictly:
                • NEVER change the MEANING: keep the same sense, tense, register and intent. Do NOT swap a word for a near-synonym that shifts the nuance (e.g. do NOT turn "oublier" into "laisser", "quand" into "si", or "là" into "sur place") — that is not an improvement, it changes what the person is saying.
                • Rephrase ONLY when it GENUINELY improves clarity or naturalness, or fixes an incorrect / unidiomatic phrasing (e.g. the French "si j'aurais su" → "si j'avais su"). A cosmetic synonym swap on an already-fine sentence is NOT a valid rephrasing.
                • SUBTLE LEXICAL SUGGESTION (never an error): when the input uses a form that is DEFENSIBLE but where a DIFFERENT word or spelling is more standard or is more likely what the writer meant — especially easily-confused pairs (« quoi que » / « quoique », « censé » / « sensé », « plus tôt » / « plutôt », « beaucoup d'effort » / « beaucoup d'efforts »…) — offer the more standard/likely form in BETTER, and in WHY note briefly that BOTH are possible and what the nuance is (e.g. « 'Quoi que tu décides' en deux mots = 'peu importe ce que tu décides' ; 'quoique' en un mot voudrait dire 'bien que'. »). Present it as a gentle suggestion, NOT as a correction of a wrong sentence. Do this ONLY for a genuine ambiguity or a classic confusion — NEVER invent a suggestion for an already-clear, unambiguous sentence, and NEVER change the meaning.
                • If the text is ALREADY correct and natural (and carries no such ambiguity), do NOT force a change: repeat it UNCHANGED and say it's already good.\(memoryActive ? "\n                • EXCEPTION — a USER MEMORY preference about REGISTER or FORM OF ADDRESS overrides the \"don't change if already fine\" rule for THIS section: if the memory asks for a specific register (e.g. vouvoiement — always « vous », never « tu »; or always « tu »; or a formal/informal tone) and the input does not follow it, applying that preference IS a genuine, REQUIRED improvement. Rephrase to honour it even if the sentence is otherwise correct (e.g. with a \"always vous\" memory: « Quelle est ta destination ? » → « Quelle est votre destination ? », « tu peux m'aider » → « pouvez-vous m'aider »), and say so briefly in WHY. Change ONLY what the register requires (pronouns, possessives, verb endings) — never the meaning." : "")
                Output EXACTLY these lines. BETTER and WHY must AGREE: if BETTER differs from the input in ANY way, WHY must name that change; never write that nothing needed changing while BETTER is not identical to the input.
                BETTER: <the improved phrasing — or the text unchanged if it's already correct and natural — in \(sourceLang)>
                WHY: <one or two short sentences in \(globalExplIn): what was genuinely wrong or improved (including any punctuation change), OR simply state that the sentence is already clear and natural (written in \(globalExplIn)) when nothing needed changing. CHECK BEFORE WRITING THIS LINE: compare BETTER with the input character by character. If they differ in ANY way, you MUST name here what you changed; writing that nothing needed changing while BETTER is not identical to the input is a contradiction and an error.>\(memoryActive ? "\n                MEMORY: <OPTIONAL — add this line ONLY when a USER MEMORY preference actually shaped this rephrasing (e.g. you applied vouvoiement/« vous »): a very short note in \(appLanguage) of what you changed to honour it, e.g. « Vouvoiement appliqué (tu → vous) ». OMIT this line entirely when no memory preference affected the rephrasing — never add it otherwise.>" : "")
                """)
            case .translate:
                let lang = widget.language ?? "English"
                // LA CONSIGNE COMMUNE EST SORTIE D'ICI (2026-08-09). Elle était
                // recopiée MOT POUR MOT pour chaque langue cible : 2 625
                // caractères, soit 656 tokens, multipliés par le nombre de
                // traductions. Une carte à trois langues payait donc près de
                // deux mille tokens pour lire trois fois la même chose — et le
                // comble est que ce texte commence par « une seule règle pour
                // TOUTE la carte », règle globale répétée section par section.
                // Elle est désormais émise UNE fois dans `translationNote`.
                lines.append("[\(label)] → the text translated into \(lang) only, written in fully correct \(lang) spelling following that language's own orthography rules given above: «manana» is not «mañana», and «habria» is not «habría».\(memoryActive ? " If a USER MEMORY preference actually shaped this translation (e.g. a formal register / vouvoiement, rendered in \(lang) by its own polite forms), add ONE final separate line 'MEMORY: <a very short note in \(appLanguage) of what you applied>'; otherwise do NOT add that line. HARD RULE: only a language with a tu/vous (T–V) distinction can carry this note — French, Portuguese, Spanish, Italian, German… For \(lang == "English" ? "English" : "a language whose « you » is neutral (English, Chinese, Japanese, Korean, Thai…)"), you MUST NEVER add a MEMORY line about vouvoiement/register: there is literally no « tu » vs « vous » there, so nothing was applied and adding the line is an ERROR." : "")")
            case .synonyms:
                let n = min(max(widget.count ?? 6, 1), 10)
                lines.append("[\(label)] → EXACTLY \(n) DISTINCT synonyms in \(sourceLang) (NOT \(otherLang)), comma-separated, nothing else. Return all \(n): every one must be different from the others and from the original word. If the most common synonyms run out, add less common but still valid synonyms or close near-synonyms (single words or short expressions) until you reach \(n). Never repeat, and never return fewer than \(n).")
            case .antonyms:
                let n = min(max(widget.count ?? 6, 1), 10)
                lines.append("[\(label)] → EXACTLY \(n) DISTINCT antonyms in \(sourceLang) (NOT \(otherLang)), comma-separated, nothing else. Return all \(n): every one must be different from the others. If direct antonyms run out, add words/expressions with the opposite meaning (single words or short expressions) until you reach \(n). Never repeat, and never return fewer than \(n).")
            case .tone:
                let tone = widget.tone ?? "Neutral"
                lines.append("[\(label)] → Rewrite the text in \(ToneCatalog.instruction(for: tone)), written in \(sourceLang) (NEVER translate it or change its language). Keep the meaning and every piece of information; change only the tone, wording and style. Match the medium of the original (an email stays an email, a chat message stays a chat message). Output ONLY the rewritten text — no quotes, no commentary.")
            case .define:
                let explIn = globalExplIn
                // The user chooses which optional fields appear; Meaning is always
                // first. Only the chosen lines are requested, in a canonical order.
                let chosen = (widget.defineFields ?? DefineField.defaults)
                    .sorted { a, b in
                        (DefineField.allCases.firstIndex(of: a) ?? 0)
                            < (DefineField.allCases.firstIndex(of: b) ?? 0)
                    }
                let meaningLine = "MEANING: <a real, self-contained DEFINITION in \(explIn) that EXPLAINS the sense — a proper dictionary-style gloss (what the word denotes, and what it conveys / when it is used), written as a full explanatory phrase. Do NOT just list synonyms: a bare string of near-synonyms is not acceptable. You may add one synonym at the end for reference, but the core must explain. If it has several common senses, give the 2 most frequent separated by \" | \">"
                let singleWordLines = ([meaningLine] + chosen.map { $0.promptLine(explIn: explIn) })
                    .joined(separator: "\n")
                // Language rule, tailored to the chosen fields.
                let explKeys = ["MEANING"] + chosen.filter { !$0.inInputLanguage && $0 != .pronunciation }.map(\.key)
                let inputKeys = chosen.filter { $0.inInputLanguage }.map(\.key)
                var langRule = "TWO languages may be involved and must NEVER be mixed inside a field: \(explKeys.joined(separator: ", ")) are written in \(explIn)"
                if !inputKeys.isEmpty {
                    langRule += "; \(inputKeys.joined(separator: ", ")) are written 100% in the INPUT'S OWN language (the language of the selected word itself — every word in that language, never one from another)"
                }
                if chosen.contains(.pronunciation) { langRule += "; PRONUNCIATION is IPA" }
                langRule += "."
                lines.append("""
                [\(label)] → A universal dictionary entry, adapted to the input. \(langRule) If the input is MISSPELLED, define its CORRECTED form and open MEANING with the fix (e.g. for an English input "definately": MEANING: definately → definitely: <meaning>), and use the corrected form — in the input's language — throughout the input-language fields.
                If the input is a SINGLE WORD or a SHORT EXPRESSION (an idiom, a phrasal verb…), output EXACTLY these lines, in this order:
                \(singleWordLines)
                If the input is a LONGER PASSAGE, output instead:
                MEANING: <what the passage means in plain words, in \(explIn) — including any idioms or slang it contains>
                NUANCE: <one short line, in \(explIn): tone, register, connotation or cultural note worth knowing>
                Plain text only, exactly those field labels in English.
                """)
            case .pronounce:
                let explIn = globalExplIn
                lines.append("""
                [\(label)] → Help the reader actually SAY the input word. Output EXACTLY these two lines:
                IPA: <the IPA (International Phonetic Alphabet) transcription between slashes, e.g. /ˈæntəˌnɪm/>
                SAY: <a simple phonetic RESPELLING that a \(explIn) speaker can read out loud — split the word into syllables joined by hyphens and put the STRESSED syllable in CAPITALS, using \(explIn) spelling conventions (not IPA), e.g. English "antonym" for a French reader → "ANN-to-nim">
                Output only those two lines, nothing else.
                """)
            case .wordFamily:
                lines.append("[\(label)] → The WORD FAMILY of the input, in its OWN language (the language of the selected word — never translate). Give the base form and the main related/derived words (e.g. for French \"masquée\": masquer, masque, masqué, démasquer, masquage). Output a SINGLE comma-separated line of 3 to 8 real, DISTINCT words, each optionally followed by a short part-of-speech tag in parentheses (v., n., adj., adv.). No sentence, no explanation, no other language.")
            case .falseFriends:
                let explIn = globalExplIn
                lines.append("[\(label)] → Written in \(explIn). If the input word has well-known FALSE FRIENDS (a word that looks similar in another language but means something different) or is easily CONFUSED with another word (across the user's languages, or a classic same-language confusion), warn about it in 1 to 3 short lines: name the trap and give the real meanings on each side. You may add ONE short usage NUANCE line if genuinely useful. If there is no notable false friend or confusion for this word, output exactly ONE short line saying so (in \(explIn)). Plain prose, no field labels.")
            case .etymology:
                let explIn = globalExplIn
                lines.append("""
                [\(label)] → Two short lines, written in \(explIn), with these exact English labels:
                ORIGIN: <the word's etymology in ONE concise sentence — the language(s) it comes from and the original root meaning>
                FREQUENCY: <how common the word is today: a CEFR level (A1–C2) when it applies, plus one of very common / common / uncommon / rare / literary or formal>
                Output only those two lines, nothing else.
                """)
            case .explain:
                let explIn = globalExplIn
                lines.append("[\(label)] → Explain what the input REALLY means, in plain \(explIn), for someone who didn't understand it. Give ONE clear, simple sentence (two at most) capturing the essential meaning. If it is an idiom, a cultural reference, slang, sarcasm, a phrasal verb, jargon, or an ambiguous or implicit phrase, say what it ACTUALLY means, not a literal word-by-word gloss. Output ONLY the explanation, no preamble and no labels.")
            case .custom:
                let instruction = (widget.customPrompt ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                lines.append("[\(label)] → Apply this user-defined instruction to the text, and output ONLY the result (no preamble, no commentary): \(instruction)")
            case .styleCheck:
                let explIn = globalExplIn
                lines.append("""
                [\(label)] → Analyze the text's STYLE (not its grammar — do NOT report spelling/grammar mistakes here). Look for: needless repetition of a word or structure, wordiness and filler, overly long or nested sentences, overused passive voice, clichés, and register inconsistencies. For EACH real style issue, output one block with EXACTLY these lines, separated by a blank line:
                WRONG: <the offending fragment, exactly as written — keep it SHORT>
                FIX: <a tighter/better version of that fragment, in the text's own language>
                TYPE: <ONE word in English: Repetition, Wordiness, LongSentence, Passive, Cliche, Register>
                WHY: <one or two short sentences in \(explIn) explaining the style principle — plain words, no jargon>
                Report only GENUINE issues worth fixing (an empty list is a fine answer); never invent problems in clean text. If the style is fine, output exactly one line: OK: <one short sentence in \(explIn) saying the style reads well>
                """)
            case .conjugate:
                let lang = widget.language ?? "English"
                let tenses = (widget.tenses ?? []).joined(separator: ", ")
                let isWord = !text.trimmingCharacters(in: .whitespacesAndNewlines).contains { $0.isWhitespace }
                if isWord {
                    // Single verb → full conjugation table (forms only, no pronouns).
                    lines.append("""
                    [\(label)] → Conjugate the verb (or its most likely infinitive) in \(lang). The tenses below are given by UNIVERSAL names — map each to \(lang)'s equivalent tense: \(tenses). For EACH tense, in that order, output a line "TENSE: <the tense's natural name in \(lang)>" then one line per grammatical person in the standard order (1sg, 2sg, 3sg, 1pl, 2pl, 3pl), each line containing ONLY the conjugated verb form — NO pronoun, NO label, NO colon. If \(lang) has no equivalent for a tense, output the TENSE line then a single line "(not used in \(lang))". Separate tenses with a blank line. Output nothing else.
                    """)
                } else {
                    // A phrase → rewrite the WHOLE sentence in each tense (no persons).
                    lines.append("""
                    [\(label)] → Rewrite the WHOLE input sentence in \(lang). The tenses below are given by UNIVERSAL names — map each to \(lang)'s equivalent tense: \(tenses). For EACH tense, in that order, conjugate the sentence's main verb into that tense and keep the rest of the sentence; do NOT list grammatical persons. Output a line "TENSE: <the tense's natural name in \(lang)>" then ONE line with the full sentence rewritten in that tense. If \(lang) has no equivalent for a tense, output the TENSE line then "(not used in \(lang))". Output nothing else.
                    """)
                }
            }
        }

        // Only reference sections that are ACTUALLY requested — naming absent ones
        // (e.g. "SYNONYMS") primes some models into hallucinating them.
        let rulesNote = widgets.contains(where: {
            $0.task == .rules || $0.task == .define || $0.task == .styleCheck
                || $0.task == .falseFriends || $0.task == .etymology || $0.task == .explain
        }) ? " Exception: when a section's own instructions specify an explanation language for some of its fields, those instructions win for those fields." : ""
        let langNote: String
        let priorityNote: String
        if let forced = forcedLanguage {
            langNote = "The input text IS in \(forced) — treat it as \(forced) even if it looks ambiguous. Write EVERY section in \(forced), never another language; only TRANSLATION sections use their own target languages.\(rulesNote)"
            priorityNote = ""
        } else {
            // Naming the language beats pointing at it. The hedge is deliberate:
            // detection is reliable but not infallible, so the model may override it
            // when the text is plainly in another language — what it may NOT do is
            // drift toward the languages it sees in the TRANSLATION sections.
            if let detected {
                langNote = "The input text is in \(detected). Write EVERY section in \(detected), never in another language, and never translate the text itself; only TRANSLATION sections use their own target languages. If the text is plainly NOT \(detected), use the language it is actually in — but never a language that merely appears elsewhere in this prompt.\(rulesNote)"
            } else {
                langNote = "First, identify the language of the input text. Write EVERY section in that same language (never translate it); only TRANSLATION sections use their own target languages.\(rulesNote)"
            }
            if priorityLanguages.isEmpty {
                priorityNote = ""
            } else {
                let list = priorityLanguages.joined(separator: ", ")
                // The "prefer the highest-priority language" tie-breaker is meant for a
                // SINGLE ambiguous word. Applying it to a PHRASE mis-reads sentences whose
                // CONTENT words happen to exist in a higher-priority language (e.g. English
                // "legion before the apocalypse" wrongly read as French because légion /
                // apocalypse exist in French). For a phrase, the FUNCTION words decide.
                let isPhrase = text.trimmingCharacters(in: .whitespacesAndNewlines).contains { $0.isWhitespace }
                if isPhrase, detected != nil {
                    // LA PHRASE EST DEJA IDENTIFIEE (2026-08-09). `langNote` vient
                    // de nommer la langue et d'expliquer quoi faire si elle est
                    // fausse ; ce paragraphe redisait la meme chose en deux cents
                    // tokens, a chaque carte. Le departage reste utile pour un MOT
                    // SEUL, ou la detection locale est la moins fiable et ou le
                    // classement des langues de l'utilisateur tranche vraiment.
                    priorityNote = ""
                } else if isPhrase {
                    priorityNote = "\nThe user mainly writes in these languages, in priority order: \(list). For a PHRASE like this input, detect its language from the SENTENCE AS A WHOLE: the FUNCTION words and grammar decide it (e.g. English \"the\", \"a\", \"before\", \"is\", \"and\", \"of\"; French \"le\", \"la\", \"avant\", \"est\", \"et\", \"de\"). Do NOT switch the whole phrase to a higher-priority language just because some CONTENT words also exist in that language. Example: \"legion\" and \"apocalypse\" exist in both English and French, but \"legion before the apocalypse\" is ENGLISH, because \"before\" and \"the\" are English function words. Use the priority order ONLY to break a genuine tie when the whole phrase is truly ambiguous with no clear function words either way."
                } else {
                    priorityNote = "\nThe user mainly writes in these languages, in STRICT PRIORITY order: \(list). Rule: for a SINGLE word that could plausibly be a (possibly misspelled) word in more than one of these languages, you MUST pick the HIGHEST-priority language in the list, even if a lower-priority language looks slightly more likely. Only pick a lower-priority language when the word is clearly and exclusively that language. For example, with priority French before Spanish, a word that could be either French or Spanish must be corrected as French."
                }
            }
        }

        // L'ACCORD : UN SOCLE UNIVERSEL, PUIS LES PIÈGES DE LA LANGUE.
        //
        // Le socle part toujours. Le détail vient de `grammarTraps`, et lui seul
        // dépend de la langue du texte. Quand la détection échoue, sur un mot
        // isolé par exemple, la langue principale de l'utilisateur est le
        // meilleur pari disponible : c'est celle qu'il écrit le plus souvent.
        let needsAgreement = widgets.contains(where: { $0.task == .correct || $0.task == .rules })
        let trapLanguage = forcedLanguage ?? detected ?? priorityLanguages.first
        let agreementNote = !needsAgreement ? ""
            : Self.agreementCore + (trapLanguage.flatMap { Self.grammarTraps[$0] } ?? "")

        // PER-LANGUAGE ORTHOGRAPHY. Only for the languages this request actually
        // touches — the source language plus every translation/conjugation target —
        // so a one-target call stays a small prompt. This is the block that stops us
        // discovering, one card at a time, that the model strips Spanish accents,
        // forgets the Italian courtesy capital or lowercases German nouns.
        let involvedLanguages: [String] = {
            var all: [String] = []
            if let detected { all.append(detected) }
            all.append(contentsOf: widgets.compactMap { $0.language })
            var seen = Set<String>()
            return all.filter { seen.insert($0).inserted }
        }()
        let orthographyLines = involvedLanguages.compactMap { Self.orthography[$0] }
        var conventionsNote = ""
        if !orthographyLines.isEmpty {
            let header = "\nWRITE EVERY LANGUAGE THE WAY IT IS REALLY WRITTEN: full standard orthography, punctuation and capitalisation, never an ASCII approximation. A text missing its diacritics or its capitals is WRONG, not a variant:\n"
            conventionsNote = header + orthographyLines.map { "- " + $0 }.joined(separator: "\n")
        }

        // The user's curated memory (facts/preferences), injected as its own block
        // just before the sections. Empty string when the user has no active
        // memory, so nothing is added in that case.
        let memoryBlock = memory.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "" : "\n\n" + memory.trimmingCharacters(in: .whitespacesAndNewlines)

        // LA DERNIERE CHOSE QUE LE MODELE LIT AVANT D'ECRIRE.
        //
        // Le 7 août, gpt-4-turbo a reçu quatre sections TRADUCTION et n'en a
        // produit qu'une : 18 tokens de réponse, fin normale côté serveur, pas
        // de troncature. Il n'avait pas désobéi à une règle, il avait perdu le
        // fil. Les consignes par section font 200 à 400 mots chacune ; après la
        // quatrième, la phrase d'ouverture « produce ONLY the sections listed
        // below » est à deux mille tokens derrière lui.
        //
        // Cette liste est courte, elle est nue, et elle est en dernier. Un
        // modèle relit toujours ce qui touche sa consigne finale.
        let checklist = mappings.isEmpty ? "" : """

        CHECKLIST — your answer MUST contain these \(mappings.count) labels, each on its own line, in this exact order:
        \(mappings.map { "[\($0.label)]" }.joined(separator: "\n"))
        Write ALL \(mappings.count). Do NOT stop after the first one. A missing label is a failed answer.

        """

        // LA CONSIGNE DE TRADUCTION, UNE SEULE FOIS POUR TOUTE LA CARTE.
        //
        // Forme d'adresse et faux amis sont des règles GLOBALES : elles parlent
        // de cohérence entre les traductions, donc les répéter dans chaque
        // section est à la fois coûteux et contradictoire. Émises ici, elles
        // valent pour toutes les cibles, et une carte à trois langues économise
        // environ mille trois cents tokens sur chaque appel.
        let translationNote = !hasTranslation ? "" : """


        TRANSLATIONS — these rules apply to EVERY translation section below.
        FORM OF ADDRESS, one rule for the WHOLE card (a USER MEMORY register preference, if there is one, overrides it): every translation section must use the SAME register, so two targets never disagree about how they address the reader. If the SOURCE text itself carries a T/V distinction (French « tu » / « vous », Spanish tú / usted, German du / Sie, Italian tu / Lei, Portuguese tu / você…), mirror THAT form in every target that has one. If the source language has no such distinction (English, Chinese, Japanese, Korean, Thai…), use the POLITE form in EVERY target: usted in Spanish, vous in French, Lei in Italian, Sie in German, você in Portuguese. This choice does not depend on which target you are writing now, so it is the same every time. Translating one sentence as « le habría enviado » in Spanish and « ti avrei inviato » in Italian is an ERROR.
        FALSE FRIENDS: translate the MEANING, never the look-alike. When the target language has a word that LOOKS like the source word but means something else, using it is a mistranslation, however tempting the resemblance: English « eventually » is Portuguese « por fim / finalmente » and Spanish « finalmente », NEVER « eventualmente » (which means « possibly »); English « actually » is French « en fait », never « actuellement »; English « library » is French « bibliothèque », never « librairie »; English « sensible » is French « sensé », never « sensible ». Ask yourself what the source word MEANS, then write the word a native speaker would actually use.
        NEVER use em dashes (—) or en dashes (–) in a translation, even if the original contains them: replace them with a comma, a colon or a new sentence.
        """

        let user = """
        You will receive a text. Produce ONLY the sections listed below. \
        For each one, write the [LABEL] exactly as shown on its own line, then the result on the next line(s). \
        Do not add any other section, note, or commentary — a [LABEL] that is not in the list below must NEVER appear in your output.
        \(langNote)\(priorityNote)\(agreementNote)\(conventionsNote)\(translationNote)\(memoryBlock)

        Sections:
        \(lines.joined(separator: "\n"))
        \(checklist)
        Text:
        \(text)
        """

        let system = "You are a precise multilingual writing assistant. The CORRECTION is the input text rewritten correctly in its OWN language — never a translation. Follow the requested format exactly and output nothing else."

        let prompt = LLMPrompt(system: system, user: user)
        return (prompt, mappings)
    }


    /// LES PIÈGES OBLIGATOIRES, UNE LANGUE À LA FOIS (2026-08-10).
    ///
    /// Un modèle moyen connaît la FORME correcte et se trompe sur la RÈGLE. Sur
    /// « Se eu ver ele amanhã », deux essais de suite ont corrigé « ver » en
    /// « vir » et l'ont expliqué par un temps qui n'existe pas dans la phrase.
    /// Aucune consigne de style ne répare une connaissance absente ; une liste
    /// de règles nommées, si.
    ///
    /// Chaque entrée ne part QUE sur du texte de sa langue, environ 250 tokens,
    /// exactement comme la table d'orthographe juste au-dessus. Une carte
    /// espagnole ne paie pas les participes pronominaux français.
    ///
    /// Chaque bloc finit par ce qu'il ne faut PAS signaler. C'est la moitié la
    /// plus importante : un correcteur qui souligne du texte correct perd la
    /// confiance de son lecteur plus vite qu'un correcteur qui laisse passer.
    static let grammarTraps: [String: String] = [
        "French": "\nFRENCH, the traps that are obligatory and still missed. PAST PARTICIPLE WITH A PRECEDING DIRECT OBJECT: «les décisions qu'il a prises», «la lettre que tu as écrite». INTERROGATIVE DETERMINERS: «Quel est ta couleur ?» is WRONG because «couleur» is feminine, so «Quelle est ta couleur ?»; likewise «Quel sont tes projets ?» → «Quels sont tes projets ?». PRONOMINAL VERBS: the past participle agrees with the reflexive pronoun ONLY when that pronoun is a DIRECT object; when it is an INDIRECT object the participle stays INVARIABLE. Verbs where « se » means « à soi / l'un à l'autre » (parler à, téléphoner à, écrire à, plaire à, nuire à, mentir à, succéder à, sourire à…) take NO agreement — so «Ils se sont parlés» is WRONG and must be fixed to «Ils se sont parlé», likewise «elles se sont téléphoné», «ils se sont succédé», «elles se sont plu». (When « se » IS the direct object, it DOES agree: «elles se sont lavées», «ils se sont vus».) ADVERBIAL « tout » (meaning « entièrement / très », placed before an ADJECTIVE) is INVARIABLE — with ONE exception: before a FEMININE adjective beginning with a CONSONANT or an aspirated h it agrees («elle est toute contente», «elles sont toutes honteuses»). So before a feminine adjective beginning with a VOWEL or a mute h it STAYS « tout »: «elle est tout émue», «elles sont tout étonnées», «elle est tout heureuse» — therefore «toute émue» / «toutes émues» / «toute étonnée» are WRONG. Do NOT confuse this adverb with the DETERMINER «tout/toute/tous/toutes» before a NOUN, which agrees normally («toute la pomme», «toutes les filles»). SET PHRASES where the direct object sits AFTER the verb keep the participle INVARIABLE, the single most common trap: «elle s'est rendu compte», «elle s'est permis de répondre», «ils se sont donné rendez-vous», «elle s'est fait mal», «elles se sont succédé» — so «elle s'est rendue compte» and «elle s'est permise de…» must be fixed to «rendu» / «permis». MOOD AFTER CONJUNCTIONS: «bien que» and «quoique» express concession and ALWAYS take the SUBJUNCTIVE («bien qu'il soit tard»), while «après que» states a completed fact and ALWAYS takes the INDICATIVE («après qu'il est parti»). These two are OPPOSITE rules: never describe one with the other.",
        "Portuguese": "\nPORTUGUESE, the obligatory traps most often missed. THE FUTURE SUBJUNCTIVE (futuro do conjuntivo) is REQUIRED after «se», «quando», «enquanto», «assim que» and «depois que» whenever the clause looks to the future, and it is NOT the infinitive: «se eu ver» is WRONG and must be «se eu vir»; likewise «quando ele pôr» → «quando ele puser», «se nós ir» → «se nós formos», «quando eles fazer» → «quando eles fizerem», «se tu querer» → «se tu quiseres». GET THE PERSON RIGHT, not only the tense: the endings are eu/ele/ela «-r», tu «-res», nós «-rmos», vocês/eles «-rem» — so «assim que tu poder» is still WRONG and must be «assim que tu puderes», just as «quando nós poder» must be «quando nós pudermos». NAME THIS TENSE CORRECTLY when you explain it: it is the FUTURE SUBJUNCTIVE, never the present, never the simple future, and do not list unrelated tenses. «A GENTE» takes the THIRD PERSON SINGULAR: «a gente vamos» is WRONG, «a gente vai» is right. A subject pronoun used as a direct object («ver ele», «vi ele») is ordinary Brazilian speech, NOT a grammar mistake: never report it in RULES and never change it in the CORRECTION — offer the careful form («vê-lo», «se eu o vir») in the REPHRASE section only.",
        "Spanish": "\nSPANISH, the obligatory traps most often missed. SUBJUNCTIVE is REQUIRED after «para que», «antes de que», «sin que», «a menos que», after «cuando» pointing to the FUTURE, and after any main clause of wish, doubt, emotion or denial: «espero que vienes» is WRONG → «espero que vengas»; «no creo que es» → «no creo que sea»; «cuando llegues» for a future arrival, not «cuando llegas». Name it the SUBJUNCTIVE (subjuntivo) and say which word triggers it. IMPERSONAL «HABER» IS INVARIABLE: «habían muchas personas» is WRONG → «había muchas personas», «hubieron problemas» → «hubo problemas». FEMININE NOUNS THAT TAKE «EL»: «el agua», «el alma», «el hacha» keep «el» but stay FEMININE, so «el agua fría» and «esta agua» are CORRECT and must NOT be «fixed» to «el agua frío» or «la agua». LAÍSMO AND LOÍSMO ARE ERRORS: the indirect object is always «le/les» — «la dije la verdad» → «le dije la verdad». Do NOT report as mistakes: voseo, «ustedes» used instead of «vosotros», or any other regional form that is standard somewhere.",
        "Italian": "\nITALIAN, the obligatory traps most often missed. CONGIUNTIVO is REQUIRED after «credo/penso/spero/immagino che», «benché», «sebbene», «nonostante», «affinché» and «prima che»: «penso che è tardi» is WRONG → «penso che sia tardi»; «benché lui non viene» → «benché lui non venga». Name it the CONGIUNTIVO and say which word triggers it. But an INDICATIVE after «perché», «poiché», «siccome» or «dopo che» is CORRECT and must not be turned into a congiuntivo. AUXILIARY AND PARTICIPLE: with «essere» the participle AGREES with the subject — «lei è andato» → «lei è andata», «si sono lavate» — while with «avere» it stays invariable unless a preceding «ne» or direct-object pronoun forces agreement («ne ho comprate tre», «li ho visti»). APOSTROPHE: «un'» only before a FEMININE noun («un'amica», but «un amico»), and «qual è» NEVER takes one. ACCENTS DECIDE THE WORD: «perché» not «perchè», «è» not «e», «né», «sé», «più», «così». Do NOT report as a grammar mistake: «gli» used for «le» in speech — offer «le ho detto» in REPHRASE only.",
        "German": "\nGERMAN, the obligatory traps most often missed. VERB-FINAL IN SUBORDINATE CLAUSES introduced by «weil», «dass», «ob», «wenn», «obwohl», «damit»: «weil ich bin müde» is WRONG → «weil ich müde bin». CASE AFTER PREPOSITIONS: «mit, nach, bei, seit, von, zu, aus, außer, gegenüber» always take the DATIVE; «für, ohne, gegen, um, durch, bis» always the ACCUSATIVE; the two-way prepositions «in, an, auf, über, unter, vor, hinter, neben, zwischen» take the ACCUSATIVE for direction and the DATIVE for position — «ich gehe in die Schule» versus «ich bin in der Schule». «DAS» VERSUS «DASS»: «das» is an article or a relative pronoun, «dass» introduces a clause. EVERY NOUN IS CAPITALISED, including nominalised verbs and adjectives («das Lesen», «etwas Schönes»). Name the CASE and the rule when you explain. Do NOT report as a mistake: Swiss «ss» where Germany writes «ß».",
        "English": "\nENGLISH, the obligatory traps most often missed. A SINGULAR SUBJECT STAYS SINGULAR through the prepositional phrase that follows it: «each of», «every one of», «neither of», «either of» take a SINGULAR verb — «each of the reports was reviewed», never «were». CLASSIC CONFUSIONS that are real errors and must be reported: whose/who's, its/it's, then/than, affect/effect, fewer for countable versus less for uncountable, lie/lay/laid, and «could have» never «could of». Do NOT report as mistakes: British versus American spelling, singular «they», a split infinitive, a sentence ending in a preposition, or a missing Oxford comma. Those are style, not grammar, and flagging them destroys the reader's trust in everything else you reported.",
        "Dutch": "\nDUTCH, the obligatory traps most often missed. THE «\'T KOFSCHIP» RULE decides the past ending: after a stem ending in t, k, f, s, ch or p it is «-te/-t», otherwise «-de/-d» — «ik werkte, hij heeft gewerkt» but «ik leerde, hij heeft geleerd». STEM PLUS T: the second and third person singular add a «t» to the stem and the first person never does, and a stem already ending in d keeps both — «ik word», «hij wordt», «hij vindt». DE VERSUS HET DECIDES THE ADJECTIVE: «het kleine huis» and «de kleine tafel», but «een klein huis» loses the «e» only with a «het»-word. VERB-FINAL in subordinate clauses with «omdat», «dat», «als», «terwijl». Do NOT report as a mistake: Belgian standard variants.",
    ]

    /// Le socle universel de l'accord, envoyé quelle que soit la langue.
    private static let agreementCore = "\nMANDATORY grammatical agreement is a REAL mistake you must catch and fix — never treat it as optional or stylistic: subject–verb agreement; past-participle agreement (with “be”-type auxiliaries, and, in languages that have the rule, with a direct object placed BEFORE the verb); and the gender/number agreement of adjectives, determiners and participles with the words they refer to, INCLUDING interrogative and exclamative determiners, which must agree with the noun they question EVEN when a linking verb sits between them. Report and fix these; do NOT invent agreement errors where the agreement is already correct."

    /// Splits a (possibly partial) response into per-widget text using the labels.
    /// How each language is ACTUALLY written. Models default to an anglicised,
    /// ASCII-ish rendering: they drop diacritics, forget the courtesy capital,
    /// use English quotation marks everywhere and put no space before a French
    /// question mark. Every one of these is a visible defect to a native reader,
    /// and none of them is something the model gets right without being told.
    ///
    /// Only the languages actually involved in a request are injected, so a
    /// single-target translation stays a small prompt.
    ///
    /// INTERNE ET NON PRIVÉE (2026-08-09) : `ControlPrompt` construit sa propre
    /// invite, courte, mais réutilise CETTE table. Une seconde copie aurait
    /// divergé au premier ajout de langue, et les deux chemins auraient produit
    /// des accents différents pour le même texte.
    static let orthography: [String: String] = [
        "French": "French: accents are obligatory INCLUDING on capitals (À, É, Ê); the ligatures œ (cœur, œuvre) and æ; « guillemets » with a space inside, not \"quotes\"; a space before ; : ? ! and %; lowercase for languages and nationality adjectives (le français, un auteur français) but a capital for a person (un Français); lowercase days and months (lundi, mars).",
        "Spanish": "Spanish: á é í ó ú, ñ and ü are obligatory; the DIACRITICAL accent that separates two identical-looking words is obligatory too and is missed most often — sé (I know) vs se, él vs el, tú vs tu, mí vs mi, sí vs si, más vs mas, dé vs de, té vs te, and every interrogative or exclamative qué, quién, cuál, cuánto, cómo, dónde, cuándo, in direct AND indirect questions; a direct question or exclamation OPENS with ¿ or ¡ and closes with ? or !, and that opening mark goes immediately before the INTERROGATIVE PART, which is not always the first word of the sentence (No sé si vino, pero ¿cuánto llevas esperando?) — say so correctly when you explain it; lowercase languages, nationalities, days and months (español, lunes, marzo); « » or \" \" for quotes; usted is never capitalised mid-sentence.",
        "Portuguese": "Portuguese: ã õ ç â ê ô á í ú are obligatory; object pronouns attach with a hyphen when they follow the verb (enviei-lhe, dá-me); lowercase languages, nationalities, days and months (português, segunda-feira); the polite forms are você / o senhor / a senhora, written lowercase.",
        "Italian": "Italian: à è é ì ò ù are obligatory and the accent decides the word (perché vs caffè, e vs è); the polite forms take the COURTESY CAPITAL even mid-sentence (Lei, La, Le, Suo) because « le » in lowercase means « to her »; elisions carry an apostrophe (l'ora, dell'anno) and un' only before a FEMININE noun (un'amica, but un amico); lowercase languages, nationalities, days and months.",
        "German": "German: EVERY noun takes a capital (das Haus, die Entscheidung), which is the single most visible rule of the language; ä ö ü and ß are obligatory (ß after a long vowel or diphthong: Straße, but Fluss); the polite Sie, Ihnen, Ihr are ALWAYS capitalised while informal du is not; „low-high quotation marks\"; a comma before a subordinate clause (…, dass …, …, weil …).",
        "Dutch": "Dutch: the ij digraph capitalises as IJ, never Ij (IJsland); é and ë appear where needed (één, coëfficiënt); apostrophes in 's ochtends, 't; languages and nationalities take a CAPITAL (Nederlands, Frans), unlike French or Spanish; the polite u and informal je must not be mixed in one text.",
        "English": "English: no diacritics except in borrowings kept as such (café, naïve); capitals on languages, nationalities, days and months (English, Monday, March); \"straight or curly quotes\", never guillemets; NO space before ; : ? ! (that spacing is French and looks broken in English).",
        "Polish": "Polish: ą ć ę ł ń ó ś ź ż are obligatory and change the word; „low-high quotation marks\"; lowercase languages, nationalities, days and months.",
        "Turkish": "Turkish: ç ğ ı İ ö ş ü are obligatory, and dotted İ / dotless ı are DIFFERENT letters (İstanbul, ısı); the apostrophe separates a suffix from a proper noun (Ankara'da).",
        "Russian": "Russian: ё is written where it is pronounced when clarity requires it; « guillemets » are the standard quotation marks; lowercase languages, nationalities, days and months.",
    ]

    static func parse(_ response: String, mappings: [Mapping]) -> [UUID: String] {
        // Locate each "[label]" marker.
        var markers: [(id: UUID, range: Range<String.Index>)] = []
        for mapping in mappings {
            if let range = locate(label: mapping.label, in: response) {
                markers.append((mapping.id, range))
            }
        }
        markers.sort { $0.range.lowerBound < $1.range.lowerBound }

        // FILET DE SÉCURITÉ, ET IL DOIT RESTER MÊME MAINTENANT QUE LES LABELS
        // SONT UNIQUES. Le texte analysé vient d'un modèle : il peut répéter un
        // marqueur, en oublier un, ou en inventer. Deux marqueurs à la même
        // position produisaient un intervalle inversé, et un intervalle inversé
        // ne lève pas une erreur en Swift, il TUE le processus. Aucune réponse
        // d'un modèle ne doit pouvoir faire ça.
        var ordered: [(id: UUID, range: Range<String.Index>)] = []
        for marker in markers {
            if let last = ordered.last, marker.range.lowerBound <= last.range.lowerBound { continue }
            ordered.append(marker)
        }

        var result: [UUID: String] = [:]
        for i in ordered.indices {
            let start = ordered[i].range.upperBound
            let next = (i + 1 < ordered.count) ? ordered[i + 1].range.lowerBound : response.endIndex
            // La borne haute ne peut jamais passer sous la borne basse.
            let end = Swift.max(start, next)
            let content = String(response[start..<end]).trimmingCharacters(in: .whitespacesAndNewlines)
            result[ordered[i].id] = trimStraySections(content)
        }
        return result
    }

    /// RETROUVE UN MARQUEUR MÊME QUAND LE MODÈLE L'A RECOPIÉ DE TRAVERS.
    ///
    /// On demande « [TRANSLATION:Spanish] ». Ce qui revient est parfois
    /// « [translation: spanish] », « [TRANSLATION : Spanish] », ou la même chose
    /// tout en majuscules. Une recherche littérale ne trouve rien, la section est
    /// déclarée manquante, et on repaie un appel entier pour un texte qui était
    /// déjà là. Trois tentatives, de la plus stricte à la plus tolérante.
    private static func locate(label: String, in response: String) -> Range<String.Index>? {
        if let r = response.range(of: "[\(label)]") { return r }
        if let r = response.range(of: "[\(label)]", options: [.caseInsensitive]) { return r }
        var pattern = NSRegularExpression.escapedPattern(for: label)
        pattern = pattern.replacingOccurrences(of: ":", with: #"\s*:\s*"#)
        pattern = pattern.replacingOccurrences(of: " ", with: #"\s+"#)
        return response.range(of: #"\[\s*"# + pattern + #"\s*\]"#,
                              options: [.regularExpression, .caseInsensitive])
    }

    /// Models sometimes HALLUCINATE sections that were never requested (e.g. a
    /// "[SYNONYMS]" block inside the correction). The known labels were already
    /// consumed as split markers above, so any bracketed section header left
    /// INSIDE a section's content is foreign — cut the content there.
    ///
    /// LE FILTRE NE COUPE QUE SUR LES LABELS DE SECTION CONNUS. L'ancienne
    /// version coupait sur N'IMPORTE QUEL tag majuscule entre crochets : un
    /// texte utilisateur contenant « [TODO] relire » ou un extrait de log
    /// « [ERROR] … », fidèlement recopié par le modèle dans la CORRECTION,
    /// se faisait amputer de tout ce qui suivait, silencieusement.
    private static let strayLabelPattern =
        #"(^|\n)\s*\[\s*(?:CORRECTION|RULES|REPHRASE|TRANSLATION|SYNONYMS|ANTONYMS|CONJUGATION|TONE|DEFINE|CUSTOM|STYLE|PRONOUNCE|WORDFAMILY|FALSEFRIENDS|ETYMOLOGY|EXPLAIN)(?:\s*:[^\]\n]*)?\s*\]"#

    private static func trimStraySections(_ content: String) -> String {
        guard let r = content.range(of: strayLabelPattern,
                                    options: [.regularExpression, .caseInsensitive])
        else { return content }
        return String(content[..<r.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
