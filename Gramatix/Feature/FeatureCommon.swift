//
//  FeatureCommon.swift
//  Gramatix
//
//  CE QUE LES DEUX ONGLETS PARTAGENT : LE CONTENEUR, LE PSEUDO, LE FILTRE,
//  LES RÈGLES, L'ADMIN ET LES PHRASES.
//
//  ============================================================================
//  PORTÉ DE KVM ET DE NABUKEY LE 05/12, SUR DEMANDE D'EMM
//  ============================================================================
//
//  EMM, 5 décembre : « est-ce que tu pourrais faire comme j'ai fait pour KVM et
//  NabuKey, un onglet report et feature dans l'application ; on abandonne ce
//  qu'on avait fait avec Discord ».
//
//  Les modèles sont `KVMGo/Feature/FeatureRequests.swift` (2 776 lignes) et
//  `KVMGo/Feature/ProblemReports.swift` (1 818 lignes), eux mêmes portés de
//  NabuKey, lui même porté de Silim. Mêmes types CloudKit, mêmes droits, mêmes
//  règles. Ce qui change ici, et c'est tout :
//
//    • macOS au lieu d'iOS : AppKit, pas de vibration, pas de tirage vers le
//      bas, pas de feuille plein écran. Les pages vivent dans la fenêtre des
//      réglages, avec `SectionPage` comme toutes les autres.
//    • Le conteneur : `iCloud.com.emm.Gramatix`.
//    • Les clés : `gramatix.features.*` et `gramatix.reports.*`.
//    • Le journal : `GramatixLog`, catégories « feature » et « signaler ».
//    • La langue : `Preferences.appLanguage`, pas le bundle système.
//
//  ============================================================================
//  CE QUI REMPLACE DISCORD, ET POURQUOI
//  ============================================================================
//
//  Jusqu'ici un rapport partait vers un Worker Cloudflare qui le relayait à un
//  webhook Discord (`BugReporter.swift`, retiré le 05/12). Trois défauts, et le
//  troisième suffit à lui seul :
//
//    1. L'envoi partait sans retour. Personne ne savait si son problème avait
//       été lu, ni ce qu'il était devenu. Pas de réponse possible.
//    2. Le jeton partagé était en dur dans le binaire. Dans un dépôt public
//       sous GPL, il est en clair pour tout le monde.
//    3. Il fallait un serveur, un compte Cloudflare et un serveur Discord à
//       maintenir, pour une application de bureau qui n'en a pas besoin.
//
//  CloudKit n'a aucun des trois : la discussion est dans la fiche, il n'y a pas
//  de secret à embarquer, et Apple tient le serveur. Le compte iCloud identifie
//  les gens sans aucune inscription, et le conteneur public est lisible sans
//  compte du tout.
//
//  ============================================================================
//  PAS DE BAC À SABLE, ET CLOUDKIT MARCHE QUAND MÊME
//  ============================================================================
//
//  Gramatix lit le texte sélectionné dans les autres applications par l'API
//  d'Accessibilité : le bac à sable interdit exactement ça, donc
//  `ENABLE_APP_SANDBOX = NO`. Sur macOS, CloudKit ne réclame pas le bac à sable,
//  contrairement à une idée répandue : une signature Developer ID, le runtime
//  durci et les droits iCloud suffisent. Mise en place pas à pas dans
//  `CloudKit/FEATURE_CLOUDKIT.md`.
//

import CloudKit
import Security
import SwiftUI

// MARK: - Le conteneur

/// Le seul endroit qui nomme le conteneur iCloud de Gramatix.
///
/// LE NOM NE PORTE PAS « V2 », ET C'EST VOLONTAIRE. L'identifiant du paquet
/// (`com.emm.Gramatix`) porte encore le nom du chantier et peut changer ;
/// les données partagées des gens, non. Un conteneur renommé est un tableau
/// perdu pour tout le monde.
enum BoardCloud {
    static let containerID = "iCloud.com.emm.Gramatix"

    static var container: CKContainer { CKContainer(identifier: containerID) }
    static var publicDB: CKDatabase { container.publicCloudDatabase }

