//
//  LookupStatsStore.swift
//  Grammatix
//
//  A USAGE counter — how many words and sentences the user has looked up (i.e.
//  selected and triggered a card on), per language. Deliberately INDEPENDENT of
//  the learning system: it counts every trigger even when grammar learning is off
//  or paused, so it rewards plain usage (corrections, lookups) as well as learning.
//
//  A single selected token (no inner whitespace) counts as a WORD (a vocabulary
//  lookup); anything longer counts as a SENTENCE (a correction/translation).
//

import Foundation
import Combine

@MainActor
final class LookupStatsStore: ObservableObject {

    @Published private(set) var words: [String: Int] = [:]      // language → count
    @Published private(set) var sentences: [String: Int] = [:]  // language → count

    private let defaults = UserDefaults.standard
    private let wordsKey = "lookupWords"
    private let sentencesKey = "lookupSentences"

    init() { load() }

    /// Record one lookup. `language` is the detected language (English name); nil
    /// or empty falls into an "Other" bucket so nothing is lost.
    func record(text: String, language: String?) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        let lang = (language?.isEmpty == false) ? language! : "Other"
        if t.contains(where: { $0.isWhitespace }) {
            sentences[lang, default: 0] += 1
        } else {
            words[lang, default: 0] += 1
        }
        save()
    }

    var totalWords: Int { words.values.reduce(0, +) }
    var totalSentences: Int { sentences.values.reduce(0, +) }

    /// Word / sentence counts for a scope: nil = all languages (totals).
    func words(for language: String?) -> Int {
        guard let l = language else { return totalWords }
        return words[l] ?? 0
    }
    func sentences(for language: String?) -> Int {
        guard let l = language else { return totalSentences }
        return sentences[l] ?? 0
    }

    /// Languages that have at least one lookup (for the per-language breakdown).
    var languages: [String] {
        Array(Set(words.keys).union(sentences.keys)).filter { $0 != "Other" }.sorted()
    }

    // MARK: Persistence

    private func save() {
        defaults.set(words, forKey: wordsKey)
        defaults.set(sentences, forKey: sentencesKey)
    }
    private func load() {
        words = (defaults.dictionary(forKey: wordsKey) as? [String: Int]) ?? [:]
        sentences = (defaults.dictionary(forKey: sentencesKey) as? [String: Int]) ?? [:]
    }
}

// ─────────────────────────────────────────────────────────────────────────────
//  ProgressStore
//
//  Placé dans CE fichier et non dans le sien : Xcode n'indexe pas de façon
//  fiable un fichier ajouté pendant qu'il tourne, et un build qui échoue sur
//  « Cannot find … in scope » coûte plus cher que ce voisinage. Les deux
//  magasins comptent de l'usage, ils sont chez eux ensemble.
// ─────────────────────────────────────────────────────────────────────────────

/// Une journée de pratique. Les quatre compteurs sont indépendants : une carte
/// sans faute est une bonne journée, pas une journée vide.
struct ProgressDay: Codable, Equatable, Identifiable {
    /// « yyyy-MM-dd », en heure locale. C'est aussi la clé de tri.
    var day: String
    var cards: Int = 0
    var mistakes: Int = 0
    var translations: Int = 0
    var chatMessages: Int = 0
    /// Mots des textes VÉRIFIÉS ce jour-là (dénominateur de la précision).
    var words: Int = 0

    var id: String { day }
    var xp: Int { ProgressStore.xp(cards: cards, mistakes: mistakes,
                                   translations: translations, chatMessages: chatMessages) }

    init(day: String) { self.day = day }

    // Décodage tolérant : `words` est né le 2026-08-08, les jours persistés
    // avant lui n'ont pas la clé et doivent décoder à zéro, pas échouer.
    private enum CodingKeys: String, CodingKey { case day, cards, mistakes, translations, chatMessages, words }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        day = try c.decode(String.self, forKey: .day)
        cards = try c.decodeIfPresent(Int.self, forKey: .cards) ?? 0
        mistakes = try c.decodeIfPresent(Int.self, forKey: .mistakes) ?? 0
        translations = try c.decodeIfPresent(Int.self, forKey: .translations) ?? 0
        chatMessages = try c.decodeIfPresent(Int.self, forKey: .chatMessages) ?? 0
        words = try c.decodeIfPresent(Int.self, forKey: .words) ?? 0
    }
}

