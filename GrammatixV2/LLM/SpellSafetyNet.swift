//
//  SpellSafetyNet.swift
//  Grammatix
//
//  LE PLANCHER DU PRODUIT.
//
//  Le b.a.-ba de Grammatix, c'est la correction. Un mot qui n'existe pas dans la
//  langue ne doit JAMAIS survivre à une correction, et l'application ne doit
//  JAMAIS écrire « aucune faute » sur un texte qui en contient un. Le modèle,
//  lui, se trompe : il lui arrive de rendre le texte inchangé et d'annoncer
//  qu'il est propre. C'est le pire résultat possible, pire que ne rien dire,
//  parce qu'il est faux ET affirmatif.
//
//  Ce filet ne demande rien au modèle. Il interroge le dictionnaire système de
//  macOS (NSSpellChecker), celui-là même qui souligne en rouge dans TextEdit et
//  dans Mail. Zéro token, zéro réseau, quelques millisecondes, et il connaît
//  toutes les langues que l'utilisateur a installées.
//
//  CE QU'IL FAIT, ET RIEN D'AUTRE
//  Il ne juge pas la grammaire. Il ne juge pas l'usage. « Grâce au retard du
//  train » lui paraîtra parfait, et c'est normal : chaque mot existe. Il tient
//  une seule promesse, mais il la tient toujours : un mot inconnu du
//  dictionnaire ne passe pas.
//
//  POURQUOI IL EST PRUDENT
//  Un correcteur qui souligne du texte correct détruit la confiance encore plus
//  vite qu'un correcteur qui laisse passer. Donc le filet s'abstient dès qu'il y
//  a le moindre doute : noms propres, sigles, adresses, mots présents dans une
//  AUTRE langue de l'utilisateur, corrections trop lointaines. Voir
//  `suppressionReason`.
//

import Foundation
import AppKit

enum SpellSafetyNet {

    /// Un mot que le dictionnaire système ne connaît pas, avec la correction
    /// qu'il propose (nil quand il n'a rien de crédible à proposer).
    struct Miss {
        let word: String
        let suggestion: String?
    }

    // MARK: - API

    /// Les mots de `text` que le dictionnaire de `languageName` ne connaît pas.
    ///
    /// Retourne un tableau vide quand la langue n'a pas de dictionnaire installé :
    /// pas de dictionnaire, pas d'avis. Mieux vaut se taire que deviner.
    ///
    /// `alsoValidIn` : les AUTRES langues que cet utilisateur écrit vraiment.
    ///
    /// Ce paramètre remplace un ancien réflexe qui a coûté cher : le filet se
    /// taisait dès qu'un mot existait dans l'une des QUATORZE langues proposées par
    /// l'application. Autrement dit, il suffisait qu'un dictionnaire lointain,
    /// jamais ouvert par l'utilisateur, connaisse la chaîne pour qu'une faute
    /// française passe. C'est exactement ce qui est arrivé à « bijous » le 6 août,
    /// et l'auto-contrôle du lancement l'a attrapé. Une langue que l'utilisateur
    /// n'écrit pas n'a pas voix au chapitre.
    static func misses(in text: String, languageName: String,
                       alsoValidIn: [String] = []) -> [Miss] {
        analyse(in: text, languageName: languageName, alsoValidIn: alsoValidIn).misses
    }

    /// La même chose, mais en disant aussi ce qui a été TU, et pourquoi. Un filet
    /// qui se tait sans raison lisible est un filet qu'on ne peut pas réparer.
    static func analyse(in text: String, languageName: String, alsoValidIn: [String] = [])
        -> (misses: [Miss], suppressed: [(word: String, reason: String)]) {
        guard !text.isEmpty else { return ([], []) }
        guard let tag = spellTag(forName: languageName) else {
            return ([], [(languageName, "aucun dictionnaire installé")])
        }

        let checker = NSSpellChecker.shared
        let ns = text as NSString
        var out: [Miss] = []
        var suppressed: [(word: String, reason: String)] = []
        var seen = Set<String>()
        var cursor = 0

        while cursor < ns.length {
            let range = checker.checkSpelling(of: text, startingAt: cursor, language: tag,
                                              wrap: false, inSpellDocumentWithTag: 0,
                                              wordCount: nil)
            guard range.location != NSNotFound, range.length > 0 else { break }
            cursor = range.location + range.length

            let word = ns.substring(with: range)
            let key = word.lowercased()
            guard !seen.contains(key) else { continue }
            seen.insert(key)

            if let reason = suppressionReason(word, in: text, at: range,
                                              languageName: languageName,
                                              alsoValidIn: alsoValidIn) {
                suppressed.append((word, reason))
                continue
            }

            let guesses = checker.guesses(forWordRange: range, in: text, language: tag,
                                          inSpellDocumentWithTag: 0) ?? []
            out.append(Miss(word: word, suggestion: bestGuess(for: word, among: guesses)))
        }
        return (out, suppressed)
    }