    /// Une erreur CloudKit en une ligne de journal lisible.
    nonisolated static func describe(_ error: Error) -> String {
        if let ck = error as? CKError { return "CKError \(ck.code.rawValue) \(ck.localizedDescription)" }
        return error.localizedDescription
    }

    /// Vrai quand la lecture a seulement été abandonnée : rien à signaler à
    /// l'écran. SwiftUI annule les tâches qu'il possède dès que la vue est
    /// redessinée, et une lecture annulée n'est pas une lecture ratée.
    nonisolated static func cancelled(_ error: Error) -> Bool {
        (error as? CKError)?.code == .operationCancelled || error is CancellationError
    }

    // ========================================================================
    // CETTE COPIE A-T-ELLE LE DROIT D'OUVRIR CLOUDKIT ?
    // ========================================================================
    //
    // LA QUESTION N'EST PAS THÉORIQUE : SANS CE TEST, L'APPLICATION MEURT AU
    // LANCEMENT (28/12). Compilée sans ses entitlements, le premier appel à
    // `CKContainer` fait tomber le processus. Le journal ne laisse qu'une
    // ligne derrière lui : « In order to use CloudKit, your process must have
    // a com.apple.developer.icloud-services entitlement », puis macOS affiche
    // « Gramatix quit unexpectedly ».
    //
    // ET CE N'EST PAS UN CAS TORDU, C'EST CE QUE LE README CONSEILLE. Il dit
    // à qui veut forker le projet de vider `CODE_SIGN_ENTITLEMENTS`, puisque
    // le conteneur `iCloud.com.emm.Gramatix` ne lui appartient pas. Autrement
    // dit, la configuration recommandée à tout contributeur produisait une
    // application qui plante au démarrage.
    //
    // Le droit est lu dans la signature de la copie qui tourne, une fois pour
    // toutes. Pas de `try`, pas de `catch` : une exception Objective-C levée
    // par CloudKit ne se rattrape pas en Swift, il faut donc ne jamais
    // l'appeler plutôt que d'espérer la survivre.
    static let isEntitled: Bool = {
        var code: SecCode?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code else { return false }
        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess,
              let staticCode else { return false }
        var info: CFDictionary?
        guard SecCodeCopySigningInformation(staticCode,
                                            SecCSFlags(rawValue: kSecCSSigningInformation),
                                            &info) == errSecSuccess,
              let dictionary = info as? [String: Any],
              let entitlements = dictionary[kSecCodeInfoEntitlementsDict as String] as? [String: Any],
              let services = entitlements["com.apple.developer.icloud-services"] as? [String]
        else { return false }
        return services.contains("CloudKit")
    }()
}

// MARK: - Les phrases

/// Une phrase dans les deux langues écrites de ces deux onglets.
///
/// POURQUOI PAS `UIText` NI LE CATALOGUE. `UIText` traduit la chrome de
/// l'application, mot par mot, depuis une table centrale : y verser cent
/// phrases de deux onglets la rendrait illisible. Le catalogue de chaînes, lui,
/// se résout sur la langue du système au lancement, alors que Gramatix laisse
/// choisir sa langue d'interface dans les réglages. Les phrases restent donc
/// dans le module, comme dans KVM et dans Silim.
struct BoardText: Sendable {
    let en: String
    let fr: String
}

/// La phrase dans la langue d'interface choisie. Toute langue pas encore écrite
/// retombe sur l'anglais, exactement comme `UIText` : l'interface n'est jamais
/// cassée, elle n'est pas encore traduite.
/// `nonisolated` : la mise à jour automatique lit ses phrases depuis des
/// fonctions hors du fil principal (vérification de signature, téléchargement).
/// Lire une clé de `UserDefaults` est sûr depuis n'importe quel fil.
nonisolated func bt(_ text: BoardText) -> String {
    UserDefaults.standard.string(forKey: "appLanguage") == "French" ? text.fr : text.en
}

// MARK: - Le journal

@MainActor func featureLog(_ message: String) { GramatixLog.log("feature", message) }
@MainActor func reportLog(_ message: String) { GramatixLog.log("signaler", message) }

// MARK: - Qui l'on est ici

