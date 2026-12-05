//
//  ControlPrompt.swift
//  GrammatixV2
//
//  [CONTROL BETA] — UNE INVITE TAILLÉE POUR UN GESTE D'UNE SECONDE.
//
//  MILLE TOKENS POUR TRADUIRE CINQ MOTS (2026-08-09). Le journal du jour est
//  sans appel : « Un mot enfin sur une erreur », vingt-sept caractères, a coûté
//  1012 tokens d'invite et six secondes. Contrôle passait par
//  `CombinedPromptBuilder`, qui est excellent — pour ce qu'il fait.
//
//  CE QU'IL FAIT, ET POURQUOI ÇA NE CONVIENT PAS ICI. Il construit l'appel
//  d'une CARTE : plusieurs sections en un seul aller-retour, chacune repérée
//  par un marqueur « [LABEL] », avec une liste de contrôle finale pour que le
//  modèle n'en oublie aucune, et des consignes de COHÉRENCE ENTRE SECTIONS —
//  « une seule règle de vouvoiement pour toute la carte », « deux cibles ne
//  doivent jamais se contredire ». La seule consigne de traduction fait quatre
//  cent cinquante mots.
//
//  Or Contrôle ne demande JAMAIS qu'une section. Il n'y a rien à séparer, donc
//  le protocole de marqueurs ne sert à rien ; rien à oublier, donc la liste de
//  contrôle ne sert à rien ; et aucune autre section avec laquelle s'accorder,
//  donc les trois quarts de la consigne de traduction ne servent à rien. On
//  payait ces mots deux fois : en tokens d'entrée, et en secondes d'attente
//  avant le premier mot.
//
//  CE QU'ON GARDE, PARCE QUE ÇA SE VOIT. Les règles d'orthographe de la langue
//  cible (accents, ¿ espagnol, capitales allemandes) : soixante tokens qui font
//  la différence entre « manana » et « mañana ». La mémoire de l'utilisateur,
//  quand elle s'applique. Le reste part.
//
//  ET ON N'ANALYSE PLUS LA RÉPONSE. Avec une seule section, la réponse EST le
//  résultat. Plus de marqueur à retrouver, donc plus de section « manquante »
//  parce que le modèle a écrit « [translation : spanish] » au lieu de
//  « [TRANSLATION:Spanish] », et plus d'appel repayé pour rien.
//

import Foundation

enum ControlPrompt {

    /// L'invite minimale pour une action, dans la langue du texte capturé.
    static func build(action: ControlAction, text: String, textLanguage: String,
                      appLanguage: String, memory: String) -> LLMPrompt {

        // ON INTERDIT LE PRÉAMBULE AVANT DE DEMANDER QUOI QUE CE SOIT. Le
        // résultat est collé À LA PLACE de la sélection : une phrase du genre
        // « Voici la traduction : » se retrouverait dans le document de
        // l'utilisateur. C'est la seule règle qui compte plus que la tâche
        // elle-même, donc elle est dans la consigne système, où le modèle la
        // relit à chaque tour.
        let system = """
        You transform text in place. Output ONLY the transformed text: \
        no preamble, no label, no quotation marks around it, no explanation, \
        no reasoning, no alternatives. Never add a sentence about what you did.
        """

        var parts: [String] = [instruction(for: action, text: text,
                                           textLanguage: textLanguage,
                                           appLanguage: appLanguage)]

        if let note = orthographyNote(for: action, textLanguage: textLanguage) {
            parts.append(note)
        }

        let trimmedMemory = memory.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedMemory.isEmpty {
            parts.append(trimmedMemory)
        }

        parts.append("Text:\n\(text)")
        return LLMPrompt(system: system, user: parts.joined(separator: "\n\n"))
    }

    // MARK: La consigne, une par tâche

