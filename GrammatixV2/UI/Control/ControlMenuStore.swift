//
//  ControlMenuStore.swift
//  GrammatixV2
//
//  [CONTROL BETA] — LE MENU CIRCULAIRE, EN MODULE ISOLÉ (2026-08-08).
//
//  Fonction bêta, construite pour pouvoir être RETIRÉE proprement. Tout le
//  module vit dans le dossier UI/Control/ (store, vue radiale, contrôleur,
//  onglet de réglages), il persiste sous UNE seule clé UserDefaults à lui
//  (« controlMenu.settings.v1 »), et il ne touche le reste de l'app qu'en
//  trois points, tous marqués « [CONTROL BETA] » :
//
//    1. ServiceContainer — création du store/contrôleur + exécution d'une
//       action (capture de sélection puis panneau avec `widgetsOverride`).
//    2. ContentView — l'entrée « Control » dans le menu de sections.
//    3. C'est tout.
//
//  POUR TOUT ENLEVER : supprimer le dossier UI/Control/ et les lignes
//  marquées [CONTROL BETA]. Aucune migration, aucun résidu : la clé de
//  préférences orpheline est ignorée par le reste de l'app.
//

import SwiftUI
import AppKit
import Combine

// MARK: - Une action assignable à un bouton

/// UNE ACTION DE BOUTON EST UNE TÂCHE DE L'APP, PAS UN DOUBLON (2026-08-08).
///
/// La première version de la bêta portait son propre `ControlActionKind` à deux
/// cas, traduction et reformulation. C'était une liste parallèle à `LLMTask`,
/// donc une liste condamnée à diverger : chaque tâche ajoutée à l'app aurait
/// demandé une ligne ici, un titre ici, une icône ici. On tient désormais la
/// tâche elle-même, ce qui donne gratuitement les seize actions, leurs titres,
/// leurs sous-titres et leurs symboles SF, aujourd'hui et à chaque ajout futur.
///
/// LA CLÉ JSON RESTE « kind », ET CE N'EST PAS UN DÉTAIL : les rawValues de
/// `LLMTask` pour la traduction et la reformulation sont exactement celles de
/// l'ancienne énumération, donc les réglages déjà sur le disque se relisent
/// tels quels, sans migration ni perte des boutons déjà configurés.
struct ControlAction: Codable, Equatable, Hashable, Identifiable {
    var kind: LLMTask
    /// Cible de traduction (`.translate`), ou langue de travail des tâches qui
    /// en acceptent une (`.conjugate`, `.define`).
    var language: String? = nil

    // ACTION PERSONNALISÉE — les mêmes champs que sur une carte, pour que le
    // bouton produise exactement la même section. Ils ne servent qu'à `.custom`
    // et restent nil partout ailleurs.
    /// Le nom de la section produite, et le titre montré au centre de l'anneau
    /// au survol.
    var customName: String? = nil
    /// L'instruction envoyée au modèle avec le texte sélectionné.
    var customPrompt: String? = nil
    /// Résultat copiable et remplaçable (vrai par défaut) ou simple texte.
    var customCopyable: Bool? = nil

    /// LE TON demandé (`.tone`). nil = le premier du catalogue.
    var tone: String? = nil

    /// LES TEMPS PAR DÉFAUT (`.conjugate`), en noms UNIVERSELS. Ils servent aux
    /// langues pour lesquelles aucune règle n'a été écrite. nil = la sélection
    /// par défaut de l'app.
    var tenses: [String]? = nil

    /// UNE RÈGLE PAR LANGUE (`.conjugate`) : « en français, ces temps-là ; en
    /// anglais, ceux-là ». C'est ce qui rend un bouton unique utilisable sur
    /// plusieurs langues sans le reconfigurer — la langue est reconnue dans la
    /// sélection, et la règle qui lui correspond décide des temps.
    ///
    /// Le type vient de `Card.swift`, où il avait été écrit puis laissé sans
    /// emploi. On ne le duplique pas : deux structures identiques pour la même
    /// idée finissent toujours par diverger sur un détail d'encodage.
    var conjugations: [ConjugationSpec]? = nil

    /// COPIER LE RÉSULTAT DANS LE PRESSE-PAPIERS en plus de remplacer la
    /// sélection. Vaut pour TOUTES les actions, langues comprises : le bouton
    /// écrit déjà par-dessus le texte source, et l'on veut souvent garder les
    /// deux — l'original remplacé sur place, la traduction sous la main pour la
    /// coller ailleurs. nil = non.
    var copyToClipboard: Bool? = nil

    var id: String {
        switch kind {
        case .custom:
            return "custom:\(customName ?? "")"
        case .tone:
            return "tone:\(resolvedTone)"
        default:
            return language.map { "\(kind.rawValue):\($0)" } ?? kind.rawValue
        }
    }

    /// Cette action occupe-t-elle la MÊME entrée de catalogue qu'une autre ? La
    /// coche de la liste se pose là-dessus, pas sur `==` : une action
    /// personnalisée déjà nommée doit rester cochée face à l'entrée vierge du
    /// catalogue, sans quoi un bouton configuré paraîtrait vide.
    func matchesCatalogEntry(_ other: ControlAction) -> Bool {
        kind == other.kind && (kind == .custom || language == other.language)
    }