/// Un nom inventé, gardé sur cette machine, pour qu'une liste de demandes ait
/// des visages sans que personne ait à s'inscrire. Modifiable, et filtré comme
/// tout ce qui est montré aux autres.
enum BoardHandle {
    private static let key = "gramatix.features.handle"
    private static let seedKey = "gramatix.features.installID"

    private static let animals = ["Owl", "Ibex", "Otter", "Lynx", "Wren", "Heron",
                                  "Marten", "Vireo", "Sable", "Tern"]

    static var current: String {
        if let saved = UserDefaults.standard.string(forKey: key), !saved.isEmpty {
            return saved
        }
        // iOS tire sa graine de `identifierForVendor`, qui n'existe pas sur
        // macOS. Un UUID écrit une fois fait le même travail : le nom par
        // défaut reste le même d'un lancement à l'autre.
        let seedString: String
        if let kept = UserDefaults.standard.string(forKey: seedKey) {
            seedString = kept
        } else {
            seedString = UUID().uuidString
            UserDefaults.standard.set(seedString, forKey: seedKey)
        }
        let seed = abs(seedString.hashValue)
        let made = animals[seed % animals.count] + String(seed % 90 + 10)
        UserDefaults.standard.set(made, forKey: key)
        return made
    }

    /// Faux quand le nom est refusé : par le filtre, ou parce qu'il se fait
    /// passer pour Gramatix, ce que seul l'admin peut porter.
    @discardableResult
    static func rename(to name: String) -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, BoardFilter.accepts(trimmed) else { return false }
        let folded = trimmed.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        if folded.hasPrefix("gramatix") || folded.contains("admin"), !FeatureBoardStore.shared.isAdmin {
            return false
        }
        // 24 signes : la longueur qu'une ligne d'auteur porte sans pousser la
        // date hors de la carte.
        UserDefaults.standard.set(String(trimmed.prefix(24)), forKey: key)
        return true
    }
}

// MARK: - Les règles, acceptées une fois

/// Un tableau partagé demande qu'on dise une fois ce qui s'y fait et ce qui ne
/// s'y fait pas, et qu'on l'accepte avant d'y écrire. Le texte est dans
/// l'application (`BoardPhrase.rulesBody`), c'est lui qu'on accepte.
enum BoardRules {
    private static let key = "gramatix.features.rulesAccepted"
    static var accepted: Bool {
        get { UserDefaults.standard.bool(forKey: key) }
        set { UserDefaults.standard.set(newValue, forKey: key) }
    }
}

/// Les adresses publiées au pied des deux onglets. Gramatix est libre et
/// ouverte : le dépôt EST la page de contact, et sa licence le dit mieux
/// qu'une page de conditions.
enum BoardLinks {
    static let repo = URL(string: "https://github.com/emmgr23/Gramatix")!
    static let licence = URL(string: "https://github.com/emmgr23/Gramatix/blob/main/LICENSE")!
    static let issues = URL(string: "https://github.com/emmgr23/Gramatix/issues")!
}

// MARK: - Le filtre

/// Ce qui est refusé avant de quitter la machine : insultes et injures dans les
/// deux langues, et liens, dont une demande n'a jamais besoin et le spam
/// toujours. Mots comparés sans accents ni casse, en mots entiers : un mot qui
/// en contient un autre n'est pas pris.
enum BoardFilter {
    private static let words: Set<String> = [
        // Anglais
        "fuck", "fucking", "fucker", "shit", "bitch", "cunt", "dick", "asshole",
        "bastard", "whore", "slut", "nigger", "nigga", "faggot", "fag", "retard",
        "rape", "kys",
        // Français
        "merde", "putain", "pute", "salope", "connard", "connasse", "encule",
        "enculer", "batard", "nique", "niquer", "pd", "tapette", "negre", "bougnoule",
        "youpin", "gouine", "fdp",
    ]

    static func accepts(_ text: String) -> Bool {
        let folded = text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        if folded.contains("http") || folded.contains("www.") { return false }
        let tokens = folded.components(separatedBy: CharacterSet.alphanumerics.inverted)
        return !tokens.contains { words.contains($0) }
    }
}

// MARK: - Qui peut décider