    private static func instruction(for action: ControlAction, text: String,
                                    textLanguage: String, appLanguage: String) -> String {
        switch action.kind {
        case .translate:
            let target = action.language ?? "English"
            return """
            Translate the text into \(target). Translate the MEANING, never the \
            look-alike word. Mirror the source's form of address: if it uses a \
            familiar or a polite « you », keep that one; if its language has no \
            such distinction, use the polite form. Use no dashes: replace them \
            with a comma or a new sentence.
            """

        case .correct:
            return """
            Correct the spelling, grammar and punctuation of the text, in \
            \(textLanguage). Change nothing else: keep the wording, the register \
            and the length. If the text is already correct, return it unchanged.
            """

        case .rephrase:
            return """
            Rewrite the text in \(textLanguage), clearer and more natural, same \
            meaning and same language. Keep every piece of information and match \
            the medium of the original.
            """

        case .tone:
            return """
            Rewrite the text in \(ToneCatalog.instruction(for: action.resolvedTone)), \
            in \(textLanguage). Never translate it. Keep the meaning and every \
            piece of information; change only the tone, wording and style.
            """

        case .conjugate:
            // LE SEUL CAS QUI GARDE UN FORMAT, parce qu'il rend un tableau et
            // non une phrase. Les étiquettes restent nécessaires quand plusieurs
            // temps sont demandés ; `ServiceContainer` les retire quand il n'y
            // en a qu'un, ce qui est le cas d'usage courant.
            let tenses = action.tenseSelection(for: textLanguage).joined(separator: ", ")
            let isWord = !text.trimmingCharacters(in: .whitespacesAndNewlines)
                .contains { $0.isWhitespace }
            if isWord {
                return """
                Conjugate this verb (or its most likely infinitive) in \(textLanguage). \
                The tenses are given by UNIVERSAL names, map each to \(textLanguage)'s \
                equivalent: \(tenses). For EACH tense, in that order, write a line \
                "TENSE: <its natural name in \(textLanguage)>" then one line per person \
                (1sg, 2sg, 3sg, 1pl, 2pl, 3pl) containing ONLY the verb form. If \
                \(textLanguage) has no equivalent, write the TENSE line then \
                "(not used in \(textLanguage))".
                """
            }
            return """
            Rewrite the WHOLE sentence in \(textLanguage), conjugating its main verb \
            into each tense below. The tenses are given by UNIVERSAL names, map each \
            to \(textLanguage)'s equivalent: \(tenses). For EACH tense, in that order, \
            write a line "TENSE: <its natural name in \(textLanguage)>" then ONE line \
            with the full sentence in that tense. Do not list grammatical persons.
            """

        case .custom:
            let raw = (action.customPrompt ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let instruction = raw.isEmpty ? "Rewrite the text more clearly." : raw
            return """
            Apply this instruction to the text: \(instruction)
            Unless the instruction says otherwise, answer in \(textLanguage).
            """

        default:
            // Contrôle n'assigne que les cinq tâches ci-dessus (voir
            // `ControlMenuStore.actionTasks`). Ce cas ne devrait jamais être
            // atteint ; il rend une consigne valide plutôt qu'une chaîne vide,
            // qui produirait une réponse imprévisible collée dans un document.
            return "Rewrite the text more clearly, in \(textLanguage)."
        }
    }

    /// Les règles d'orthographe de la langue CONCERNÉE, et d'elle seule. Une
    /// traduction vise sa cible, tout le reste reste dans la langue du texte.
    /// La table est celle de `CombinedPromptBuilder` : une seconde copie
    /// divergerait au premier ajout.
    private static func orthographyNote(for action: ControlAction,
                                        textLanguage: String) -> String? {
        let language = action.kind == .translate ? (action.language ?? "English") : textLanguage
        return CombinedPromptBuilder.orthography[language]
    }

    // MARK: Le nettoyage de la réponse

    /// CE QUE LE MODÈLE AJOUTE MALGRÉ L'INTERDICTION. Les guillemets qui
    /// enveloppent toute la réponse et le « Translation: » d'ouverture sont les
    /// deux habitudes les plus tenaces, et les deux se retrouveraient collées
    /// dans le document de l'utilisateur. On les retire ici plutôt que de
    /// durcir l'invite, qui est déjà explicite : c'est moins de tokens à chaque
    /// appel pour un résultat plus sûr.
    static func clean(_ raw: String) -> String {
        var out = raw.trimmingCharacters(in: .whitespacesAndNewlines)

        // Un préfixe d'annonce, seulement s'il tient sur la PREMIÈRE ligne et
        // qu'il reste du texte derrière : un deux-points en milieu de phrase ne
        // doit rien déclencher.
        if let newline = out.firstIndex(of: "\n") {
            let first = String(out[out.startIndex..<newline])
            if first.count <= 40, first.hasSuffix(":"),
               !first.uppercased().hasPrefix("TENSE:") {
                out = String(out[out.index(after: newline)...])
                    .trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }

        // Des guillemets qui enveloppent TOUT, jamais ceux qui appartiennent au
        // texte : on n'enlève la paire que si elle ouvre et ferme la réponse.
        let pairs: [(Character, Character)] = [("\"", "\""), ("«", "»"), ("“", "”"), ("'", "'")]
        for (open, close) in pairs where out.count > 2 {
            if out.first == open, out.last == close {
                out = String(out.dropFirst().dropLast())
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                break
            }
        }
        return out
    }
}
