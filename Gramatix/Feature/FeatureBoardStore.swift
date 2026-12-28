//
//  FeatureBoardStore.swift
//  Gramatix
//
//  LE TABLEAU FEATURE : CE QUE LES GENS VEULENT ENSUITE, ET À QUEL POINT.
//
//  Porté de `KVMGo/Feature/FeatureRequests.swift` le 05/12. Voir l'en-tête de
//  `FeatureCommon.swift` pour ce qui change entre iOS et macOS.
//
//  ============================================================================
//  PARTAGÉ PAR CLOUDKIT, SANS AUCUN SERVEUR À NOUS
//  ============================================================================
//
//  Base PUBLIQUE du conteneur `iCloud.com.emm.Gramatix`. Cinq types, au nom
//  français comme dans KVM :
//
//    Demande      une demande : titre, detail, auteur (le pseudo), langue.
//                 Écrite par son auteur, seul à pouvoir la modifier.
//    Voix         un vote. Nom `voix-<demande>-<compte>`, champ `demande`.
//                 Compté par CRÉATEUR DISTINCT, que CloudKit pose et que
//                 personne ne peut falsifier : un second vote du même compte
//                 compte une fois, quelle que soit la façon dont il est fait.
//    Suite        ce que la demande est devenue, écrit par le rôle Admin seul :
//                 statut, reponse, version, fusion, epingle. Une par demande,
//                 nommée `suite-<demande>`.
//    Commentaire  une réponse sous une demande : demande, texte, auteur.
//    Signalement  demande, commentaire, raison, vise. Lu par l'Admin seul.
//
//  Les rôles, les index et le passage en production se font dans la console
//  CloudKit, pas à pas dans `CloudKit/FEATURE_CLOUDKIT.md`. Rien ici ne peut
//  s'accorder un droit que la console n'a pas donné : la liste des comptes
//  d'admin ne décide que de ce qui est AFFICHÉ.
//
//  REMPLACE LE TABLEAU LOCAL. Jusqu'au 05/12, les demandes vivaient dans
//  `UserDefaults` (`FeatureBoardService.swift`, retiré), avec quatre exemples
//  semés au premier lancement : chacun voyait son propre tableau, et personne
//  ne pouvait voter pour l'idée d'un autre. C'était un prototype d'interface,
//  pas un tableau partagé.
//

import CloudKit
import Combine
import SwiftUI

// MARK: - Ce qu'est une demande

enum FeatureStatus: String, Codable, CaseIterable, Identifiable {
    case idea, inProgress, done, declined

    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .idea:       return "lightbulb"
        case .inProgress: return "hammer"
        case .done:       return "checkmark.seal"
        case .declined:   return "xmark.circle"
        }
    }

    /// L'onglet.
    var tab: BoardText {
        switch self {
        case .idea:       return BoardText(en: "Ideas", fr: "Idées")
        case .inProgress: return BoardText(en: "In progress", fr: "En cours")
        case .done:       return BoardText(en: "Done", fr: "Faites")
        case .declined:   return BoardText(en: "Not possible", fr: "Pas possible")
        }
    }

    /// L'étiquette sur une demande.
    var badge: BoardText {
        switch self {
        case .idea:       return BoardText(en: "Idea", fr: "Idée")
        case .inProgress: return BoardText(en: "In progress", fr: "En cours")
        case .done:       return BoardText(en: "Done", fr: "Faite")
        case .declined:   return BoardText(en: "Not possible", fr: "Pas possible")
        }
    }

    /// La couleur de l'étiquette, celle des pastilles de la barre des sections.
    var tint: Color {
        switch self {
        case .idea:       return .blue
        case .inProgress: return .orange
        case .done:       return .green
        case .declined:   return .secondary
        }
    }
}

struct FeatureRequest: Identifiable, Hashable {
    /// Le nom de la fiche dans CloudKit.
    let id: String
    var title: String
    var detail: String
    /// Le pseudo sous lequel elle a été publiée. Jamais un nom, jamais une adresse.
    var author: String
    /// Le compte qui l'a écrite selon CloudKit, pour le masquage. Opaque, jamais affiché.
    var creator: String
    var posted: Date
    var status: FeatureStatus = .idea
    /// La réponse de Gramatix, écrite par l'admin.
    var answer: String = ""
    /// La version où elle est arrivée, une fois faite.
    var version: String = ""
    /// Posée quand elle a été fusionnée dans une autre.
    var mergedInto: String?
    var votes: Int = 0
    var voted = false
    var isMine = false
    /// Écrite par le compte d'Emm, et marquée comme telle. Décidé d'après le
    /// compte que CloudKit donne pour auteur, jamais d'après le pseudo :
    /// personne ne peut obtenir le sceau en choisissant un nom.
    var isOfficial = false
    var comments: Int = 0
    /// Épinglée en tête par l'admin, à cette heure (secondes depuis 1970) ;
    /// 0 sinon. La plus récemment épinglée passe devant.
    var pinned: Int = 0
}

/// Un commentaire sous une demande. Mêmes règles que la demande.
struct FeatureComment: Identifiable, Hashable {
    let id: String
    let request: String
    var text: String
    var author: String
    var creator: String
    var posted: Date
    var isMine = false
    var isOfficial = false
}