@MainActor
final class ProgressStore: ObservableObject {

    /// Par jour, du plus ancien au plus récent.
    @Published private(set) var days: [ProgressDay] = []
    /// Par langue : cartes, fautes, traductions.
    @Published private(set) var cardsByLanguage: [String: Int] = [:]
    @Published private(set) var mistakesByLanguage: [String: Int] = [:]
    @Published private(set) var translationsByLanguage: [String: Int] = [:]
    @Published private(set) var chatMessages: Int = 0
    /// Cartes VÉRIFIÉES (une section Correction ou Règles a produit un
    /// résultat) et, parmi elles, celles rendues sans aucune faute. Le rapport
    /// des deux donne le « % de textes sans faute » du Profil — la seule
    /// statistique de la page qui doive MONTER. On ne compte que les cartes
    /// vérifiées : une carte de pure traduction ne prouve rien sur la qualité
    /// du texte de départ. (2026-08-08)
    @Published private(set) var checkedCardsByLanguage: [String: Int] = [:]
    @Published private(set) var cleanCardsByLanguage: [String: Int] = [:]
    /// Par langue : catégorie de faute (rawValue d'`ErrorCategory`) → nombre.
    /// C'est ce qui alimente le « top des fautes récurrentes » du Profil : la
    /// statistique la plus actionnable de la page, celle qui dit QUOI réviser.
    @Published private(set) var errorCategoriesByLanguage: [String: [String: Int]] = [:]
    /// Mots des textes VÉRIFIÉS, par langue. C'est le dénominateur de la
    /// PRÉCISION (« 96,4 % des mots corrects ») : une carte n'est pas une
    /// unité de mesure — un texte de 6 mots et un de 200 ne se comparent pas,
    /// le mot si. Seuls les textes vérifiés comptent, sinon les cartes de
    /// pure traduction gonfleraient la précision.
    @Published private(set) var wordsByLanguage: [String: Int] = [:]

    private let defaults = UserDefaults.standard
    private let daysKey = "progressDays"
    private let cardsKey = "progressCardsByLanguage"
    private let mistakesKey = "progressMistakesByLanguage"
    private let translationsKey = "progressTranslationsByLanguage"
    private let chatKey = "progressChatMessages"
    private let checkedKey = "progressCheckedCardsByLanguage"
    private let cleanKey = "progressCleanCardsByLanguage"
    private let errorCatsKey = "progressErrorCategoriesByLanguage"
    private let wordsKey = "progressWordsByLanguage"
    private let backfillFlagKey = "progressBackfilledFromHistory.v1"

    /// Un an d'historique quotidien. Au-delà, la courbe n'apprend plus rien et
    /// le fichier de préférences enfle pour rien.
    private let maxDays = 366

    init() { load() }

    // MARK: - L'ÉCRITURE, EN UN SEUL POINT