/// Les commandes d'admin sont montrées aux comptes listés ici, et dans une
/// build lancée depuis Xcode. Les montrer n'accorde RIEN : CloudKit refuse
/// chacune de leurs écritures si le compte n'a pas le rôle Admin dans la
/// console.
///
/// LA LISTE EST VIDE, ET ELLE DOIT L'ÊTRE JUSQU'AU PREMIER LANCEMENT. CloudKit
/// nomme un même compte iCloud différemment dans chaque conteneur : les
/// identifiants d'Emm dans KVM et dans NabuKey ne valent rien ici. Ouvrir
/// l'onglet Feature une fois, lire dans le journal la ligne « ce compte iCloud
/// est _xxxx », et la coller ci dessous. Procédure complète, étape 4 de
/// `CloudKit/FEATURE_CLOUDKIT.md`.
enum BoardAdmin {
    /// Le compte d'emm dans `iCloud.com.emm.Gramatix`, relevé le 28/12 à 21:51
    /// dans le journal au premier lancement signé (« ce compte iCloud est … »).
    /// Il n'a rien à voir avec ses identifiants dans les conteneurs de KVM ou
    /// de NabuKey : CloudKit nomme un même compte iCloud différemment dans
    /// chaque conteneur.
    static let accounts: Set<String> = ["_6e33b7f076d75ea10afe7d943f6640bf"]

    static func isAdmin(_ me: String?) -> Bool {
        #if DEBUG
        return true
        #else
        guard let me else { return false }
        return accounts.contains(me)
        #endif
    }
}

// MARK: - Le temps qui passe

/// Des jours et des semaines, jamais une heure. Un tableau se lit d'un coup
/// d'oeil à des semaines d'écart.
func boardAge(_ date: Date) -> String {
    let days = Int(Date().timeIntervalSince(date) / 86_400)
    if days <= 0 { return bt(BoardPhrase.today) }
    if days == 1 { return bt(BoardPhrase.yesterday) }
    if days < 7 { return "\(days) \(bt(BoardPhrase.daysShort))" }
    if days < 60 { return "\(days / 7) \(bt(BoardPhrase.weeksShort))" }
    return "\(days / 30) \(bt(BoardPhrase.monthsShort))"
}

// MARK: - Le style des deux onglets

/// LES DEUX ONGLETS SE RESSEMBLENT, ET SE RESSEMBLENT AU RESTE DE GRAMATIX.
/// Une seule source pour les encres et les fonds, posés sur l'encre primaire à
/// trois intensités, comme les autres pages des réglages.
enum BoardStyle {
    static let ink = Color.primary
    static let dim = Color.secondary
    static let faint = Color.primary.opacity(0.42)
    /// Le fond d'une carte : le même 4,5 % que les cartes de l'historique et du
    /// profil.
    static let card = Color.primary.opacity(0.045)
    /// Le filet : 10 %, celui des séparateurs de l'application.
    static let hairline = Color.primary.opacity(0.10)
}

extension View {
    /// La carte des deux onglets, au rayon voulu.
    func boardCard(_ radius: CGFloat = 14) -> some View {
        background(BoardStyle.card,
                   in: RoundedRectangle(cornerRadius: radius, style: .continuous))
    }
}

// MARK: - Toutes les phrases des deux onglets

/// Gardées ici plutôt que dans `Localization`, pour que le module tienne en un
/// endroit, comme dans KVM et dans Silim.
enum BoardPhrase {

    // Le temps
    static let today = BoardText(en: "today", fr: "aujourd'hui")
    static let yesterday = BoardText(en: "yesterday", fr: "hier")
    static let daysShort = BoardText(en: "d", fr: "j")
    static let weeksShort = BoardText(en: "w", fr: "sem")
    static let monthsShort = BoardText(en: "mo", fr: "mois")

    // Les mots de partout
    static let cancel = BoardText(en: "Cancel", fr: "Annuler")
    static let save = BoardText(en: "Save", fr: "Enregistrer")
    static let close = BoardText(en: "Close", fr: "Fermer")
    static let refresh = BoardText(en: "Refresh", fr: "Actualiser")
    static let admin = BoardText(en: "Admin", fr: "Admin")
    static let anonymous = BoardText(en: "Anonymous", fr: "Anonyme")
    static let sourceCode = BoardText(en: "Source code", fr: "Code source")
    static let licence = BoardText(en: "Licence", fr: "Licence")