/// Un signalement, tel que l'admin le voit.
struct FeatureFlag: Identifiable, Hashable {
    let id: String
    let request: String
    let reason: String
    let target: String
    let sent: Date
    /// Le commentaire signalé, vide quand c'est la demande.
    var comment: String = ""
}

enum FeatureSort: String, CaseIterable, Identifiable {
    case top, recent
    var id: String { rawValue }
    var title: BoardText {
        switch self {
        case .top:    return BoardPhrase.top
        case .recent: return BoardPhrase.recent
        }
    }
}

// MARK: - La réserve

@MainActor
final class FeatureBoardStore: ObservableObject {

    /// UN SEUL EXEMPLAIRE, ET `BoardHandle` DIT POURQUOI. Le renommage du pseudo
    /// a besoin de savoir si ce compte est admin, sans avoir de vue sous la
    /// main. Le conteneur de services tient ce même exemplaire.
    static let shared = FeatureBoardStore()

    @Published private(set) var requests: [FeatureRequest] = []
    @Published private(set) var flags: [FeatureFlag] = []
    /// Les commentaires de chaque demande, du plus ancien au plus récent, comme
    /// se lit une discussion.
    @Published private(set) var comments: [String: [FeatureComment]] = [:]
    @Published private(set) var loading = false
    /// Ce qui a échoué en dernier, en mots pour l'écran. Nil quand tout va.
    @Published private(set) var problem: String?
    /// Cette personne peut elle publier et voter : connectée à iCloud.
    @Published private(set) var canPost = false
    /// Le nom de fiche de ce compte, une fois connu.
    @Published private(set) var me: String?

    var isAdmin: Bool { BoardAdmin.isAdmin(me) }

    private enum Kind {
        static let request = "Demande"
        static let vote = "Voix"
        static let verdict = "Suite"
        static let flag = "Signalement"
        static let comment = "Commentaire"
    }

    private var db: CKDatabase { BoardCloud.publicDB }

    private init() {}

    // MARK: Lire

    /// Tout, à neuf. Appelé à l'ouverture de l'onglet et sur Actualiser.
    ///
    /// DANS UNE TÂCHE À ELLE, ET LE JOURNAL DE SILIM DIT POURQUOI. Une lecture
    /// lancée par `.task` tourne dans une tâche que SwiftUI possède, et que
    /// SwiftUI annule dès que la vue qui la porte est redessinée, ce que
    /// `loading` provoque lui même. CloudKit arrêtait alors chaque requête en
    /// route, `CKError 20 … was cancelled`, et le tableau disait iCloud
    /// injoignable quand iCloud n'avait rien dit de mal.
    func refresh() async {
        await Task { await self.load() }.value
    }

    private func load() async {
        // SANS LE DROIT CLOUDKIT, ON NE TOUCHE À RIEN. Le premier appel à
        // `CKContainer` tuerait le processus, voir `BoardCloud.isEntitled`.
        guard BoardCloud.isEntitled else {
            problem = bt(BoardPhrase.noEntitlement)
            canPost = false
            return
        }
        guard !loading else { return }
        loading = true
        defer { loading = false }

        let status = try? await BoardCloud.container.accountStatus()
        canPost = status == .available
        if canPost { await resolveMe() }

        do {
            let asked = try await all(Kind.request)
            let votes = try await all(Kind.vote)
            let verdicts = try await all(Kind.verdict)
            // LES COMMENTAIRES NE FONT JAMAIS ÉCHOUER LE TABLEAU. Tant que le
            // type n'est pas déployé en Production, sa lecture est refusée : le
            // tableau s'affiche quand même, sans discussion.
            var said: [CKRecord] = []
            do { said = try await all(Kind.comment) } catch {
                featureLog("commentaires illisibles, \(BoardCloud.describe(error))")
            }
            requests = build(asked, votes, verdicts)
            comments = buildComments(said)
            for i in requests.indices { requests[i].comments = comments[requests[i].id]?.count ?? 0 }
            readVotes = votes
            readComments = said
            if isAdmin {
                flags = (try? await all(Kind.flag))?.map(flag) ?? []
                await sweepOrphans(asked: asked, votes: votes + said, verdicts: verdicts)
            }
            problem = nil
            featureLog("\(requests.count) demande(s), \(votes.count) vote(s), "
                       + "\(verdicts.count) réponse(s), \(said.count) commentaire(s), "
                       + "\(flags.count) signalement(s) vus par l'admin")
        } catch {
            if BoardCloud.cancelled(error) {
                featureLog("une lecture a été abandonnée, rien d'affiché")
                return
            }
            problem = bt(BoardPhrase.offline)
            featureLog("lecture ratée, \(BoardCloud.describe(error))")
        }
    }

    /// Toutes les fiches d'un type, page après page. Un type que personne n'a
    /// encore écrit n'existe pas dans la base : c'est une liste vide, pas un
    /// échec.
    private func all(_ type: String) async throws -> [CKRecord] {
        let query = CKQuery(recordType: type, predicate: NSPredicate(value: true))
        var found: [CKRecord] = []
        do {
            // 200 par page, le plafond que CloudKit accepte sans broncher.
            var (page, cursor) = try await db.records(matching: query, resultsLimit: 200)
            while true {
                for (_, result) in page { if case .success(let r) = result { found.append(r) } }
                guard let next = cursor else { break }
                (page, cursor) = try await db.records(continuingMatchFrom: next, resultsLimit: 200)
            }
        } catch let error as CKError where error.code == .unknownItem {
            return []
        }
        return found
    }