    /// Enregistre le résultat COMPLET d'une carte, au moment où elle se ferme.
    ///
    /// Un seul appel, avec des faits déjà comptés par l'appelant, plutôt que
    /// quatre appels dispersés : c'est ce qui garantit qu'une carte compte pour
    /// exactement une carte, même si elle a été rouverte, redimensionnée ou
    /// relancée entre-temps.
    func recordCard(language: String?,
                    mistakes: Int,
                    translations: Int,
                    chatMessages: Int,
                    checked: Bool,
                    errorCategories: [String],
                    words: Int) {
        let lang = (language?.isEmpty == false) ? language! : "Other"
        let key = Self.dayKey(Date())

        // Chercher la clé dans TOUT le tableau, pas seulement en dernière
        // position : un changement de fuseau horaire (ou d'horloge) peut
        // intercaler un jour antérieur, et un doublon de clé persisté ferait
        // crasher `recentDays` à chaque ouverture du Profil.
        var day: ProgressDay
        if let index = days.firstIndex(where: { $0.day == key }) {
            day = days.remove(at: index)
        } else {
            day = ProgressDay(day: key)
        }
        day.cards += 1
        day.mistakes += max(0, mistakes)
        day.translations += max(0, translations)
        day.chatMessages += max(0, chatMessages)
        if checked { day.words += max(0, words) }
        days.append(day)
        if days.count > maxDays { days.removeFirst(days.count - maxDays) }

        cardsByLanguage[lang, default: 0] += 1
        if mistakes > 0 { mistakesByLanguage[lang, default: 0] += mistakes }
        if translations > 0 { translationsByLanguage[lang, default: 0] += translations }
        self.chatMessages += max(0, chatMessages)
        if checked {
            checkedCardsByLanguage[lang, default: 0] += 1
            if mistakes == 0 { cleanCardsByLanguage[lang, default: 0] += 1 }
            wordsByLanguage[lang, default: 0] += max(0, words)
        }
        for category in errorCategories {
            errorCategoriesByLanguage[lang, default: [:]][category, default: 0] += 1
        }

        save()
    }

    /// RECONSTRUCTION DEPUIS L'HISTORIQUE (2026-08-08, une seule fois).
    ///
    /// Les statistiques fines — % sans faute, top des fautes, mots vérifiés —
    /// sont nées après des semaines d'usage : les compter « à partir de
    /// maintenant » laissait une page de « … » alors que l'Historique contient
    /// déjà tout (textes, sections Règles, langues). Ce chemin les recalcule
    /// d'un coup depuis les entrées conservées, puis pose un drapeau pour ne
    /// jamais recompter. Les compteurs fins sont d'abord REMIS À ZÉRO : les
    /// quelques cartes enregistrées entre la naissance de ces compteurs et
    /// cette reconstruction sont aussi dans l'Historique, et les garder les
    /// compterait deux fois.
    func backfillFromHistory(_ entries: [HistoryEntry]) {
        guard !defaults.bool(forKey: backfillFlagKey) else { return }
        defaults.set(true, forKey: backfillFlagKey)

        checkedCardsByLanguage = [:]
        cleanCardsByLanguage = [:]
        errorCategoriesByLanguage = [:]
        wordsByLanguage = [:]

        for entry in entries {
            let lang = (entry.sourceLanguage?.isEmpty == false) ? entry.sourceLanguage! : "Other"
            let checked = entry.sections.contains { $0.task == .correct || $0.task == .rules }
            guard checked else { continue }
            let rules = entry.sections.filter { $0.task == .rules }
            let mistakes = rules.reduce(0) { $0 + Self.mistakeCount(inRules: $1.content) }
            checkedCardsByLanguage[lang, default: 0] += 1
            if mistakes == 0 { cleanCardsByLanguage[lang, default: 0] += 1 }
            for category in rules.flatMap({ Self.errorCategories(inRules: $0.content) }) {
                errorCategoriesByLanguage[lang, default: [:]][category, default: 0] += 1
            }
            wordsByLanguage[lang, default: 0] += Self.wordCount(entry.sourceText)
        }
        save()
    }

    // MARK: - CE QUI SE DÉDUIT

    /// LE BARÈME. Une carte vaut plus qu'une traduction, et une faute signalée
    /// vaut plus qu'une carte sans faute : c'est en se voyant corriger qu'on
    /// apprend, donc l'expérience récompense l'usage ET l'erreur, jamais la
    /// perfection. Un utilisateur qui n'écrit jamais de faute ne doit pas se
    /// retrouver bloqué au niveau 1.
    ///
    /// LES TRADUCTIONS NE VALENT PLUS QUE 1 XP (2026-08-08). À 3 XP, une seule
    /// carte avec quatre langues cochées rapportait 12 XP de traductions sans
    /// aucun effort supplémentaire — c'est ce qui faisait monter les niveaux
    /// beaucoup trop vite (journal du 8 août : niveau 7 en deux jours).
    static func xp(cards: Int, mistakes: Int, translations: Int, chatMessages: Int) -> Int {
        cards * 10 + mistakes * 5 + translations * 1 + chatMessages * 2
    }