    // iCloud
    static let signIn = BoardText(
        en: "Sign in to iCloud on this Mac to post and vote. Reading needs nothing.",
        fr: "Connecte-toi à iCloud sur ce Mac pour proposer et voter. La lecture ne demande rien.")
    static let offline = BoardText(en: "iCloud could not be reached. Try again in a moment.",
                                   fr: "iCloud n'a pas répondu. Réessaie dans un moment.")
    static let notAdmin = BoardText(en: "iCloud refused: this account does not have the Admin role.",
                                    fr: "iCloud a refusé : ce compte n'a pas le rôle Admin.")

    // MARK: Feature

    static let featureTitle = BoardText(en: "Feature requests", fr: "Demandes de fonctionnalités")
    static let featureBlurb = BoardText(
        en: "What Gramatix should do next. Suggest it, vote for what you want most, and follow what becomes of it.",
        fr: "Ce que Gramatix devrait faire ensuite. Propose, vote pour ce que tu veux le plus, et suis ce que ça devient.")
    static let suggest = BoardText(en: "Suggest a feature", fr: "Proposer")
    static let mine = BoardText(en: "Mine", fr: "Les miennes")
    static let top = BoardText(en: "Top", fr: "Populaires")
    static let recent = BoardText(en: "Recent", fr: "Récentes")
    static let none = BoardText(en: "Nothing here yet. Write the first one.",
                                fr: "Rien ici pour l'instant. Écris la première.")
    static let noneHere = BoardText(en: "Nothing in this tab yet.", fr: "Rien dans cet onglet pour l'instant.")
    static let votes = BoardText(en: "votes", fr: "votes")
    static let postingAs = BoardText(en: "Posting as", fr: "Tu publies sous")

    static let tooShort = BoardText(en: "A few more words in the title.", fr: "Quelques mots de plus dans le titre.")
    static let refused = BoardText(en: "This can't be posted. Keep it polite, and without links.",
                                   fr: "Impossible de publier ça. Reste courtois, et sans lien.")
    static let limit = BoardText(en: "Three requests a day at most. Come back tomorrow.",
                                 fr: "Trois demandes par jour au plus. Reviens demain.")

    static let yourName = BoardText(en: "Your name here", fr: "Ton nom ici")
    static let nameRefused = BoardText(en: "This name can't be used. Pick another one.",
                                       fr: "Ce nom ne peut pas être utilisé. Choisis-en un autre.")
    static let yourNameHint = BoardText(
        en: "Shown next to what you post. Anything polite, no need for your real name.",
        fr: "Affiché à côté de ce que tu publies. N'importe quoi de correct, pas besoin de ton vrai nom.")

    static let oneLine = BoardText(en: "In one line", fr: "En une ligne")
    static let titlePlaceholder = BoardText(en: "What should Gramatix do?", fr: "Que devrait faire Gramatix ?")
    static let whyLabel = BoardText(en: "Why it matters", fr: "Pourquoi c'est utile")
    static let detailPlaceholder = BoardText(
        en: "What you are trying to do, and what gets in the way.",
        fr: "Ce que tu essaies de faire, et ce qui t'en empêche.")
    static let composerHint = BoardText(
        en: "Everybody using Gramatix will see it, with your name here.",
        fr: "Tous ceux qui utilisent Gramatix la verront, avec ton nom ici.")
    static let post = BoardText(en: "Post", fr: "Publier")
    static let alreadyAsked = BoardText(en: "Already asked", fr: "Déjà demandé")
    static let voteThis = BoardText(en: "Vote", fr: "Voter")
    static let voted = BoardText(en: "Voted", fr: "Voté")
    static let removeVote = BoardText(en: "Remove your vote", fr: "Retirer ton vote")