    /// Les demandes, avec leurs votes comptés par personne distincte et ce
    /// qu'elles sont devenues, moins ce que cette personne a masqué.
    private func build(_ asked: [CKRecord], _ votes: [CKRecord],
                       _ verdicts: [CKRecord]) -> [FeatureRequest] {
        // « Moi » est une seule clé quelle que soit la façon dont CloudKit me
        // nomme : mes propres fiches reviennent avec le nom générique, celles
        // des autres avec le vrai.
        var voters: [String: Set<String>] = [:]
        for v in votes {
            guard let on = v["demande"] as? String else { continue }
            voters[on, default: []].insert(isMe(v.creatorUserRecordID) ? "me" : (v.creatorUserRecordID?.recordName ?? ""))
        }
        var after: [String: CKRecord] = [:]
        for s in verdicts { if let on = s["demande"] as? String { after[on] = s } }

        var made: [FeatureRequest] = asked.map { r in
            let id = r.recordID.recordName
            var item = FeatureRequest(
                id: id,
                title: r["titre"] as? String ?? "",
                detail: r["detail"] as? String ?? "",
                author: r["auteur"] as? String ?? "",
                creator: r.creatorUserRecordID?.recordName ?? "",
                posted: r.creationDate ?? Date())
            item.isMine = isMe(r.creatorUserRecordID)
            item.isOfficial = isOfficial(r.creatorUserRecordID)
            if let s = after[id] {
                item.status = FeatureStatus(rawValue: s["statut"] as? String ?? "") ?? .idea
                item.answer = s["reponse"] as? String ?? ""
                item.version = s["version"] as? String ?? ""
                let into = s["fusion"] as? String ?? ""
                item.pinned = (s["epingle"] as? NSNumber)?.intValue ?? 0
                item.mergedInto = into.isEmpty ? nil : into
            }
            return item
        }
        // Une demande fusionnée passe ses votants à l'autre, comptés une fois.
        for item in made {
            guard let into = item.mergedInto else { continue }
            voters[into, default: []].formUnion(voters[item.id] ?? [])
        }
        for i in made.indices {
            let set = voters[made[i].id] ?? []
            made[i].votes = set.count
            made[i].voted = set.contains("me")
        }
        let hidden = Set(UserDefaults.standard.stringArray(forKey: Self.hiddenKey) ?? [])
        let blocked = Set(UserDefaults.standard.stringArray(forKey: Self.blockedKey) ?? [])
        return made.filter { item in
            item.mergedInto == nil && !hidden.contains(item.id)
                && (item.isMine || !blocked.contains(item.creator))
                && !item.title.isEmpty
        }
    }

    /// Un compte est il celui de l'admin : listé par nom, ou le compte de cette
    /// machine quand celui ci est listé (CloudKit nomme nos propres fiches d'un
    /// nom générique). Volontairement PAS `isAdmin`, vrai dans toute build
    /// lancée depuis Xcode : le sceau dit qui a écrit, pas qui tient le Mac.
    private func isOfficial(_ id: CKRecord.ID?) -> Bool {
        guard let name = id?.recordName else { return false }
        if BoardAdmin.accounts.contains(name) { return true }
        guard name == CKCurrentUserDefaultName, let me else { return false }
        return BoardAdmin.accounts.contains(me)
    }

    private func isMe(_ id: CKRecord.ID?) -> Bool {
        guard let name = id?.recordName else { return false }
        return name == CKCurrentUserDefaultName || (me != nil && name == me)
    }

    private func flag(_ r: CKRecord) -> FeatureFlag {
        FeatureFlag(id: r.recordID.recordName,
                    request: r["demande"] as? String ?? "",
                    reason: r["raison"] as? String ?? "",
                    target: r["vise"] as? String ?? "",
                    sent: r.creationDate ?? Date(),
                    comment: r["commentaire"] as? String ?? "")
    }

    /// Les commentaires par demande, moins ce que cette personne a masqué ou
    /// bloqué, du plus ancien au plus récent.
    private func buildComments(_ said: [CKRecord]) -> [String: [FeatureComment]] {
        let hidden = Set(UserDefaults.standard.stringArray(forKey: Self.hiddenCommentsKey) ?? [])
        let blocked = Set(UserDefaults.standard.stringArray(forKey: Self.blockedKey) ?? [])
        var out: [String: [FeatureComment]] = [:]
        for r in said {
            guard let on = r["demande"] as? String else { continue }
            var c = FeatureComment(id: r.recordID.recordName, request: on,
                                   text: r["texte"] as? String ?? "",
                                   author: r["auteur"] as? String ?? "",
                                   creator: r.creatorUserRecordID?.recordName ?? "",
                                   posted: r.creationDate ?? Date())
            c.isMine = isMe(r.creatorUserRecordID)
            c.isOfficial = isOfficial(r.creatorUserRecordID)
            guard !c.text.isEmpty, !hidden.contains(c.id),
                  c.isMine || !blocked.contains(c.creator) else { continue }
            out[on, default: []].append(c)
        }
        for k in out.keys { out[k]?.sort { $0.posted < $1.posted } }
        return out
    }