    /// A-t-elle de quoi travailler ? Une action personnalisée sans instruction
    /// ne produirait qu'une section vide. L'inspecteur le dit tout de suite,
    /// plutôt que de le laisser découvrir au moment du geste.
    var isComplete: Bool {
        guard kind == .custom else { return true }
        return !(customPrompt ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    func title(in app: String) -> String {
        switch kind {
        case .translate:
            return "\(UIText.t("Translate into", in: app)) \(UIText.language(language ?? "", in: app))"
        case .custom:
            let name = (customName ?? "").trimmingCharacters(in: .whitespaces)
            return name.isEmpty ? UIText.t("Custom", in: app) : name
        case .tone:
            // LE TON, PAS LE MOT « TON ». C'est ce qui est écrit au centre de
            // l'anneau au survol : trois boutons intitulés « Ton » ne se
            // distingueraient pas, alors que « Professionnel », « Concis » et
            // « Direct » se lisent d'un coup.
            return UIText.t(resolvedTone, in: app)
        default:
            return UIText.t(kind.title, in: app)
        }
    }

    /// L'icône du bouton est un DRAPEAU pour une traduction (immédiatement
    /// reconnaissable), un symbole SF sinon. On rend la langue et non l'emoji :
    /// `LanguageFlags.view` sait qu'une langue peut avoir une image d'asset
    /// plutôt qu'un emoji — le latin, qui n'a pas de drapeau Unicode et
    /// tombait jusqu'ici sur le globe générique.
    var flagLanguage: String? {
        guard kind == .translate, let language, !language.isEmpty else { return nil }
        return language
    }

    var systemImage: String { kind.systemImage }

    /// LA COULEUR DE LA TÂCHE, CELLE DES CARTES. On ne réinvente pas une palette
    /// pour le menu circulaire : une action porte la même couleur partout dans
    /// l'app, sinon la mémoire visuelle qu'on construit à un endroit ne sert à
    /// rien à l'autre. `CardColors` est la référence unique.
    var tint: Color { CardColors.default(for: kind) }

    /// Le ton effectivement demandé, garanti présent au catalogue.
    var resolvedTone: String {
        let candidate = tone ?? ToneCatalog.defaults.first ?? "Professional"
        return ToneCatalog.all.contains(candidate) ? candidate : "Professional"
    }

    /// Les temps de la règle générale. Un tri, pas une simple lecture : un nom
    /// qui ne serait plus au catalogue serait envoyé au modèle sans que
    /// l'interface puisse jamais le montrer ni le retirer.
    ///
    /// ELLE NAÎT VIDE, comme les règles par langue. Une pré-sélection dans une
    /// grille qu'on ouvre pour choisir n'aide personne : il faut d'abord
    /// défaire. C'est `executableFallback` qui garantit qu'une règle générale
    /// laissée vide n'empêche pas le bouton de fonctionner.
    var resolvedTenses: [String] {
        ControlAction.sanitizedTenses(tenses ?? [])
    }

    /// LA GARANTIE VIT ICI, AU SEUL ENDROIT QUI EN A BESOIN : rien ne part vers
    /// le modèle sans au moins un temps. La chaîne de replis est explicite —
    /// la règle de la langue, puis la règle générale, puis les temps par défaut
    /// de l'app — et chaque maillon peut être vide sans que le bouton devienne
    /// muet, ce qui est exactement ce qu'on demande à un repli.
    private var executableFallback: [String] {
        let general = resolvedTenses
        return general.isEmpty ? ConjugationCatalog.defaultTenses : general
    }

    var resolvedConjugations: [ConjugationSpec] { conjugations ?? [] }

    /// L'ORDRE DU CATALOGUE, TOUJOURS. Il est celui du tableau que le modèle
    /// rendra : des lignes rangées dans l'ordre où l'utilisateur a cliqué se
    /// liraient au hasard.
    ///
    /// UNE SÉLECTION VIDE RESTE VIDE, et c'est un changement délibéré. Cette
    /// fonction retombait sur les temps par défaut, ce qui rendait impossible
    /// de composer une règle en partant de rien : décocher le dernier temps
    /// faisait réapparaître les cinq d'origine. Le vide est désormais un état
    /// d'édition légitime ; c'est au moment de CONSTRUIRE la requête qu'on
    /// garantit qu'il reste au moins un temps à demander, et nulle part avant.
    static func sanitizedTenses(_ raw: [String]) -> [String] {
        let kept = Set(raw)
        return ConjugationCatalog.universalTenses.filter { kept.contains($0) }
    }

    /// LES TEMPS À DEMANDER POUR UNE LANGUE DONNÉE : la règle écrite pour elle
    /// si elle existe, la sélection par défaut sinon. Le repli n'est pas un
    /// détail — sans lui, un bouton tomberait muet dès qu'on l'utilise sur une
    /// langue qu'on n'avait pas prévue, ce qui arrive précisément quand on ne
    /// s'y attend pas.
    func tenseSelection(for language: String) -> [String] {
        if let rule = resolvedConjugations.first(where: {
            $0.language.caseInsensitiveCompare(language) == .orderedSame
        }) {
            let chosen = ControlAction.sanitizedTenses(rule.tenses)
            if !chosen.isEmpty { return chosen }
        }
        return executableFallback
    }

    /// La section que cette action fait générer par le panneau flottant.
    ///
    /// `textLanguage` EST LA LANGUE DÉTECTÉE DANS LA SÉLECTION, et elle règle un
    /// problème propre au menu circulaire : un bouton de conjugaison ne sait pas
    /// à l'avance sur quoi il tombera. Sur une carte, la langue se choisit une
    /// fois et vaut pour tout ; ici, le même bouton doit conjuguer en français
    /// sur du français et en espagnol sur de l'espagnol, sans quoi il serait
    /// inutilisable dès qu'on change de langue. Une langue explicitement choisie
    /// dans les réglages garde la priorité — c'est la seule façon de conjuguer
    /// dans une langue qu'on est justement en train d'apprendre.
    func widget(textLanguage: String) -> WidgetSpec {
        switch kind {
        case .custom:
            return WidgetSpec(task: .custom,
                              customName: customName,
                              customPrompt: customPrompt,
                              customCopyable: customCopyable)
        case .tone:
            return WidgetSpec(task: .tone, tone: resolvedTone)
        case .conjugate:
            // LA LANGUE VIENT DU TEXTE, TOUJOURS, et les temps de la règle qui
            // lui correspond. Un bouton de conjugaison n'a pas de langue à lui :
            // il en a autant que de langues qu'on lui soumet.
            return WidgetSpec(task: .conjugate,
                              language: textLanguage,
                              tenses: tenseSelection(for: textLanguage))
        default:
            return WidgetSpec(task: kind, language: language)
        }
    }
}

// MARK: - Les équivalents de temps, langue par langue

/// À QUOI RESSEMBLE UN TEMPS UNIVERSEL DANS UNE VRAIE LANGUE.
///
/// Les noms du catalogue sont des cases grammaticales, pas des temps français
/// ou italiens, et c'est ce qui permet à un seul bouton de servir partout. Le
/// revers est déroutant : on coche « Past continuous » pour le français et on
/// reçoit de l'imparfait, sans avoir jamais vu le mot « imparfait » de la
/// soirée. Cette table dit à l'avance ce qu'on va obtenir.
///
/// TROIS PRÉCAUTIONS, PARCE QUE C'EST UNE INDICATION ET NON UN CONTRAT.
///
///   1. Elle ne couvre que six langues. Une table de dix-sept temps pour
///      quatre-vingts langues serait fausse quelque part et invérifiable
///      partout ; là où l'on ne sait pas, on ne dit rien, ce qui est la seule
///      façon honnête de ne pas induire en erreur.
///
///   2. Les correspondances sont PRAGMATIQUES, pas académiques. « Past » rend
///      « passé composé » en français et non « passé simple », parce que c'est
///      ce qu'un francophone écrit et ce que le modèle produira. Une table
///      grammaticalement irréprochable qui annonce autre chose que le résultat
///      serait pire que pas de table du tout.
///
///   3. Plusieurs cases tombent sur le MÊME temps, et on l'assume : le français
///      n'a pas de forme progressive, donc « Past continuous » et « Imperfect »
///      donnent tous deux l'imparfait. Le masquer laisserait croire à une
///      distinction qui n'existe pas dans la langue.
enum ConjugationEquivalents {

    /// L'équivalent probable, ou nil si l'on ne se prononce pas.
    static func name(for tense: String, in language: String?) -> String? {
        guard let language,
              let table = byLanguage[language.trimmingCharacters(in: .whitespaces)]
        else { return nil }
        return table[tense]
    }

    static func isCovered(_ language: String?) -> Bool {
        guard let language else { return false }
        return byLanguage[language.trimmingCharacters(in: .whitespaces)] != nil
    }

    private static let byLanguage: [String: [String: String]] = [
        "French": [
            "Present": "présent",
            "Present continuous": "être en train de + infinitif",
            "Present perfect": "passé composé",
            "Past": "passé composé",
            "Past continuous": "imparfait",
            "Imperfect": "imparfait",
            "Pluperfect": "plus-que-parfait",
            "Future": "futur simple",
            "Future perfect": "futur antérieur",
            "Conditional": "conditionnel présent",
            "Conditional perfect": "conditionnel passé",
            "Present subjunctive": "subjonctif présent",
            "Past subjunctive": "subjonctif imparfait",
            "Imperative": "impératif",
            "Infinitive": "infinitif",
            "Gerund / Present participle": "participe présent",
            "Past participle": "participe passé",
        ],
        "English": [
            "Present": "present simple",
            "Present continuous": "present continuous",
            "Present perfect": "present perfect",
            "Past": "past simple",
            "Past continuous": "past continuous",
            "Imperfect": "used to / would",
            "Pluperfect": "past perfect",
            "Future": "will + verb",
            "Future perfect": "future perfect",
            "Conditional": "would + verb",
            "Conditional perfect": "would have + participle",
            "Present subjunctive": "present subjunctive",
            "Past subjunctive": "past subjunctive",
            "Imperative": "imperative",
            "Infinitive": "infinitive",
            "Gerund / Present participle": "present participle",
            "Past participle": "past participle",
        ],
        "Spanish": [
            "Present": "presente",
            "Present continuous": "presente continuo",
            "Present perfect": "pretérito perfecto",
            "Past": "pretérito indefinido",
            "Past continuous": "imperfecto continuo",
            "Imperfect": "pretérito imperfecto",
            "Pluperfect": "pluscuamperfecto",
            "Future": "futuro simple",
            "Future perfect": "futuro perfecto",
            "Conditional": "condicional simple",
            "Conditional perfect": "condicional compuesto",
            "Present subjunctive": "presente de subjuntivo",
            "Past subjunctive": "imperfecto de subjuntivo",
            "Imperative": "imperativo",
            "Infinitive": "infinitivo",
            "Gerund / Present participle": "gerundio",
            "Past participle": "participio",
        ],
        "Italian": [
            "Present": "presente",
            "Present continuous": "presente progressivo",
            "Present perfect": "passato prossimo",
            "Past": "passato prossimo",
            "Past continuous": "imperfetto progressivo",
            "Imperfect": "imperfetto",
            "Pluperfect": "trapassato prossimo",
            "Future": "futuro semplice",
            "Future perfect": "futuro anteriore",
            "Conditional": "condizionale presente",
            "Conditional perfect": "condizionale passato",
            "Present subjunctive": "congiuntivo presente",
            "Past subjunctive": "congiuntivo imperfetto",
            "Imperative": "imperativo",
            "Infinitive": "infinito",
            "Gerund / Present participle": "gerundio",
            "Past participle": "participio passato",
        ],
        "Portuguese": [
            "Present": "presente",
            "Present continuous": "presente contínuo",
            "Present perfect": "pretérito perfeito composto",
            "Past": "pretérito perfeito",
            "Past continuous": "pretérito imperfeito contínuo",
            "Imperfect": "pretérito imperfeito",
            "Pluperfect": "pretérito mais-que-perfeito",
            "Future": "futuro do presente",
            "Future perfect": "futuro do presente composto",
            "Conditional": "futuro do pretérito",
            "Conditional perfect": "futuro do pretérito composto",
            "Present subjunctive": "presente do subjuntivo",
            "Past subjunctive": "imperfeito do subjuntivo",
            "Imperative": "imperativo",
            "Infinitive": "infinitivo",
            "Gerund / Present participle": "gerúndio",
            "Past participle": "particípio",
        ],
        "German": [
            "Present": "Präsens",
            "Present continuous": "Präsens (Verlaufsform)",
            "Present perfect": "Perfekt",
            "Past": "Präteritum",
            "Past continuous": "Präteritum (Verlaufsform)",
            "Imperfect": "Präteritum",
            "Pluperfect": "Plusquamperfekt",
            "Future": "Futur I",
            "Future perfect": "Futur II",
            "Conditional": "Konjunktiv II (würde)",
            "Conditional perfect": "Konjunktiv II der Vergangenheit",
            "Present subjunctive": "Konjunktiv I",
            "Past subjunctive": "Konjunktiv II",
            "Imperative": "Imperativ",
            "Infinitive": "Infinitiv",
            "Gerund / Present participle": "Partizip I",
            "Past participle": "Partizip II",
        ],
    ]
}

// MARK: - Le catalogue assignable, en onglets

/// LES ONGLETS DE L'INSPECTEUR, ET POURQUOI ILS EXISTENT.
///
/// Une seule liste mêlant quatre-vingts langues et quinze tâches serait
/// illisible : on chercherait « Conjugaison » au milieu du birman. Les langues
/// forment donc une famille à part, avec sa recherche, et tout le reste en
/// forme une autre.
///
/// DEUX ONGLETS, PAS TROIS (2026-08-08). L'action personnalisée avait d'abord
/// le sien, au motif qu'elle ne se choisit pas mais s'écrit. C'était une
/// distinction de conception, pas d'usage : côté utilisateur, elle se choisit
/// exactement comme les autres, sur une ligne, dans la même liste. Un onglet
/// entier pour une seule entrée coûtait un tiers de la barre de segments et un
/// clic de plus, sans rien apprendre à personne.
enum ControlActionGroup: String, CaseIterable, Identifiable {
    case languages
    case actions

    var id: String { rawValue }

    /// Clé anglaise, traduite par `UIText.t`.
    var title: String {
        switch self {
        case .languages: return "Languages"
        case .actions:   return "Actions"
        }
    }

    var searchPlaceholder: String {
        switch self {
        case .languages: return "Search a language"
        case .actions:   return "Search an action"
        }
    }
}

// MARK: - Les réglages persistés

struct ControlMenuSettings: Codable, Equatable {
    /// Interrupteur maître : à faux, le moniteur reste armé mais SOURD (il
    /// vérifie ce drapeau en premier et ne montre jamais rien) — le coût est
    /// nul et le retrait reste trivial.
    ///
    /// ACTIVÉ D'ORIGINE (2026-08-08). Il l'était à faux du temps où la bêta
    /// commençait par un anneau vide : montrer un menu sans action aurait été
    /// déroutant. Ce n'est plus le cas, et un réglage qu'il faut d'abord
    /// allumer pour découvrir ce qu'il fait ne se découvre jamais.
    var enabled: Bool = true
    /// Nombre d'emplacements sur l'anneau (1…12).
    var buttonCount: Int = 6
    /// Faux = MAINTIEN (le menu vit tant que le raccourci est tenu, le
    /// relâchement déclenche le bouton survolé). Vrai = BASCULE (une pression
    /// montre, la suivante cache).
    var toggleMode: Bool = false
    /// Les modificateurs du raccourci (rawValue de NSEvent.ModifierFlags),
    /// Fn compris.
    var modifiersRaw: UInt = NSEvent.ModifierFlags([.function, .shift]).rawValue
    /// LA TOUCHE ORDINAIRE DU RACCOURCI, ou -1 pour « modificateurs seuls ».
    ///
    /// Le raccourci n'était fait que de modificateurs, cochés parmi cinq cases.
    /// C'était court à programmer et pauvre à l'usage : cinq touches sur cent
    /// dix, et aucune combinaison qui ne risque pas d'exister ailleurs. On
    /// enregistre désormais ce que l'utilisateur presse, quoi qu'il presse.
    /// Les deux formes cohabitent, et le déclencheur les distingue par ce
    /// champ seul.
    var keyCode: Int = -1
    /// Une action par emplacement ; nil = emplacement vide.
    var actions: [ControlAction?] = []

    // APPARENCE (2026-08-08) — réglée aux curseurs de l'aperçu, bornée par les
    // plages de ControlMenuStore pour que rien ne puisse devenir absurde.
    /// Écartement des boutons, NORMALISÉ : 0 = le plus serré encore valide
    /// (boutons jointifs à l'écart minimal, titre dégagé), 1 = le plus large
    /// que la zone permet. Voir `ControlMenuLayout`.
    var ringSpread: Double = 0.3
    /// Facteur de taille des boutons (icônes comprises).
    var buttonScale: Double = 1.0
    /// Teinte du verre : 0 = sombre, 1 = clair — même sémantique que la carte.
    var glassShade: Double = 0.12
    /// Opacité de la teinte posée sur le verre.
    var glassOpacity: Double = 0.25

    init() {}

    // Décodage TOLÉRANT : les réglages déjà persistés par la première version
    // de la bêta n'ont pas les clés d'apparence — elles retombent sur leurs
    // valeurs par défaut au lieu de faire échouer tout le décodage (ce qui
    // aurait remis les actions de l'utilisateur à zéro).
    private enum CodingKeys: String, CodingKey {
        case enabled, buttonCount, toggleMode, modifiersRaw, keyCode, actions
        case ringSpread, buttonScale, glassShade, glassOpacity
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        buttonCount = try c.decodeIfPresent(Int.self, forKey: .buttonCount) ?? 6
        toggleMode = try c.decodeIfPresent(Bool.self, forKey: .toggleMode) ?? false
        modifiersRaw = try c.decodeIfPresent(UInt.self, forKey: .modifiersRaw)
            ?? NSEvent.ModifierFlags([.function, .shift]).rawValue
        // Absent des réglages d'avant l'enregistreur : « modificateurs seuls »,
        // c'est-à-dire exactement le comportement que l'utilisateur avait.
        keyCode = try c.decodeIfPresent(Int.self, forKey: .keyCode) ?? -1
        actions = try c.decodeIfPresent([ControlAction?].self, forKey: .actions) ?? []
        ringSpread = try c.decodeIfPresent(Double.self, forKey: .ringSpread) ?? 0.3
        buttonScale = try c.decodeIfPresent(Double.self, forKey: .buttonScale) ?? 1.0
        glassShade = try c.decodeIfPresent(Double.self, forKey: .glassShade) ?? 0.12
        glassOpacity = try c.decodeIfPresent(Double.self, forKey: .glassOpacity) ?? 0.25
    }
}

// MARK: - Le raccourci, écrit d'une seule façon

/// LE RACCOURCI SE LIT AU MÊME ENDROIT PARTOUT : l'enregistreur qui l'affiche,
/// le journal qui le trace et le déclencheur qui le compare parlent de la même
/// chose. Deux formulations divergentes du même raccourci, c'est une enquête
/// garantie le jour où il ne se déclenche pas.
enum ControlShortcut {

    /// Les modificateurs qu'on sait comparer proprement. Fn en fait partie :
    /// c'est la touche la moins réclamée par les autres applications, donc la
    /// plus sûre pour un geste global.
    static let relevantModifiers: NSEvent.ModifierFlags =
        [.function, .shift, .control, .option, .command]

    /// La combinaison telle qu'on l'écrit à l'écran. « fn ⇧ », « ⌥⌘K ».
    static func describe(_ modifiers: NSEvent.ModifierFlags, key: Int) -> String {
        let mods = modifiers.intersection(relevantModifiers)
        var out = ""
        if mods.contains(.function) { out += "fn" }
        if mods.contains(.control)  { out += "⌃" }
        if mods.contains(.option)   { out += "⌥" }
        if mods.contains(.shift)    { out += "⇧" }
        if mods.contains(.command)  { out += "⌘" }
        if key >= 0 {
            if !out.isEmpty { out += " " }
            out += HotKeyFormatter.keyName(key)
        }
        return out
    }

    /// Un raccourci vide ne déclenche rien, et l'interface doit le dire plutôt
    /// que d'afficher une case blanche qui a l'air réglée.
    static func isEmpty(_ modifiers: NSEvent.ModifierFlags, key: Int) -> Bool {
        modifiers.intersection(relevantModifiers).isEmpty && key < 0
    }
}

/// L'apparence prête à dessiner, déjà bornée — la vue radiale ne connaît
/// qu'elle, jamais les réglages bruts.
struct ControlMenuStyle: Equatable {
    /// Taille DEMANDÉE. `ControlMenuLayout` la réduit si la zone ne peut pas
    /// la contenir sans chevauchement.
    var buttonSize: CGFloat
    /// Écartement normalisé 0…1 (0 = le plus serré valide, 1 = le plus large).
    var spread: CGFloat
    var glassShade: Double
    var glassOpacity: Double
}

// MARK: - La géométrie de l'anneau, en un seul endroit

/// LES RÈGLES DE PLACEMENT, CALCULÉES — JAMAIS DEVINÉES.
///
/// Deux invariants doivent tenir pour TOUTE combinaison de nombre de boutons,
/// de taille et d'écartement :
///
///   1. DEUX BOUTONS NE SE TOUCHENT JAMAIS. Sur un cercle de rayon R avec n
///      boutons, la distance entre deux centres voisins est la corde
///      2·R·sin(π/n). Il faut donc 2·R·sin(π/n) ≥ taille + écart minimal,
///      c'est-à-dire R ≥ (taille + écart) / (2·sin(π/n)). Cette borne grandit
///      vite avec n : à douze boutons, sin(15°) ≈ 0,26, il faut presque le
///      double du rayon nécessaire à six.
///
///   2. LE TITRE CENTRAL RESTE ENTIÈREMENT LISIBLE. Le titre occupe une boîte
///      fixe de deux lignes ; le bouton le plus proche du centre en est à
///      R − taille/2. Il faut donc R − taille/2 ≥ (demi-diagonale de la boîte)
///      + marge. Le rayon circonscrit à la boîte, pas sa demi-largeur : c'est
///      le seul calcul qui vaut aussi pour un bouton posé en diagonale.
///
/// Le rayon utilisé est alors interpolé entre ce minimum valide et le maximum
/// que la zone permet. Si la zone est trop petite pour la taille demandée, ce
/// sont les BOUTONS qui rétrécissent (le curseur cesse d'avoir un effet
/// visible) : jamais la mise en page qui casse.
enum ControlMenuLayout {

    /// L'air minimal entre deux boutons voisins. Non nul : « ils ne se
    /// chevauchent pas » n'est pas la même promesse que « ils ne se touchent
    /// pas », et c'est la seconde qui se voit.
    static let interButtonGap: CGFloat = 10
    /// La boîte du titre central : deux lignes de 13 pt, largeur fixe.
    static let titleBox = CGSize(width: 150, height: 34)
    /// L'air autour du titre. C'est le « padding » demandé : aucun bouton ne
    /// vient jamais lécher le texte.
    static let titlePadding: CGFloat = 14
    /// L'air entre un bouton et le bord de la zone.
    static let edgeMargin: CGFloat = 6
    /// En deçà, un bouton n'est plus cliquable confortablement.
    static let minButtonSize: CGFloat = 30
    /// L'agrandissement au survol. IL FAIT PARTIE DE LA GÉOMÉTRIE, pas de la
    /// décoration : un bouton grossi de 6 % avance de 3 % de sa taille vers le
    /// centre et vers ses voisins. La vérification numérique du 8 août l'a
    /// prouvé — sans lui dans les calculs, le bouton survolé mordait de 1,4 à
    /// 2,8 pt sur la zone réservée au titre, exactement le défaut visible sur
    /// la capture. `ControlMenuView` DOIT utiliser cette même valeur.
    static let hoverScale: CGFloat = 1.06

    /// Rayon du cercle circonscrit à la boîte du titre, marge comprise.
    static var titleClearance: CGFloat {
        hypot(titleBox.width / 2, titleBox.height / 2) + titlePadding
    }

    /// La demi-étendue d'un bouton SURVOLÉ — le pire cas, donc le seul qui
    /// compte pour garantir un invariant.
    static func outerHalf(_ buttonSize: CGFloat) -> CGFloat {
        buttonSize * hoverScale / 2
    }

    /// Le rayon le plus SERRÉ qui respecte les deux invariants, survol compris.
    static func minRadius(count: Int, buttonSize: CGFloat) -> CGFloat {
        let outer = outerHalf(buttonSize)
        var radius = titleClearance + outer                  // invariant 2
        if count >= 2 {
            let sinHalf = CGFloat(sin(Double.pi / Double(count)))
            if sinHalf > 0.0001 {
                // Pire cas : un voisin survolé, l'autre au repos.
                radius = max(radius, (outer + buttonSize / 2 + interButtonGap) / (2 * sinHalf))
            }
        }
        return radius
    }

    /// Le côté de zone (panneau ou toile d'aperçu) qui contient l'anneau le
    /// plus serré valide, plus une réserve pour que le curseur d'écartement
    /// ait vraiment de la course.
    static func preferredSide(count: Int, buttonSize: CGFloat,
                              headroom: CGFloat = 1.18) -> CGFloat {
        let radius = minRadius(count: count, buttonSize: buttonSize) * headroom
        return (2 * (radius + outerHalf(buttonSize) + edgeMargin)).rounded()
    }

    /// LA TOILE D'APERÇU NE BOUGE JAMAIS, ET C'EST VOULU (2026-08-08).
    ///
    /// Avant, l'aperçu prenait `preferredSide` du réglage COURANT : bouger le
    /// curseur de taille, ou ajouter un bouton, changeait la hauteur de la
    /// toile, donc le bas du cadre montait et descendait sous les yeux et tout
    /// le contenu de la page sautait avec lui. Une surface de démonstration qui
    /// se réforme à chaque micro-mouvement du curseur est un défaut, pas une
    /// fonctionnalité : l'œil suit le cadre au lieu de suivre les boutons.
    ///
    /// La toile est donc dimensionnée UNE FOIS pour le PIRE cas — le nombre
    /// maximal de boutons à la taille maximale — et ne change plus jamais. Ce
    /// qui varie à l'intérieur, ce sont les boutons, exactement comme le
    /// demande le réglage. `resolve` garde son rôle de filet : si la fenêtre
    /// est rétrécie au point que la toile devient plus étroite que cette
    /// hauteur, ce sont les boutons qui cèdent, jamais la mise en page.
    ///
    /// La réserve est plus courte ici (1,08 au lieu de 1,18) que pour un
    /// panneau qui se dimensionne sur mesure : à taille fixe, les
    /// configurations modestes héritent déjà d'une course d'écartement très
    /// large, et il ne sert à rien de payer cette réserve en hauteur perdue
    /// pour tout le monde.
    static func previewSide(maxCount: Int, maxButtonSize: CGFloat) -> CGFloat {
        preferredSide(count: maxCount, buttonSize: maxButtonSize, headroom: 1.08)
    }

    /// La géométrie EFFECTIVE dans une zone donnée : le rayon à utiliser et la
    /// taille de bouton réellement tenable.
    ///
    /// Les deux plafonds de taille viennent de la même exigence — l'anneau le
    /// plus serré valide doit tenir DANS la zone :
    ///   invariant 2 :  clearance + outer ≤ side/2 − marge − outer
    ///   invariant 1 :  (outer + s/2 + gap)/(2·sin) + outer ≤ side/2 − marge
    /// résolus en s. Vérifié numériquement sur les 12 nombres de boutons × 7
    /// tailles × 21 positions du curseur : aucun chevauchement, marge du titre
    /// jamais négative.
    static func resolve(side: CGFloat, count: Int,
                        requestedSize: CGFloat, spread: Double)
    -> (radius: CGFloat, buttonSize: CGFloat) {
        var cap = (side / 2 - edgeMargin - titleClearance) / hoverScale
        if count >= 2 {
            let sinHalf = CGFloat(sin(Double.pi / Double(count)))
            if sinHalf > 0.0001 {
                let denominator = (hoverScale / 2 + 0.5) / (2 * sinHalf) + hoverScale / 2
                let capOverlap = (side / 2 - edgeMargin - interButtonGap / (2 * sinHalf))
                    / denominator
                cap = min(cap, capOverlap)
            }
        }
        let size = max(minButtonSize, min(requestedSize, cap))
        let maxRadius = max(0, side / 2 - outerHalf(size) - edgeMargin)
        let minRadius = min(self.minRadius(count: count, buttonSize: size), maxRadius)
        let t = CGFloat(min(max(spread, 0), 1))
        return (radius: minRadius + t * (maxRadius - minRadius), buttonSize: size)
    }
}

// MARK: - Le store

@MainActor
final class ControlMenuStore: ObservableObject {

    static let maxButtons = 12

    // Les BORNES des curseurs d'apparence : réglable, jamais absurde.
    //
    // L'ÉCARTEMENT EST NORMALISÉ, PAS UNE DISTANCE (2026-08-08). 0 = la
    // position la plus serrée encore VALIDE, 1 = la plus large que la zone
    // permet. Les deux extrémités sont calculées par `ControlMenuLayout` à
    // partir du nombre et de la taille des boutons : il devient donc
    // géométriquement impossible de faire se chevaucher deux boutons, ou d'en
    // poser un sur le titre central. Une borne fixe (l'ancien 0,55…1,0) ne
    // pouvait pas tenir cette promesse : la bonne limite dépend du nombre de
    // boutons — six à 62 pt ont de la place, douze à 90 pt n'en ont plus.
    static let spreadRange: ClosedRange<Double> = 0.0...1.0
    static let scaleRange: ClosedRange<Double> = 0.75...1.5
    static let shadeRange: ClosedRange<Double> = 0.0...1.0
    static let opacityRange: ClosedRange<Double> = 0.05...0.85
    /// Taille de base d'un bouton, multipliée par `buttonScale`.
    static let baseButtonSize: CGFloat = 62

    @Published var settings: ControlMenuSettings {
        didSet { save() }
    }

    private let defaults = UserDefaults.standard
    private let key = "controlMenu.settings.v1"

    init() {
        if let data = UserDefaults.standard.data(forKey: key),
           let decoded = try? JSONDecoder().decode(ControlMenuSettings.self, from: data) {
            settings = decoded
        } else {
            settings = ControlMenuSettings()
        }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(settings) {
            defaults.set(data, forKey: key)
        }
    }

    /// Les emplacements, TOUJOURS au nombre exact de `buttonCount` (tronqués ou
    /// complétés de vides) : la vue radiale et le contrôleur ne gèrent qu'une
    /// seule forme.
    var slots: [ControlAction?] {
        let count = max(1, min(Self.maxButtons, settings.buttonCount))
        var out = Array(settings.actions.prefix(count))
        while out.count < count { out.append(nil) }
        return out
    }

    func setAction(_ action: ControlAction?, at index: Int) {
        var slots = self.slots
        guard slots.indices.contains(index) else { return }
        slots[index] = action
        settings.actions = slots
    }

    var modifiers: NSEvent.ModifierFlags {
        NSEvent.ModifierFlags(rawValue: settings.modifiersRaw)
    }

    /// L'apparence courante, bornée. C'est la SEULE forme que la vue radiale
    /// et l'overlay consomment.
    var style: ControlMenuStyle {
        func clamp(_ value: Double, _ range: ClosedRange<Double>) -> Double {
            min(max(value, range.lowerBound), range.upperBound)
        }
        return ControlMenuStyle(
            buttonSize: Self.baseButtonSize * clamp(settings.buttonScale, Self.scaleRange),
            spread: clamp(settings.ringSpread, Self.spreadRange),
            glassShade: clamp(settings.glassShade, Self.shadeRange),
            glassOpacity: clamp(settings.glassOpacity, Self.opacityRange))
    }

    // MARK: - Le catalogue assignable

    /// LES SEULES TÂCHES QUI ONT LEUR PLACE DANS CONTRÔLE (2026-08-08).
    ///
    /// Contrôle tient sur une promesse : on sélectionne, on presse, le texte
    /// EST remplacé. Aucune fenêtre, aucune lecture, le geste dure une seconde.
    /// Une tâche n'y a donc sa place que si sa réponse est une VERSION du texte
    /// sélectionné, destinée à prendre sa place.
    ///
    /// Les autres — règles de grammaire, vérification du style, définition,
    /// explication, prononciation, famille de mots, faux amis, étymologie,
    /// synonymes, antonymes — répondent quelque chose SUR le texte. Les coller
    /// par-dessus la phrase qu'elles analysent détruit les deux : on perd la
    /// phrase, et on récupère une explication à l'endroit exact où elle ne sert
    /// à rien. Elles restent entières dans les CARTES, dont c'est précisément
    /// le rôle — la carte est le mode « comprendre », Contrôle le mode
    /// « fais-le ».
    ///
    /// Ce n'est pas une restriction, c'est la définition de l'outil. Et l'action
    /// personnalisée reste la porte de sortie pour tout ce qui manquerait :
    /// « remplace par trois synonymes » est une instruction parfaitement
    /// légitime, elle s'écrit en une ligne.
    static let actionTasks: [LLMTask] = [
        .correct, .rephrase, .tone, .conjugate, .custom,
    ]

    /// TOUTES LES LANGUES, ET C'EST LE POINT (2026-08-08).
    ///
    /// La bêta n'offrait que les quatorze de `WidgetSpec.commonLanguages`, ce
    /// qui suffit pour une carte où l'on ajoute une section de temps en temps,
    /// mais pas pour un anneau qu'on se compose une fois pour toutes. La liste
    /// couvre donc largement, et la recherche de l'inspecteur fait le tri :
    /// à quatre-vingts entrées, on tape trois lettres, on ne fait pas défiler.
    ///
    /// Les noms sont en ANGLAIS, comme partout ailleurs dans le modèle : c'est
    /// la clé que consomment `LanguageFlags`, `UIText.language` et les invites
    /// envoyées au modèle. Seul l'affichage est traduit.
    static let allLanguages: [String] = [
        "English", "French", "Spanish", "Portuguese", "German", "Italian",
        "Dutch", "Russian", "Arabic", "Chinese", "Japanese", "Korean",
        "Greek", "Latin", "Polish", "Turkish", "Swedish", "Norwegian",
        "Danish", "Finnish", "Icelandic", "Czech", "Slovak", "Slovenian",
        "Hungarian", "Romanian", "Bulgarian", "Croatian", "Serbian", "Bosnian",
        "Albanian", "Macedonian", "Ukrainian", "Belarusian", "Estonian",
        "Latvian", "Lithuanian", "Georgian", "Armenian", "Azerbaijani",
        "Kazakh", "Uzbek", "Mongolian", "Hebrew", "Persian", "Kurdish",
        "Pashto", "Urdu", "Hindi", "Bengali", "Punjabi", "Gujarati",
        "Marathi", "Tamil", "Telugu", "Kannada", "Malayalam", "Sinhala",
        "Nepali", "Burmese", "Khmer", "Lao", "Thai", "Vietnamese",
        "Indonesian", "Malay", "Filipino", "Swahili", "Amharic", "Somali",
        "Hausa", "Yoruba", "Zulu", "Afrikaans", "Irish", "Welsh",
        "Scottish Gaelic", "Catalan", "Galician", "Basque", "Maltese",
        "Luxembourgish", "Esperanto", "Ancient Greek",
    ]

    /// Les langues à proposer, celles de l'utilisateur EN TÊTE. L'ordre du
    /// catalogue n'est pas alphabétique par principe : les langues qu'on
    /// pratique se choisissent dix fois, les autres une fois.
    func languageCatalog(priority: [String]) -> [String] {
        var seen = Set<String>()
        var out: [String] = []
        for language in priority + Self.allLanguages {
            guard seen.insert(language).inserted else { continue }
            out.append(language)
        }
        return out
    }

    /// Les entrées d'un onglet, filtrées par la recherche. La recherche porte
    /// sur le nom ANGLAIS et sur le nom TRADUIT : taper « allemand » ou
    /// « german » doit trouver la même chose, sinon la barre ne sert qu'à ceux
    /// qui pensent en anglais.
    func catalogEntries(group: ControlActionGroup, search: String,
                        priorityLanguages: [String], app: String) -> [ControlAction] {
        let needle = search.trimmingCharacters(in: .whitespaces).lowercased()
        func matches(_ candidates: [String]) -> Bool {
            needle.isEmpty || candidates.contains { $0.lowercased().contains(needle) }
        }
        switch group {
        case .languages:
            return languageCatalog(priority: priorityLanguages)
                .filter { matches([$0, UIText.language($0, in: app)]) }
                .map { ControlAction(kind: .translate, language: $0) }
        case .actions:
            return Self.actionTasks
                .filter { matches([$0.title, $0.subtitle, UIText.t($0.title, in: app)]) }
                .map { ControlAction(kind: $0) }
        }
    }
}