    static let rulesTitle = BoardText(en: "Before your first request", fr: "Avant ta première demande")
    static let rulesBody = BoardText(
        en: "This board is shared with everybody using Gramatix. Nothing offensive, hateful, sexual or insulting, no advertising and no links: there is zero tolerance, and anything reported is reviewed and removed if it breaks these rules.",
        fr: "Ce tableau est partagé avec tous ceux qui utilisent Gramatix. Rien d'offensant, de haineux, de sexuel ou d'insultant, pas de publicité ni de lien : la tolérance est nulle, et tout ce qui est signalé est examiné et retiré s'il enfreint ces règles.")
    static let agree = BoardText(en: "I agree", fr: "J'accepte")

    static let deleteMine = BoardText(en: "Delete my request", fr: "Supprimer ma demande")
    static let unsignMine = BoardText(en: "Remove my name", fr: "Retirer mon nom")
    static let deleteAsk = BoardText(en: "Delete this request?", fr: "Supprimer cette demande ?")
    static let deleteHint = BoardText(en: "It disappears for everybody, with your vote. This can't be undone.",
                                      fr: "Elle disparaît pour tout le monde, avec ton vote. C'est définitif.")
    static let unsignAsk = BoardText(en: "Remove your name from this request?",
                                     fr: "Retirer ton nom de cette demande ?")
    static let unsignHint = BoardText(
        en: "Others have voted for it or it is already being worked on, so it stays on the board, shown as Anonymous.",
        fr: "D'autres ont voté pour elle ou elle est déjà prise en charge, alors elle reste sur le tableau, affichée comme Anonyme.")
    static let reportIt = BoardText(en: "Report", fr: "Signaler")
    static let reportWhy = BoardText(en: "Why are you reporting this?", fr: "Pourquoi la signaler ?")
    static let reportHint = BoardText(en: "It disappears for you now, and will be reviewed.",
                                      fr: "Elle disparaît pour toi tout de suite, et sera examinée.")
    static let reasonOffensive = BoardText(en: "Offensive or hateful", fr: "Offensant ou haineux")
    static let reasonSpam = BoardText(en: "Spam or advertising", fr: "Spam ou publicité")
    static let reasonOther = BoardText(en: "Something else", fr: "Autre chose")
    static let block = BoardText(en: "Hide requests from this person",
                                 fr: "Masquer les demandes de cette personne")
    static let blockPerson = BoardText(en: "Hide everything from this person",
                                       fr: "Masquer tout ce qu'écrit cette personne")

    static let gramatixSays = BoardText(en: "Gramatix", fr: "Gramatix")
    static let officialLabel = BoardText(en: "Posted by Gramatix", fr: "Publié par Gramatix")
    static let arrivedIn = BoardText(en: "Arrived in {v}", fr: "Arrivée dans la {v}")

    static let setStatus = BoardText(en: "Status", fr: "Statut")
    static let answer = BoardText(en: "Gramatix's answer", fr: "Réponse de Gramatix")
    static let shippedIn = BoardText(en: "Shipped in version", fr: "Arrivée dans la version")
    static let merge = BoardText(en: "Merge into another", fr: "Fusionner dans une autre")
    static let removeForAll = BoardText(en: "Remove for everybody", fr: "Retirer pour tout le monde")
    static let reportsInbox = BoardText(en: "Reported", fr: "Signalements")
    static let keepIt = BoardText(en: "Keep it", fr: "La garder")
    static let goneAlready = BoardText(en: "(already gone)", fr: "(déjà retirée)")
    static let pinForAll = BoardText(en: "Pin to the top for everybody", fr: "Épingler en tête pour tout le monde")
    static let unpinForAll = BoardText(en: "Unpin for everybody", fr: "Désépingler pour tout le monde")
    static let pinnedLabel = BoardText(en: "Pinned", fr: "Épinglée")