    // MARK: Publier

    /// Trois par jour depuis une machine : assez pour qui a des idées, trop peu
    /// pour noyer un tableau.
    private static let postsKey = "gramatix.features.posted"
    private static let perDay = 3

    var postsLeftToday: Int {
        let stamps = (UserDefaults.standard.array(forKey: Self.postsKey) as? [Double]) ?? []
        // 86 400 secondes, un jour glissant.
        let recent = stamps.filter { Date().timeIntervalSince1970 - $0 < 86_400 }
        return max(0, Self.perDay - recent.count)
    }

    /// A-t-on déjà publié quelque chose depuis cette machine ? Sert à ne lire le
    /// tableau au lancement que pour qui a de quoi y suivre une réponse.
    var hasEverPosted: Bool {
        !((UserDefaults.standard.array(forKey: Self.postsKey) as? [Double]) ?? []).isEmpty
    }

    /// Nil quand c'est publié, sinon pourquoi pas, en mots pour l'écran.
    func submit(title: String, detail: String) async -> String? {
        let head = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let body = detail.trimmingCharacters(in: .whitespacesAndNewlines)
        guard canPost else { return bt(BoardPhrase.signIn) }
        guard head.count >= 4 else { return bt(BoardPhrase.tooShort) }
        guard BoardFilter.accepts(head), BoardFilter.accepts(body),
              BoardFilter.accepts(BoardHandle.current) else { return bt(BoardPhrase.refused) }
        guard postsLeftToday > 0 else { return bt(BoardPhrase.limit) }

        let id = "demande-" + UUID().uuidString
        let record = CKRecord(recordType: Kind.request, recordID: CKRecord.ID(recordName: id))
        // 90 signes de titre et 800 de texte : un titre tient en trois lignes de
        // carte, un texte en un écran.
        record["titre"] = String(head.prefix(90))
        record["detail"] = String(body.prefix(800))
        record["auteur"] = BoardHandle.current
        record["langue"] = (Locale.current.language.languageCode?.identifier ?? "en")
        do {
            try await write(saving: [record])
        } catch {
            featureLog("publication ratée, \(BoardCloud.describe(error))")
            return bt(BoardPhrase.offline)
        }
        var stamps = (UserDefaults.standard.array(forKey: Self.postsKey) as? [Double]) ?? []
        stamps.append(Date().timeIntervalSince1970)
        UserDefaults.standard.set(Array(stamps.suffix(10)), forKey: Self.postsKey)

        var made = FeatureRequest(id: id, title: String(head.prefix(90)), detail: String(body.prefix(800)),
                                  author: BoardHandle.current, creator: CKCurrentUserDefaultName,
                                  posted: Date())
        made.isMine = true
        made.isOfficial = me.map { BoardAdmin.accounts.contains($0) } ?? false
        requests.insert(made, at: 0)
        featureLog("publiée « \(head.prefix(40)) »")
        // Son propre vote, ce que tout le monde attend : on l'a demandée.
        await vote(made)
        return nil
    }

    // ========================================================================
    // REPRENDRE CE QU'ON A PUBLIÉ
    // ========================================================================
    //
    // Chacun peut reprendre sa demande : elle est à lui, et le droit européen à
    // l'effacement le dit aussi. Ce qui change, c'est la manière, une fois que
    // la demande a sa propre vie. Une demande pour laquelle personne d'autre
    // n'a voté, encore une idée et sans réponse, est supprimée. Une demande que
    // d'autres ont votée, ou à laquelle Emm a répondu, porte leurs votes et sa
    // feuille de route : son auteur en retire donc son NOM, et elle reste sur
    // le tableau comme Anonyme.

    /// L'auteur peut il la supprimer, plutôt que seulement en retirer son nom ?
    func canDelete(_ request: FeatureRequest) -> Bool {
        let others = request.votes - (request.voted ? 1 : 0)
        return request.status == .idea && others == 0 && request.answer.isEmpty
    }

    /// Reprend sa propre demande, et son vote avec.
    func delete(_ request: FeatureRequest) async {
        var gone = [CKRecord.ID(recordName: request.id)]
        if let me { gone.append(CKRecord.ID(recordName: "voix-\(request.id)-\(me)")) }
        do {
            try await write(deleting: gone)
            requests.removeAll { $0.id == request.id }
            featureLog("supprimée « \(request.title.prefix(40)) »")
        } catch {
            problem = bt(BoardPhrase.offline)
            featureLog("suppression ratée, \(BoardCloud.describe(error))")
        }
    }

    /// Retire son nom de sa propre demande ; la demande reste.
    func unsign(_ request: FeatureRequest) async {
        let record = CKRecord(recordType: Kind.request, recordID: CKRecord.ID(recordName: request.id))
        record["auteur"] = ""
        do {
            // Seul le nom part : le titre et le texte restent tels quels.
            try await write(saving: [record], policy: .changedKeys)
            if let i = requests.firstIndex(where: { $0.id == request.id }) { requests[i].author = "" }
            featureLog("nom retiré de « \(request.title.prefix(40)) »")
        } catch {
            problem = bt(BoardPhrase.offline)
            featureLog("retrait du nom raté, \(BoardCloud.describe(error))")
        }
    }