    /// Applique au texte les corrections dont le dictionnaire est sûr, et rend le
    /// texte réparé avec la liste de ce qui a été changé.
    ///
    /// Ne remplace que des mots entiers, et seulement quand une suggestion existe.
    /// Un mot inconnu SANS suggestion crédible est laissé tel quel : on le
    /// signalera à l'utilisateur, on ne le réécrira pas au hasard.
    static func repair(_ text: String, languageName: String,
                       alsoValidIn: [String] = []) -> (text: String, applied: [Miss]) {
        var result = text
        var applied: [Miss] = []
        for miss in misses(in: text, languageName: languageName, alsoValidIn: alsoValidIn) {
            guard let fix = miss.suggestion else { continue }
            guard let replaced = replacingWholeWord(miss.word, with: fix, in: result) else { continue }
            result = replaced
            applied.append(miss)
        }
        return (result, applied)
    }

    // MARK: - Prudence

    /// La raison de se taire, ou nil quand il n'y en a aucune. Chaque cas ici est
    /// un faux positif observé ou évident, et chacun coûterait plus cher qu'une
    /// faute laissée passer. La raison est rendue en clair pour que l'auto-contrôle
    /// puisse dire POURQUOI un mot n'a pas été signalé.
    private static func suppressionReason(_ word: String, in text: String, at range: NSRange,
                                          languageName: String,
                                          alsoValidIn: [String]) -> String? {
        // Trop court pour être jugé : initiales, unités, abréviations.
        if word.count < 3 { return "moins de 3 lettres" }

        // Chiffres, adresses, identifiants, code : ce n'est pas de la prose.
        if word.contains(where: { $0.isNumber }) { return "contient un chiffre" }
        if word.contains("@") || word.contains("/") || word.contains("_")
            || word.contains("\\") { return "ressemble à une adresse ou à du code" }

        // Sigle tout en majuscules : SNCF, CNRS, PDF.
        if word == word.uppercased() && word.count <= 6 { return "sigle en majuscules" }

        // Nom propre : majuscule alors qu'on n'est pas en début de phrase.
        // Le dictionnaire ne connaît pas « Grammatix », et il a raison.
        if let first = word.first, first.isUppercase, !isSentenceStart(text, at: range) {
            return "majuscule en milieu de phrase, probablement un nom propre"
        }

        // Le mot existe dans une autre langue QUE CET UTILISATEUR ÉCRIT : citation,
        // terme technique, nom de produit. Ce n'est pas à nous d'arbitrer.
        // La liste vient des préférences, plus des quatorze langues de l'app.
        for other in alsoValidIn where other != languageName {
            if CombinedPromptBuilder.isValidSpelling(word, languageName: other) {
                return "mot valide en \(other), une des langues de l'utilisateur"
            }
        }
        return nil
    }

    /// Le mot commence-t-il une phrase ? On regarde le premier caractère non
    /// blanc qui précède : rien, ou une ponctuation forte, ou un guillemet.
    private static func isSentenceStart(_ text: String, at range: NSRange) -> Bool {
        let ns = text as NSString
        var i = range.location - 1
        while i >= 0 {
            let c = Character(ns.substring(with: NSRange(location: i, length: 1)))
            if c.isWhitespace { i -= 1; continue }
            return ".!?:«\"'…\n".contains(c)
        }
        return true   // début du texte
    }

    /// La meilleure suggestion, à condition qu'elle soit VRAIMENT proche.
    ///
    /// Le dictionnaire propose parfois un mot sans rapport quand il ne reconnaît
    /// rien. Une distance d'édition de 2 au maximum, ou de 3 pour les mots longs,
    /// garde les vraies fautes et jette les inventions.
    private static func bestGuess(for word: String, among guesses: [String]) -> String? {
        let budget = word.count >= 9 ? 3 : 2
        let lower = word.lowercased()
        let scored = guesses
            .map { ($0, CombinedPromptBuilder.editDistance(lower, $0.lowercased())) }
            .filter { $0.1 <= budget && $0.0.lowercased() != lower }
            .sorted { $0.1 < $1.1 }
        return scored.first?.0
    }

    // MARK: - Outils