    static let discussion = BoardText(en: "Discussion", fr: "Discussion")
    static let commentsWord = BoardText(en: "comments", fr: "commentaires")
    static let commentWord = BoardText(en: "Comment", fr: "Commentaire")
    static let noComments = BoardText(en: "No comments yet. Start the discussion.",
                                      fr: "Pas encore de commentaire. Lance la discussion.")
    static let commentPlaceholder = BoardText(en: "Add a comment", fr: "Ajouter un commentaire")
    static let commentTooShort = BoardText(en: "A few more words.", fr: "Quelques mots de plus.")
    static let commentLimit = BoardText(en: "Twenty comments a day at most. Come back tomorrow.",
                                        fr: "Vingt commentaires par jour au plus. Reviens demain.")
    static let deleteComment = BoardText(en: "Delete my comment", fr: "Supprimer mon commentaire")
    static let removeComment = BoardText(en: "Remove the comment for everybody",
                                         fr: "Retirer le commentaire pour tout le monde")
    static let reportCommentWhy = BoardText(en: "Why are you reporting this comment?",
                                            fr: "Pourquoi signaler ce commentaire ?")
    static let commentGone = BoardText(en: "(comment already gone)", fr: "(commentaire déjà retiré)")

    // MARK: Signaler

    static let reportTitle = BoardText(en: "Report a problem", fr: "Signaler un problème")
    static let reportBlurb = BoardText(
        en: "Something wrong? Describe it and send it with today's log. Only you and I can read it, and I answer right here.",
        fr: "Quelque chose ne va pas ? Décris-le et envoie-le avec le journal du jour. Toi et moi seuls pouvons le lire, et je réponds ici même.")
    static let newReport = BoardText(en: "New report", fr: "Nouveau signalement")
    static let whatHappened = BoardText(en: "What happened", fr: "Ce qui s'est passé")
    static let whatHappenedHint = BoardText(
        en: "What you did, what you expected, and what you got instead.",
        fr: "Ce que tu as fait, ce que tu attendais, et ce que tu as eu à la place.")
    static let attachLog = BoardText(en: "Attach today's log", fr: "Joindre le journal du jour")
    static let attachLogWhy = BoardText(
        en: "It holds the text you corrected today, the models you used and the errors. It is what makes a bug fixable, and only I can read it.",
        fr: "Il contient le texte que tu as corrigé aujourd'hui, les modèles employés et les erreurs. C'est lui qui rend un bug réparable, et je suis seul à pouvoir le lire.")
    static let sendReport = BoardText(en: "Send", fr: "Envoyer")
    static let sendingReport = BoardText(en: "Sending…", fr: "Envoi…")
    static let reportSent = BoardText(en: "Sent. I'll answer in this thread.",
                                      fr: "Envoyé. Je réponds dans ce fil.")
    static let myReports = BoardText(en: "My reports", fr: "Mes signalements")
    static let allReports = BoardText(en: "All reports", fr: "Tous les signalements")
    static let noReports = BoardText(en: "Nothing reported yet.", fr: "Rien de signalé pour l'instant.")
    static let describeFirst = BoardText(en: "Describe the problem in a line or two.",
                                         fr: "Décris le problème en une ligne ou deux.")
    static let reply = BoardText(en: "Reply", fr: "Répondre")
    static let replyPlaceholder = BoardText(en: "Write a reply", fr: "Écrire une réponse")
    static let openLog = BoardText(en: "Open the log", fr: "Ouvrir le journal")
    static let logLines = BoardText(en: "{n} lines", fr: "{n} lignes")
    static let logErrors = BoardText(en: "{n} errors", fr: "{n} erreurs")
    static let stateOpen = BoardText(en: "Open", fr: "Ouvert")
    static let stateWorking = BoardText(en: "Being looked at", fr: "En cours")
    static let stateFixed = BoardText(en: "Fixed", fr: "Corrigé")
    static let stateClosed = BoardText(en: "Closed", fr: "Fermé")
    static let fixedInV = BoardText(en: "Fixed in {v}", fr: "Corrigé dans {v}")
    static let setState = BoardText(en: "State", fr: "État")
    static let deleteReport = BoardText(en: "Delete this report", fr: "Supprimer ce signalement")
    static let deleteReportHint = BoardText(
        en: "The thread and its logs go with it, for both of us. This can't be undone.",
        fr: "Le fil et ses journaux partent avec lui, pour nous deux. C'est définitif.")
    static let reportPrivate = BoardText(
        en: "Private: only you and the developer can read this.",
        fr: "Privé : toi et le développeur seuls pouvez lire ça.")
    static let statusChanged = BoardText(en: "State changed to {s}", fr: "État passé à {s}")
    static let unread = BoardText(en: "New answer", fr: "Nouvelle réponse")
    static let noLogSent = BoardText(
        en: "Your activity log stays on your Mac: a report never carries it.",
        fr: "Ton journal d'activité reste sur ton Mac : un signalement ne l'emporte jamais.")
    static let noEntitlement = BoardText(
        en: "This build has no CloudKit entitlement, so the shared board is off. A fork needs its own container: see CloudKit/FEATURE_CLOUDKIT.md.",
        fr: "Cette compilation n'a pas le droit CloudKit, donc le tableau partagé est éteint. Un fork a besoin de son propre conteneur : voir CloudKit/FEATURE_CLOUDKIT.md.")