    // MARK: Commenter

    /// 20 par jour depuis une machine : une vraie discussion, pas un flot.
    private static let commentsKey = "gramatix.features.commented"
    private static let commentsPerDay = 20
    private static let hiddenCommentsKey = "gramatix.features.hiddenComments"

    var commentsLeftToday: Int {
        let stamps = (UserDefaults.standard.array(forKey: Self.commentsKey) as? [Double]) ?? []
        let recent = stamps.filter { Date().timeIntervalSince1970 - $0 < 86_400 }
        return max(0, Self.commentsPerDay - recent.count)
    }

    /// Nil quand c'est publié, sinon pourquoi pas, en mots pour l'écran.
    func comment(on request: FeatureRequest, text: String) async -> String? {
        let body = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard canPost else { return bt(BoardPhrase.signIn) }
        guard body.count >= 2 else { return bt(BoardPhrase.commentTooShort) }
        guard BoardFilter.accepts(body),
              BoardFilter.accepts(BoardHandle.current) else { return bt(BoardPhrase.refused) }
        guard commentsLeftToday > 0 else { return bt(BoardPhrase.commentLimit) }

        let id = "commentaire-" + UUID().uuidString
        let record = CKRecord(recordType: Kind.comment, recordID: CKRecord.ID(recordName: id))
        record["demande"] = request.id
        // 500 signes : un paragraphe, ce qu'un commentaire lit d'un coup.
        record["texte"] = String(body.prefix(500))
        record["auteur"] = BoardHandle.current
        do {
            try await write(saving: [record])
        } catch {
            featureLog("commentaire raté, \(BoardCloud.describe(error))")
            return bt(BoardPhrase.offline)
        }
        var stamps = (UserDefaults.standard.array(forKey: Self.commentsKey) as? [Double]) ?? []
        stamps.append(Date().timeIntervalSince1970)
        UserDefaults.standard.set(Array(stamps.suffix(Self.commentsPerDay)), forKey: Self.commentsKey)

        var made = FeatureComment(id: id, request: request.id, text: String(body.prefix(500)),
                                  author: BoardHandle.current, creator: CKCurrentUserDefaultName,
                                  posted: Date())
        made.isMine = true
        made.isOfficial = me.map { BoardAdmin.accounts.contains($0) } ?? false
        comments[request.id, default: []].append(made)
        recountComments(request.id)
        featureLog("commentaire sous « \(request.title.prefix(40)) »")
        return nil
    }

    /// Son propre commentaire, ou n'importe lequel pour l'admin.
    func canRemove(_ c: FeatureComment) -> Bool { c.isMine || isAdmin }

    /// Retire un commentaire pour tout le monde, et ses signalements.
    func removeComment(_ c: FeatureComment) async {
        let theirs = flags.filter { $0.comment == c.id }.map { CKRecord.ID(recordName: $0.id) }
        do {
            try await write(deleting: [CKRecord.ID(recordName: c.id)] + theirs)
            comments[c.request]?.removeAll { $0.id == c.id }
            flags.removeAll { $0.comment == c.id }
            recountComments(c.request)
            featureLog("commentaire retiré" + (c.isMine ? "" : " par l'admin"))
        } catch {
            problem = c.isMine ? bt(BoardPhrase.offline) : bt(BoardPhrase.notAdmin)
            featureLog("retrait de commentaire refusé, \(BoardCloud.describe(error))")
        }
    }

    /// Signale un commentaire à l'admin et le masque aussitôt pour soi.
    func report(_ c: FeatureComment, reason: String) async {
        hide(c)
        guard canPost, let me else { return }
        let record = CKRecord(recordType: Kind.flag,
                              recordID: CKRecord.ID(recordName: "signal-\(c.id)-\(me)"))
        record["demande"] = c.request
        record["commentaire"] = c.id
        record["raison"] = String(reason.prefix(300))
        record["vise"] = c.creator
        do {
            try await write(saving: [record])
            featureLog("commentaire signalé")
        } catch {
            featureLog("signalement de commentaire raté, \(BoardCloud.describe(error))")
        }
    }

    func hide(_ c: FeatureComment) {
        var hidden = UserDefaults.standard.stringArray(forKey: Self.hiddenCommentsKey) ?? []
        hidden.append(c.id)
        UserDefaults.standard.set(hidden, forKey: Self.hiddenCommentsKey)
        comments[c.request]?.removeAll { $0.id == c.id }
        recountComments(c.request)
    }

    /// Tout ce que l'auteur de ce commentaire a écrit, demandes comprises.
    func block(_ c: FeatureComment) {
        guard !c.creator.isEmpty else { return }
        var blocked = UserDefaults.standard.stringArray(forKey: Self.blockedKey) ?? []
        blocked.append(c.creator)
        UserDefaults.standard.set(blocked, forKey: Self.blockedKey)
        requests.removeAll { !$0.isMine && $0.creator == c.creator }
        for k in comments.keys {
            comments[k]?.removeAll { !$0.isMine && $0.creator == c.creator }
            recountComments(k)
        }
        featureLog("tout un auteur masqué, depuis un commentaire")
    }

    private func recountComments(_ request: String) {
        if let i = requests.firstIndex(where: { $0.id == request }) {
            requests[i].comments = comments[request]?.count ?? 0
        }
    }