    var totalCards: Int { days.reduce(0) { $0 + $1.cards } }
    var totalMistakes: Int { days.reduce(0) { $0 + $1.mistakes } }
    var totalTranslations: Int { days.reduce(0) { $0 + $1.translations } }
    var totalXP: Int { days.reduce(0) { $0 + $1.xp } }

    /// Niveau, expérience acquise DANS ce niveau, et palier à franchir.
    ///
    /// COURBE « PRESTIGE » (2026-08-08, demande explicite) : l'ancienne
    /// progression (100 puis +50 par niveau) était presque linéaire et se
    /// gravissait bien trop vite. Ici, les premiers niveaux tombent vite
    /// (100, 135, 182 XP…), puis chaque palier coûte 35 % de plus que le
    /// précédent : niveau 10 ≈ 1 000 XP le palier, niveau 15 ≈ 4 500. Comme
    /// dans un Call of Duty, le début récompense, la suite se mérite — et le
    /// réseau de neurones, indexé sur le niveau, grandit au même rythme lent.
    static func levelProgress(forXP xp: Int) -> (level: Int, intoLevel: Int, span: Int) {
        var level = 1
        var need = 100.0
        var acc = 0
        while xp >= acc + Int(need.rounded()) {
            acc += Int(need.rounded())
            level += 1
            need *= 1.35
        }
        return (level, xp - acc, Int(need.rounded()))
    }

    /// Jours consécutifs de pratique, en remontant depuis aujourd'hui. Une
    /// journée sautée casse la série ; la journée EN COURS ne la casse pas tant
    /// qu'elle n'est pas finie.
    var streak: Int {
        guard !days.isEmpty else { return 0 }
        let calendar = Calendar.current
        var cursor = Date()
        // Si rien n'a été fait aujourd'hui, la série se lit depuis hier : la
        // journée n'est pas terminée, on ne la compte pas comme manquée.
        if days.last?.day != Self.dayKey(cursor) {
            guard let yesterday = calendar.date(byAdding: .day, value: -1, to: cursor) else { return 0 }
            cursor = yesterday
        }
        var count = 0
        let known = Set(days.filter { $0.cards > 0 }.map(\.day))
        while known.contains(Self.dayKey(cursor)) {
            count += 1
            guard let previous = calendar.date(byAdding: .day, value: -1, to: cursor) else { break }
            cursor = previous
        }
        return count
    }

    /// Les `count` derniers jours, trous compris (un jour sans rien vaut zéro,
    /// il ne doit pas être absent de la courbe sous peine de la déformer).
    func recentDays(_ count: Int) -> [ProgressDay] {
        let calendar = Calendar.current
        // `uniquingKeysWith` par défense : des doublons de jour persistés par
        // une ancienne version feraient un fatalError avec `uniqueKeysWithValues`.
        let byKey = Dictionary(days.map { ($0.day, $0) },
                               uniquingKeysWith: Self.merged(_:_:))
        return (0..<count).reversed().compactMap { offset in
            guard let date = calendar.date(byAdding: .day, value: -offset, to: Date()) else { return nil }
            let key = Self.dayKey(date)
            return byKey[key] ?? ProgressDay(day: key)
        }
    }

    /// Langues rencontrées, de la plus travaillée à la moins travaillée.
    var languages: [String] {
        Set(cardsByLanguage.keys)
            .union(mistakesByLanguage.keys)
            .filter { $0 != "Other" }
            .sorted { (cardsByLanguage[$0] ?? 0) > (cardsByLanguage[$1] ?? 0) }
    }

    /// Fautes par carte pour une langue. C'est LA statistique qui doit baisser,
    /// et la seule qui soit comparable d'une langue à l'autre : un total brut
    /// dit surtout combien on a écrit.
    func mistakesPerCard(_ language: String) -> Double {
        let cards = cardsByLanguage[language] ?? 0
        guard cards > 0 else { return 0 }
        return Double(mistakesByLanguage[language] ?? 0) / Double(cards)
    }