    // MARK: Mes applications

    static let appsTitle = BoardText(en: "My apps", fr: "Mes applications")
    static let appsBlurb = BoardText(
        en: "The other things built by the same person. Each one opens its store or its repository.",
        fr: "Les autres choses faites par la même personne. Chacune ouvre sa boutique ou son dépôt.")
    static let appsSelf = BoardText(
        en: "Select text in any app, hold the right click, and a card opens with the correction, the rule, a rephrasing and the translations.",
        fr: "Sélectionne du texte dans n'importe quelle application, maintiens le clic droit, et une carte s'ouvre avec la correction, la règle, une reformulation et les traductions.")
    static let appsAvailable = BoardText(en: "Available now", fr: "Disponibles")
    static let appsComingSoon = BoardText(en: "Coming soon", fr: "Bientôt")
    static let appsSoonBadge = BoardText(en: "Coming soon", fr: "Bientôt")

    // MARK: Mise à jour

    static let updateTitle = BoardText(en: "Updates", fr: "Mise à jour")
    static let updateCurrent = BoardText(en: "You are running Gramatix {v}.",
                                         fr: "Tu utilises Gramatix {v}.")
    static let updateCheckNow = BoardText(en: "Check now", fr: "Chercher maintenant")
    static let updateDaily = BoardText(en: "Look for a new version once a day",
                                       fr: "Chercher une nouvelle version une fois par jour")
    static let updateDailyWhy = BoardText(
        en: "One request a day to GitHub, with no account and nothing about you. Turn it off and Gramatix never contacts it on its own.",
        fr: "Une demande par jour à GitHub, sans compte et sans rien sur toi. Décoche et Gramatix ne le contacte plus de lui-même.")
    static let updateReady = BoardText(en: "Gramatix {v} is available",
                                       fr: "Gramatix {v} est disponible")
    static let updateInstall = BoardText(en: "Install", fr: "Installer")
    static let updateNotesPage = BoardText(en: "Release page", fr: "Page de la version")
    static let updateHow = BoardText(
        en: "Gramatix downloads it, checks that it is signed by the same team and that macOS would open it, then replaces itself and reopens. Nothing is installed without this click.",
        fr: "Gramatix la télécharge, vérifie qu'elle est signée par la même équipe et que macOS accepterait de l'ouvrir, puis se remplace et se rouvre. Rien ne s'installe sans ce clic.")
    static let updateDownloading = BoardText(en: "Downloading…", fr: "Téléchargement…")
    static let updateChecking = BoardText(en: "Checking the signature…", fr: "Vérification de la signature…")
    static let updateReplacing = BoardText(en: "Installing, Gramatix will reopen…",
                                           fr: "Installation, Gramatix va se rouvrir…")
    static let updateLooking = BoardText(en: "Looking for a new version…",
                                         fr: "Recherche d'une nouvelle version…")
    static let updateStopped = BoardText(en: "Update stopped", fr: "Mise à jour arrêtée")
    static let updateNothingChanged = BoardText(en: "Nothing changed: {why}.",
                                                fr: "Rien n'a changé : {why}.")
    static let updateRetry = BoardText(en: "Try again", fr: "Réessayer")
    static let updateUpToDate = BoardText(en: "You are up to date.", fr: "Tu es à jour.")
    static let updateNotInstalled = BoardText(
        en: "This copy runs from Xcode, not from Applications, so there is nothing to replace.",
        fr: "Cette copie tourne depuis Xcode, pas depuis Applications : il n'y a rien à remplacer.")
}