    // MARK: Voter

    /// Un vote, ou un vote repris. Montré tout de suite, et remis en place si
    /// CloudKit refuse.
    func vote(_ request: FeatureRequest) async {
        guard canPost, let me, let i = requests.firstIndex(where: { $0.id == request.id }) else { return }
        let giving = !requests[i].voted
        requests[i].voted = giving
        requests[i].votes += giving ? 1 : -1
        let name = CKRecord.ID(recordName: "voix-\(request.id)-\(me)")
        do {
            if giving {
                let record = CKRecord(recordType: Kind.vote, recordID: name)
                record["demande"] = request.id
                try await write(saving: [record])
            } else {
                try await write(deleting: [name])
            }
            featureLog("\(giving ? "vote pour" : "vote repris sur") « \(request.title.prefix(40)) »")
        } catch {
            if let j = requests.firstIndex(where: { $0.id == request.id }) {
                requests[j].voted = !giving
                requests[j].votes += giving ? -1 : 1
            }
            problem = bt(BoardPhrase.offline)
            featureLog("vote raté, \(BoardCloud.describe(error))")
        }
    }

    // MARK: Signaler et masquer

    private static let hiddenKey = "gramatix.features.hidden"
    private static let blockedKey = "gramatix.features.blocked"

    /// Envoie un signalement à l'admin et masque aussitôt la demande pour cette
    /// personne : personne ne doit continuer à voir ce qu'il a signalé.
    func report(_ request: FeatureRequest, reason: String) async {
        hide(request)
        guard canPost, let me else { return }
        let record = CKRecord(recordType: Kind.flag,
                              recordID: CKRecord.ID(recordName: "signal-\(request.id)-\(me)"))
        record["demande"] = request.id
        // 300 signes : une raison, pas une plainte.
        record["raison"] = String(reason.prefix(300))
        record["vise"] = request.creator
        do {
            try await write(saving: [record])
            featureLog("signalée « \(request.title.prefix(40)) »")
        } catch {
            featureLog("signalement raté, \(BoardCloud.describe(error))")
        }
    }

    func hide(_ request: FeatureRequest) {
        var hidden = UserDefaults.standard.stringArray(forKey: Self.hiddenKey) ?? []
        hidden.append(request.id)
        UserDefaults.standard.set(hidden, forKey: Self.hiddenKey)
        requests.removeAll { $0.id == request.id }
    }

    /// Tout ce que cette personne a écrit, parti de ce tableau pour de bon.
    func block(_ request: FeatureRequest) {
        guard !request.creator.isEmpty else { return }
        var blocked = UserDefaults.standard.stringArray(forKey: Self.blockedKey) ?? []
        blocked.append(request.creator)
        UserDefaults.standard.set(blocked, forKey: Self.blockedKey)
        requests.removeAll { !$0.isMine && $0.creator == request.creator }
        featureLog("tout un auteur masqué")
    }

    // MARK: Le côté de l'admin

    /// Statut, réponse, version, fusion et épingle, en une fiche par demande.
    /// Refusé par CloudKit à quiconque n'a pas le rôle Admin.
    func decide(_ request: FeatureRequest, status: FeatureStatus? = nil, answer: String? = nil,
                version: String? = nil, mergeInto: String? = nil, pin: Bool? = nil) async {
        guard let i = requests.firstIndex(where: { $0.id == request.id }) else { return }
        var item = requests[i]
        if let status { item.status = status }
        if let answer { item.answer = answer }
        if let version { item.version = version }
        if let pin { item.pinned = pin ? Int(Date().timeIntervalSince1970) : 0 }
        let record = CKRecord(recordType: Kind.verdict,
                              recordID: CKRecord.ID(recordName: "suite-\(request.id)"))
        record["demande"] = request.id
        record["statut"] = item.status.rawValue
        record["reponse"] = item.answer
        record["version"] = item.version
        record["fusion"] = mergeInto ?? ""
        // Le champ ne part que s'il sert : tant que le schéma n'a pas `epingle`
        // en Production, une Suite qui le porterait y serait refusée, et changer
        // un statut doit continuer de marcher.
        if pin != nil || item.pinned != 0 { record["epingle"] = item.pinned }
        do {
            try await write(saving: [record])
            if mergeInto != nil {
                await refresh()
            } else if let j = requests.firstIndex(where: { $0.id == request.id }) {
                requests[j] = item
            }
            featureLog("l'admin a passé « \(request.title.prefix(40)) » à \(item.status.rawValue)"
                       + (mergeInto == nil ? "" : ", fusionnée")
                       + (pin == nil ? "" : (pin == true ? ", épinglée en tête" : ", désépinglée")))
        } catch {
            problem = bt(BoardPhrase.notAdmin)
            featureLog("écriture d'admin refusée, \(BoardCloud.describe(error))")
        }
    }