    /// Part des textes vérifiés rendus SANS AUCUNE faute (0…1). Nil tant que
    /// rien n'a été vérifié : afficher « 0 % » avant la première carte serait
    /// un mensonge décourageant.
    var cleanRate: Double? {
        let checked = checkedCardsByLanguage.values.reduce(0, +)
        guard checked > 0 else { return nil }
        return Double(cleanCardsByLanguage.values.reduce(0, +)) / Double(checked)
    }

    func cleanRate(_ language: String) -> Double? {
        let checked = checkedCardsByLanguage[language] ?? 0
        guard checked > 0 else { return nil }
        return Double(cleanCardsByLanguage[language] ?? 0) / Double(checked)
    }

    var totalWords: Int { wordsByLanguage.values.reduce(0, +) }

    /// PRÉCISION : part des mots rendus sans faute (0…100). L'indicateur
    /// central du Profil — le « accuracy » de Grammarly : fautes rapportées au
    /// nombre de mots, présenté en positif. Nil tant qu'aucun mot n'a été
    /// vérifié.
    var precisionPercent: Double? {
        let words = totalWords
        guard words > 0 else { return nil }
        let mistakes = Double(mistakesByLanguage.values.reduce(0, +))
        return max(0, 100 * (1 - mistakes / Double(words)))
    }

    func precisionPercent(_ language: String) -> Double? {
        let words = wordsByLanguage[language] ?? 0
        guard words > 0 else { return nil }
        let mistakes = Double(mistakesByLanguage[language] ?? 0)
        return max(0, 100 * (1 - mistakes / Double(words)))
    }

    /// Les catégories de fautes les plus fréquentes d'une langue, fusionnées
    /// sur le vocabulaire fermé d'`ErrorCategory` (une clé inconnue tombe dans
    /// `.other` plutôt que d'être perdue). Tri stable : par nombre décroissant,
    /// puis par nom, pour que deux ouvertures du Profil montrent le même ordre.
    func topErrorCategories(_ language: String, limit: Int = 3) -> [(category: ErrorCategory, count: Int)] {
        var merged: [ErrorCategory: Int] = [:]
        for (key, count) in errorCategoriesByLanguage[language] ?? [:] where count > 0 {
            let cat = ErrorCategory(rawValue: key)
                ?? ErrorCategory.allCases.first { $0.rawValue.lowercased() == key.lowercased() }
                ?? .other
            merged[cat, default: 0] += count
        }
        return merged
            .sorted { $0.value != $1.value ? $0.value > $1.value : $0.key.rawValue < $1.key.rawValue }
            .prefix(limit)
            .map { (category: $0.key, count: $0.value) }
    }

    // MARK: - Lecture des sections Règles (partagée)
    //
    // Utilisée par l'enregistrement des cartes (FloatingPanelController), la
    // reconstruction depuis l'Historique et la tendance du Profil : UNE seule
    // définition de « comment on compte une faute », pas trois.

    /// Compte les fautes réellement signalées dans une section Règles. Le
    /// format est imposé par le prompt : un bloc par faute, commençant par une
    /// ligne « WRONG: ». Une section vide ou un « aucune faute » donne zéro.
    static func mistakeCount(inRules content: String) -> Int {
        content.split(separator: "\n").reduce(0) { total, line in
            line.trimmingCharacters(in: .whitespaces).uppercased().hasPrefix("WRONG:") ? total + 1 : total
        }
    }