    /// Remplace `word` par `fix` uniquement s'il apparaît comme mot entier.
    /// Retourne nil quand rien n'a bougé, pour que l'appelant le sache.
    private static func replacingWholeWord(_ word: String, with fix: String,
                                           in text: String) -> String? {
        var result = text
        var searchStart = result.startIndex
        var changed = false
        while let r = result.range(of: word, options: [], range: searchStart..<result.endIndex) {
            let beforeOK = r.lowerBound == result.startIndex
                || !result[result.index(before: r.lowerBound)].isLetter
            let afterOK = r.upperBound == result.endIndex
                || !result[r.upperBound].isLetter
            if beforeOK && afterOK {
                // Mesurer AVANT la mutation : réutiliser `r.lowerBound` après
                // `replaceSubrange` s'appuyait sur des indices techniquement
                // invalidés par la mutation de la String.
                let offsetBefore = result.distance(from: result.startIndex, to: r.lowerBound)
                result.replaceSubrange(r, with: fix)
                changed = true
                searchStart = result.index(result.startIndex,
                                           offsetBy: offsetBefore + fix.count)
            } else {
                searchStart = r.upperBound
            }
            if searchStart >= result.endIndex { break }
        }
        return changed ? result : nil
    }

    private static func spellTag(forName name: String) -> String? {
        let codes = ["english": "en", "french": "fr", "spanish": "es", "portuguese": "pt",
                     "german": "de", "italian": "it", "dutch": "nl", "russian": "ru"]
        guard let code = codes[name.lowercased()] else { return nil }
        return NSSpellChecker.shared.availableLanguages.first {
            $0 == code || $0.hasPrefix(code + "_") || $0.hasPrefix(code + "-")
        }
    }

    // MARK: - Auto-contrôle

    /// (texte, langue, mots qu'on DOIT signaler, mots qu'on ne doit PAS signaler)
    private static let checkCases: [(text: String, language: String,
                                     mustFlag: [String], mustIgnore: [String])] = [
        ("Elle a rangé ses bijous dans le tiroir.", "French", ["bijous"], []),
        ("Il éteind la lumière avant de sortir.", "French", ["éteind"], []),
        ("Nous commencons la réunion à neuf heures.", "French", ["commencons"], []),
        // Rien à signaler : tout existe, même si la grammaire boite.
        ("Grâce au retard du train, j'ai raté mon rendez-vous.", "French", [], []),
        ("Les deux heures que le film a durées m'ont paru interminables.", "French", [], []),
        // Prudence : nom propre, sigle, adresse.
        ("J'ai installé Grammatix hier soir.", "French", [], ["Grammatix"]),
        ("Le train SNCF est parti à l'heure.", "French", [], ["SNCF"]),
        ("She put her jewelry in the top drawer.", "English", [], []),
    ]

    /// Une ligne par cas raté (vide = tout passe).
    ///
    /// Un échec dit POURQUOI. « bijous aurait dû être signalé » n'apprend rien :
    /// le mot a-t-il été jugé propre par le dictionnaire, ou signalé puis étouffé
    /// par une règle de prudence ? Les deux causes se réparent à des endroits
    /// opposés du fichier, donc l'auto-contrôle nomme la bonne.
    static func selfCheckFailures() -> [String] {
        var out: [String] = []
        for c in checkCases {
            let (raised, muted) = analyse(in: c.text, languageName: c.language)
            let found = Set(raised.map { $0.word })
            for w in c.mustFlag where !found.contains(w) {
                let why = muted.first { $0.word == w }.map { "étouffé : \($0.reason)" }
                    ?? "le dictionnaire \(c.language) ne le signale pas"
                out.append("« \(w) » aurait dû être signalé dans « \(c.text) » (\(why))")
            }
            for w in c.mustIgnore where found.contains(w) {
                out.append("« \(w) » n'aurait PAS dû être signalé dans « \(c.text) »")
            }
            if c.mustFlag.isEmpty && c.mustIgnore.isEmpty && !found.isEmpty {
                out.append("rien n'aurait dû être signalé dans « \(c.text) », or \(found.sorted()) l'a été")
            }
        }
        return out
    }

    /// À appeler une fois au lancement. Un dictionnaire manquant sur la machine de
    /// l'utilisateur se voit ici, pas dans un rapport de bug.
    static func runSelfCheckLoggingFailures() {
        #if DEBUG
        let failures = selfCheckFailures()
        if failures.isEmpty {
            GrammatixLog.log("selfcheck", "SpellSafetyNet — all \(checkCases.count) case(s) pass")
        } else {
            for f in failures { GrammatixLog.error("SELF-CHECK FAILED: SpellSafetyNet — \(f)") }
        }
        #endif
    }
}