    /// Retire une demande du tableau pour tout le monde, et tout ce qui pend
    /// après elle.
    ///
    /// SES VOTES, SA SUITE ET SES COMMENTAIRES PARTENT AVEC ELLE. Sur KVM, un
    /// retrait qui ne supprimait que la demande et ses signalements a laissé
    /// derrière lui un vote et une Suite que plus rien n'affichait et que
    /// personne n'aurait jamais retirés. Les votes viennent de la dernière
    /// lecture ; un vote donné depuis est ramassé par `sweepOrphans`.
    func remove(_ request: FeatureRequest) async {
        let theirs = flags.filter { $0.request == request.id }.map { CKRecord.ID(recordName: $0.id) }
        let itsVotes = readVotes.filter { ($0["demande"] as? String) == request.id }.map(\.recordID)
        let itsVerdict = CKRecord.ID(recordName: "suite-\(request.id)")
        let itsComments = readComments.filter { ($0["demande"] as? String) == request.id }.map(\.recordID)
        do {
            try await write(deleting: [CKRecord.ID(recordName: request.id)] + theirs + itsVotes
                                      + [itsVerdict] + itsComments)
            comments[request.id] = nil
            requests.removeAll { $0.id == request.id }
            flags.removeAll { $0.request == request.id }
            featureLog("l'admin a retiré « \(request.title.prefix(40)) »")
        } catch {
            problem = bt(BoardPhrase.notAdmin)
            featureLog("retrait d'admin refusé, \(BoardCloud.describe(error))")
        }
    }

    /// Les votes de la dernière lecture, gardés pour que le retrait d'une
    /// demande emporte les siens. Voir `remove`.
    private var readVotes: [CKRecord] = []
    /// Les commentaires de la dernière lecture, pour la même raison.
    private var readComments: [CKRecord] = []

    /// LE MÉNAGE DE L'ADMIN, À CHAQUE LECTURE.
    ///
    /// Un vote ou une Suite dont la demande n'existe plus ne s'affiche nulle
    /// part et ne part jamais tout seul. L'admin, qui a le droit d'écrire sur
    /// les deux types, les retire à sa lecture suivante.
    ///
    /// UNE HEURE D'ÂGE AU MOINS, ET C'EST UNE PRUDENCE, PAS UNE MESURE. La
    /// requête de la base publique s'appuie sur un index qui peut être en
    /// retard sur une écriture toute fraîche : une demande publiée à l'instant
    /// peut manquer à la liste alors que son vote, lui, y est déjà. Sans cette
    /// borne, le ménage effacerait ce vote. Une heure dépasse de loin ce
    /// retard, qui se compte en secondes.
    private func sweepOrphans(asked: [CKRecord], votes: [CKRecord], verdicts: [CKRecord]) async {
        let alive = Set(asked.map(\.recordID.recordName))
        let anHourAgo = Date().addingTimeInterval(-3600)
        let orphans = (votes + verdicts).filter { r in
            guard let on = r["demande"] as? String, !alive.contains(on) else { return false }
            return (r.creationDate ?? .distantFuture) < anHourAgo
        }
        guard !orphans.isEmpty else { return }
        do {
            try await write(deleting: orphans.map(\.recordID))
            readVotes.removeAll { r in orphans.contains { $0.recordID == r.recordID } }
            featureLog("ménage de l'admin, \(orphans.count) fiche(s) orpheline(s) retirée(s)")
        } catch {
            featureLog("ménage de l'admin refusé, \(BoardCloud.describe(error))")
        }
    }

    /// Un signalement vu et écarté : la demande reste, le signalement part.
    func dismiss(_ flag: FeatureFlag) async {
        do {
            try await write(deleting: [CKRecord.ID(recordName: flag.id)])
            flags.removeAll { $0.id == flag.id }
        } catch {
            problem = bt(BoardPhrase.notAdmin)
            featureLog("écartement d'un signalement refusé, \(BoardCloud.describe(error))")
        }
    }

    // MARK: Trier et filtrer, qui sont les questions de la vue

    func list(sort: FeatureSort, status: FeatureStatus, mineOnly: Bool) -> [FeatureRequest] {
        let kept = requests.filter { $0.status == status && (!mineOnly || $0.isMine || $0.voted) }
        // Les épinglées d'abord, la plus récemment épinglée devant, puis les
        // autres dans l'ordre choisi.
        let head = kept.filter { $0.pinned > 0 }.sorted { $0.pinned > $1.pinned }
        let rest = kept.filter { $0.pinned == 0 }
        switch sort {
        case .top:    return head + rest.sorted { $0.votes == $1.votes ? $0.posted > $1.posted : $0.votes > $1.votes }
        case .recent: return head + rest.sorted { $0.posted > $1.posted }
        }
    }

    func count(_ status: FeatureStatus) -> Int {
        requests.reduce(0) { $0 + ($1.status == status ? 1 : 0) }
    }

    /// Les demandes qui ressemblent à ce qu'on tape : des mots en commun,
    /// accents et casse à part, sans les mots courts ni les plus courants.
    func similar(to text: String) -> [FeatureRequest] {
        let asked = Self.words(text)
        guard asked.count >= 1, text.count >= 4 else { return [] }
        let needed = max(1, min(2, asked.count))
        var scored: [(request: FeatureRequest, shared: Int)] = []
        for request in requests {
            let shared = Self.words(request.title).intersection(asked).count
            if shared >= needed { scored.append((request, shared)) }
        }
        scored.sort { a, b in
            if a.shared != b.shared { return a.shared > b.shared }
            return a.request.votes > b.request.votes
        }
        // Trois au plus : au delà, la liste cache le champ qu'on remplit.
        return scored.prefix(3).map { $0.request }
    }