    /// Extrait la catégorie de CHAQUE bloc de faute d'une section Règles.
    /// La résolution passe par `ErrorCategory.resolve`, qui fait mieux qu'un
    /// simple parsing du CAT : les motifs structurels fiables (accent seul,
    /// apostrophe seule, -er/-é) corrigent un CAT mal étiqueté par le modèle,
    /// et une valeur inconnue retombe sur l'heuristique de mots-clés.
    static func errorCategories(inRules content: String) -> [String] {
        var results: [String] = []
        var wrong = "", fix = "", type = "", code = ""
        func flush() {
            guard !wrong.isEmpty else { return }
            let cat = ErrorCategory.resolve(code: code, type: type, wrong: wrong, fix: fix)
            results.append(cat.rawValue)
            wrong = ""; fix = ""; type = ""; code = ""
        }
        for rawLine in content.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            let upper = line.uppercased()
            if upper.hasPrefix("WRONG:") {
                flush()   // un nouveau bloc commence, le précédent est complet
                wrong = String(line.dropFirst(6)).trimmingCharacters(in: .whitespaces)
            } else if upper.hasPrefix("FIX:") {
                fix = String(line.dropFirst(4)).trimmingCharacters(in: .whitespaces)
            } else if upper.hasPrefix("TYPE:") {
                type = String(line.dropFirst(5)).trimmingCharacters(in: .whitespaces)
            } else if upper.hasPrefix("CAT:") {
                code = String(line.dropFirst(4)).trimmingCharacters(in: .whitespaces)
            }
        }
        flush()
        return results
    }

    /// Nombre de mots d'un texte, au sens le plus simple : les suites de
    /// caractères séparées par du blanc. Même définition partout, sinon la
    /// précision reconstruite et la précision courante divergeraient.
    static func wordCount(_ text: String) -> Int {
        text.split(whereSeparator: { $0.isWhitespace }).count
    }

    // MARK: - Persistance

    static func dayKey(_ date: Date) -> String {
        let calendar = Calendar.current
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    private func save() {
        if let data = try? JSONEncoder().encode(days) { defaults.set(data, forKey: daysKey) }
        defaults.set(cardsByLanguage, forKey: cardsKey)
        defaults.set(mistakesByLanguage, forKey: mistakesKey)
        defaults.set(translationsByLanguage, forKey: translationsKey)
        defaults.set(chatMessages, forKey: chatKey)
        defaults.set(checkedCardsByLanguage, forKey: checkedKey)
        defaults.set(cleanCardsByLanguage, forKey: cleanKey)
        defaults.set(errorCategoriesByLanguage, forKey: errorCatsKey)
        defaults.set(wordsByLanguage, forKey: wordsKey)
    }

    /// Fusionne deux entrées du même jour (défense contre des doublons
    /// persistés par une version antérieure au correctif de `recordCard`).
    private static func merged(_ a: ProgressDay, _ b: ProgressDay) -> ProgressDay {
        var out = a
        out.cards += b.cards
        out.mistakes += b.mistakes
        out.translations += b.translations
        out.chatMessages += b.chatMessages
        out.words += b.words
        return out
    }

    private func load() {
        if let data = defaults.data(forKey: daysKey),
           let decoded = try? JSONDecoder().decode([ProgressDay].self, from: data) {
            // Répare au passage les doublons de jour laissés par une ancienne
            // version : ils sont fusionnés une fois pour toutes ici.
            let healed = Dictionary(decoded.map { ($0.day, $0) },
                                    uniquingKeysWith: Self.merged(_:_:))
            days = healed.values.sorted { $0.day < $1.day }
        }
        cardsByLanguage = (defaults.dictionary(forKey: cardsKey) as? [String: Int]) ?? [:]
        mistakesByLanguage = (defaults.dictionary(forKey: mistakesKey) as? [String: Int]) ?? [:]
        translationsByLanguage = (defaults.dictionary(forKey: translationsKey) as? [String: Int]) ?? [:]
        chatMessages = defaults.integer(forKey: chatKey)
        checkedCardsByLanguage = (defaults.dictionary(forKey: checkedKey) as? [String: Int]) ?? [:]
        cleanCardsByLanguage = (defaults.dictionary(forKey: cleanKey) as? [String: Int]) ?? [:]
        errorCategoriesByLanguage = (defaults.dictionary(forKey: errorCatsKey) as? [String: [String: Int]]) ?? [:]
        wordsByLanguage = (defaults.dictionary(forKey: wordsKey) as? [String: Int]) ?? [:]
    }
}