    private static let common: Set<String> = [
        "the", "and", "for", "with", "that", "this", "les", "des", "pour", "avec",
        "une", "dans", "qui", "que", "sur", "pas", "plus", "est", "add", "ajouter",
        "gramatix", "mac", "carte", "card",
    ]

    private static func words(_ text: String) -> Set<String> {
        let folded = text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        return Set(folded.components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { $0.count >= 3 && !common.contains($0) })
    }

    // MARK: Ce que l'admin n'a pas encore vu

    private static let adminSeenKey = "gramatix.features.adminSeen"
    private(set) var adminSeen = UserDefaults.standard.double(forKey: FeatureBoardStore.adminSeenKey)

    /// Demandes et commentaires d'AUTRES comptes arrivés depuis la dernière
    /// visite du tableau. Sert la pastille de l'onglet.
    var adminNew: Int {
        guard isAdmin else { return 0 }
        let seen = Date(timeIntervalSince1970: adminSeen)
        let asked = requests.filter { !$0.isMine && !$0.isOfficial && $0.posted > seen }.count
        let said = comments.values.joined().filter { !$0.isMine && !$0.isOfficial && $0.posted > seen }.count
        return asked + said
    }

    func markAdminSeen() {
        adminSeen = Date().timeIntervalSince1970
        UserDefaults.standard.set(adminSeen, forKey: Self.adminSeenKey)
    }

    // MARK: Les réponses d'Emm à mes demandes

    private static let replySeenKey = "gramatix.features.replySeen"
    private(set) var replySeen = UserDefaults.standard.dictionary(forKey: FeatureBoardStore.replySeenKey) as? [String: String] ?? [:]
    /// Une demande sans aucune suite : rien à signaler.
    private static let blankReply = "\(FeatureStatus.idea.rawValue)||0"

    private func replySignature(_ request: FeatureRequest) -> String {
        let official = comments[request.id]?.filter(\.isOfficial).count ?? 0
        return "\(request.status.rawValue)|\(request.answer)|\(official)"
    }

    /// Mes demandes avec une suite de l'admin pas encore vue.
    var repliesUnread: Int {
        requests.filter { $0.isMine && replySignature($0) != (replySeen[$0.id] ?? Self.blankReply) }.count
    }

    func markRepliesSeen() {
        for request in requests where request.isMine { replySeen[request.id] = replySignature(request) }
        UserDefaults.standard.set(replySeen, forKey: Self.replySeenKey)
    }

    /// Au lancement. L'admin lit le tableau pour sa boîte ; quelqu'un d'autre le
    /// lit seulement s'il a déjà proposé quelque chose, pour voir si Emm a
    /// répondu. Les autres ne paient aucune requête.
    func checkQuietly() async {
        guard BoardCloud.isEntitled else { return }
        await resolveMe()
        guard isAdmin || hasEverPosted else { return }
        await refresh()
    }

    /// LE SEUL ENDROIT QUI DEMANDE SON NOM AU COMPTE, ET C'EST LUI QUI L'ÉCRIT.
    ///
    /// Il y en avait deux, et ils se marchaient dessus (28/12). `checkQuietly`
    /// tourne au lancement de l'application et posait `me` sans rien dire ;
    /// `load`, qui écrivait la ligne de journal, trouvait alors `me` déjà
    /// rempli et sautait l'écriture. La ligne « ce compte iCloud est _xxxx »
    /// n'apparaissait donc JAMAIS, alors que l'étape 4 de
    /// `CloudKit/FEATURE_CLOUDKIT.md` demande précisément de la relever pour se
    /// donner le rôle Admin dans la console. Un seul chemin, une seule ligne,
    /// écrite la première fois que le nom est connu.
    @discardableResult
    private func resolveMe() async -> String? {
        guard BoardCloud.isEntitled else { return nil }
        if let me { return me }
        guard (try? await BoardCloud.container.accountStatus()) == .available else { return nil }
        guard let name = try? await BoardCloud.container.userRecordID().recordName else { return nil }
        me = name
        featureLog("ce compte iCloud est \(name)")
        // ET CE QU'IL FAUT EN FAIRE, DIT SUR PLACE. Sans cette seconde ligne,
        // l'identifiant est dans le journal et sa raison d'être est dans un
        // fichier Markdown que personne n'a sous les yeux au moment où il
        // apparaît.
        if !BoardAdmin.accounts.contains(name) {
            featureLog("ce compte n'est pas dans BoardAdmin.accounts : pour tenir le tableau, "
                       + "lui donner le rôle Admin dans la console CloudKit (type Users, base "
                       + "Public) puis coller « \(name) » dans FeatureCommon.swift")
        }
        return name
    }

    // MARK: Écrire

    private func write(saving: [CKRecord] = [], deleting: [CKRecord.ID] = [],
                       policy: CKModifyRecordsOperation.RecordSavePolicy = .allKeys) async throws {
        let (saved, deleted) = try await db.modifyRecords(saving: saving, deleting: deleting,
                                                          savePolicy: policy, atomically: false)
        for (_, result) in saved { if case .failure(let error) = result { throw error } }
        for (_, result) in deleted {
            if case .failure(let error) = result {
                if (error as? CKError)?.code == .unknownItem { continue }
                throw error
            }
        }
    }
}
