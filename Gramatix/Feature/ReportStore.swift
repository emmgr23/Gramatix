//
//  ReportStore.swift
//  Gramatix
//
//  SIGNALER : UN PROBLÈME, SON JOURNAL, ET UNE DISCUSSION PRIVÉE AVEC EMM.
//
//  Porté de `KVMGo/Feature/ProblemReports.swift` le 05/12.
//
//  ============================================================================
//  PAS DANS LE TABLEAU FEATURE, ET POURQUOI
//  ============================================================================
//
//  Feature est public : tout le monde lit tout. Un journal de Gramatix porte
//  le texte que la personne a corrigé dans la journée, les modèles qu'elle
//  emploie et les adresses de ses connexions. Il ne doit être lu que par la
//  personne qui l'envoie et par Emm. D'où deux onglets, et deux jeux de droits.
//
//  ============================================================================
//  UN SEUL TYPE CLOUDKIT, « Rapport », DANS LA BASE PUBLIQUE
//  ============================================================================
//
//    Droits : `_icloud` CRÉE, `_creator` LIT et ÉCRIT, Admin LIT, CRÉE et
//    ÉCRIT. Personne d'autre ne lit, pas même un compte connecté.
//
//    LA DISCUSSION VIT DANS LA FICHE (champ `fil`, en JSON), PAS DANS UN SECOND
//    TYPE. Avec un second type, une réponse d'Emm aurait Emm pour créateur, et
//    l'auteur du rapport n'aurait pas pu la lire : le droit `_creator` ne vaut
//    que pour ce qu'on a créé soi même. Ici la personne et Emm écrivent la même
//    fiche, que les deux peuvent lire.
//
//    Champs : titre, fil, etat, corrige (la version qui corrige), appareil,
//    contexte, auteur (le pseudo de Feature), journaux (fichiers, un par
//    envoi), lignes et erreurs (du premier journal), dernier (1 : Emm a écrit
//    en dernier), derniere.
//
//    Deux écritures en même temps : la seconde reçoit « serverRecordChanged »,
//    relit la fiche et rajoute son message par dessus. Rien n'est écrasé.
//

import CloudKit
import Combine
import SwiftUI

// MARK: - Ce qu'est un rapport

enum ReportState: String, CaseIterable, Identifiable {
    case open = "ouvert", working = "encours", fixed = "corrige", closed = "ferme"
    var id: String { rawValue }

    var title: BoardText {
        switch self {
        case .open:    return BoardPhrase.stateOpen
        case .working: return BoardPhrase.stateWorking
        case .fixed:   return BoardPhrase.stateFixed
        case .closed:  return BoardPhrase.stateClosed
        }
    }

    var color: Color {
        switch self {
        case .open:    return .blue
        case .working: return .orange
        case .fixed:   return .green
        case .closed:  return .secondary
        }
    }

    var symbol: String {
        switch self {
        case .open:    return "circle"
        case .working: return "hammer"
        case .fixed:   return "checkmark.seal"
        case .closed:  return "xmark.circle"
        }
    }
}

/// Un message du fil, ou un changement d'état (texte vide, `state` posé).
struct ReportMessage: Codable, Hashable, Identifiable {
    var id: String
    var fromDev: Bool
    var text: String
    var date: Date
    /// Le journal joint à ce message : son rang dans le champ `journaux`.
    var log: Int?
    /// Un changement d'état écrit par Emm.
    var state: String?
    var fixedIn: String?
}

struct ProblemReport: Identifiable, Hashable {
    let id: String
    var title: String
    var state: ReportState
    var fixedIn: String
    var device: String
    var context: String
    var author: String
    var messages: [ReportMessage]
    /// Fichiers des journaux, déjà téléchargés par CloudKit (CKAsset.fileURL).
    var logs: [URL]
    var lines: Int
    var errors: Int
    var lastFromDev: Bool
    var last: Date
    /// Écrit depuis ce compte : il va dans « Mes signalements ».
    var authoredHere = false

    var stateLabel: String {
        state == .fixed && !fixedIn.isEmpty
            ? bt(BoardPhrase.fixedInV).replacingOccurrences(of: "{v}", with: fixedIn)
            : bt(state.title)
    }
}

// MARK: - La réserve

@MainActor
final class ReportStore: ObservableObject {

    static let shared = ReportStore()

    /// Les rapports de cette personne, le plus récent en tête.
    @Published private(set) var mine: [ProblemReport] = []
    /// Tous les rapports, pour l'Admin seul.
    @Published private(set) var inbox: [ProblemReport] = []
    @Published private(set) var loading = false
    @Published private(set) var sending = false
    @Published private(set) var problem: String?
    @Published private(set) var signedIn = false
    @Published private(set) var me: CKRecord.ID?

    /// Posé au démarrage par `ServiceContainer` : un instantané de l'état de
    /// l'application (moteur, cartes, connexions), joint à chaque rapport. Un
    /// rapport sans contexte coûte trois allers-retours pour rien.
    static var environmentProvider: () -> String = { "" }

    var isAdmin: Bool { BoardAdmin.isAdmin(me?.recordName) }

    /// Ce qui a été lu, par rapport : la date du dernier message vu.
    private var seen: [String: Double] = UserDefaults.standard.dictionary(forKey: ReportStore.seenKey) as? [String: Double] ?? [:]

    /// Rapports avec une réponse pas encore lue : la pastille de l'onglet.
    var unread: Int {
        let theirs = mine.filter { $0.lastFromDev && isUnread($0) }.count
        let toAnswer = isAdmin ? inbox.filter(awaitsDeveloper).count : 0
        return theirs + toAnswer
    }

    /// Un rapport d'un AUTRE compte, dont le dernier message n'a pas encore été
    /// lu par Emm. Sans le second test, son propre rapport tout juste écrit
    /// comptait comme une chose à traiter.
    func awaitsDeveloper(_ report: ProblemReport) -> Bool {
        !report.lastFromDev && isUnread(report) && !mine.contains { $0.id == report.id }
    }

    /// CE QUE CETTE MACHINE VIENT D'ÉCRIRE, GARDÉ À PART LE TEMPS QUE LA
    /// RECHERCHE DE CLOUDKIT LE VOIE. Mesuré sur KVM : rapport envoyé à
    /// 10:00:32.148, la recherche de 10:00:32.428 en rendait 0, celle de
    /// 10:00:57.160 en rendait 1. Sans cette réserve, la discussion ouverte
    /// juste après l'envoi disait « rapport introuvable ».
    private var written: [String: (report: ProblemReport, at: Date)] = [:]
    /// 5 minutes : dix fois les 25 s mesurées, et une recherche plus lente que
    /// ça est en panne.
    private static let writtenKeep: TimeInterval = 300

    private static let seenKey = "gramatix.reports.seen"
    private static let postedKey = "gramatix.reports.posted"
    private static let type = "Rapport"

    private var db: CKDatabase { BoardCloud.publicDB }

    private init() {}

    func isUnread(_ report: ProblemReport) -> Bool {
        report.last.timeIntervalSince1970 > (seen[report.id] ?? 0) + 0.5
    }

    func markSeen(_ report: ProblemReport) {
        seen[report.id] = report.last.timeIntervalSince1970
        UserDefaults.standard.set(seen, forKey: Self.seenKey)
    }

    func report(_ id: String) -> ProblemReport? {
        mine.first { $0.id == id } ?? inbox.first { $0.id == id }
    }

    /// Lecture discrète au lancement : seulement pour qui a déjà envoyé un
    /// rapport, ou l'Admin. Les autres ne paient aucune requête.
    func checkQuietly() async {
        guard BoardCloud.isEntitled else { return }
        let posted = UserDefaults.standard.bool(forKey: Self.postedKey)
        guard posted || BoardAdmin.isAdmin(me?.recordName) || BoardAdmin.isAdmin(nil) else { return }
        await refresh()
    }

    // MARK: Lire

    func refresh() async {
        await Task { await self.load() }.value
    }

    private func load() async {
        // Même garde que dans le tableau Feature : sans le droit CloudKit, le
        // premier appel au conteneur ferait tomber l'application.
        guard BoardCloud.isEntitled else {
            problem = bt(BoardPhrase.noEntitlement)
            signedIn = false
            return
        }
        guard !loading else { return }
        loading = true
        defer { loading = false }

        signedIn = (try? await BoardCloud.container.accountStatus()) == .available
        guard signedIn else {
            problem = bt(BoardPhrase.signIn)
            return
        }
        if me == nil { me = try? await BoardCloud.container.userRecordID() }
        guard let me else { problem = bt(BoardPhrase.offline); return }

        do {
            let predicate = NSPredicate(format: "creatorUserRecordID == %@",
                                        CKRecord.Reference(recordID: me, action: .none))
            mine = merge(try await fetch(predicate).map(build), mine: true)
            problem = nil
            reportLog("\(mine.count) signalement(s) à moi")
        } catch {
            if BoardCloud.cancelled(error) { return }
            problem = bt(BoardPhrase.offline)
            reportLog("lecture de mes signalements ratée, \(BoardCloud.describe(error))")
        }

        guard isAdmin else { return }
        do {
            inbox = merge(try await fetch(NSPredicate(value: true)).map(build), mine: false)
            reportLog("admin : \(inbox.count) signalement(s) en tout")
        } catch {
            if BoardCloud.cancelled(error) { return }
            // Une build Debug montre l'admin à tout le monde : CloudKit refuse
            // alors la lecture de tout, ce qui est la règle. Le journal le dit,
            // l'écran garde « Mes signalements ».
            reportLog("admin : lecture de tous les signalements refusée, \(BoardCloud.describe(error))")
        }
    }

    /// Les fiches lues, plus ce que cette machine vient d'écrire et que la
    /// recherche ne voit pas encore. Pour une même fiche, la version au message
    /// le plus récent gagne : une recherche en retard ne fait pas disparaître
    /// une réponse qui vient de partir.
    private func merge(_ fetched: [ProblemReport], mine isMine: Bool) -> [ProblemReport] {
        let cutoff = Date().addingTimeInterval(-Self.writtenKeep)
        written = written.filter { $0.value.at > cutoff }
        var byID = Dictionary(fetched.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        for (id, entry) in written {
            let belongs = isMine ? (mine.contains { $0.id == id } || entry.report.authoredHere) : true
            guard belongs else { continue }
            if let known = byID[id], known.last >= entry.report.last { continue }
            byID[id] = entry.report
        }
        return byID.values.sorted { $0.last > $1.last }
    }

    /// Garde la fiche que CloudKit vient de rendre après une écriture, et la
    /// montre tout de suite, sans attendre la recherche.
    private func remember(_ record: CKRecord, authoredHere: Bool) {
        var report = build(record)
        report.authoredHere = authoredHere || mine.contains { $0.id == report.id }
        written[report.id] = (report, Date())
        if report.authoredHere {
            mine.removeAll { $0.id == report.id }
            mine.insert(report, at: 0)
        }
        if isAdmin {
            inbox.removeAll { $0.id == report.id }
            inbox.insert(report, at: 0)
        }
    }

    /// Son auteur peut supprimer son rapport ; l'Admin, n'importe lequel.
    func canDelete(_ report: ProblemReport) -> Bool {
        isAdmin || mine.contains { $0.id == report.id }
    }

    /// Supprime le rapport pour tout le monde : sa fiche, et avec elle ses
    /// journaux.
    @discardableResult
    func delete(_ id: String) async -> Bool {
        do {
            _ = try await db.deleteRecord(withID: CKRecord.ID(recordName: id))
        } catch let error as CKError where error.code == .unknownItem {
            // Déjà supprimé ailleurs : le résultat voulu est atteint.
        } catch {
            problem = bt(BoardPhrase.offline)
            GramatixLog.error("signaler : suppression de \(id) refusée, \(BoardCloud.describe(error))")
            return false
        }
        written[id] = nil
        mine.removeAll { $0.id == id }
        inbox.removeAll { $0.id == id }
        seen[id] = nil
        UserDefaults.standard.set(seen, forKey: Self.seenKey)
        reportLog("signalement \(id) supprimé")
        return true
    }

    /// Une seule fiche, lue par son nom : cette lecture-là ne dépend pas des
    /// index de CloudKit, elle voit une fiche à l'instant où elle est écrite.
    func fetchOne(_ id: String) async {
        do {
            let record = try await db.record(for: CKRecord.ID(recordName: id))
            let creator = record.creatorUserRecordID?.recordName
            let mineToo = creator == CKCurrentUserDefaultName || creator == me?.recordName
            remember(record, authoredHere: mineToo)
            reportLog("fiche \(id) lue directement")
        } catch {
            if BoardCloud.cancelled(error) { return }
            reportLog("fiche \(id) illisible, \(BoardCloud.describe(error))")
        }
    }

    private func fetch(_ predicate: NSPredicate) async throws -> [CKRecord] {
        let query = CKQuery(recordType: Self.type, predicate: predicate)
        var found: [CKRecord] = []
        do {
            // 100 par page : chaque fiche porte ses fichiers, une page reste légère.
            var (page, cursor) = try await db.records(matching: query, resultsLimit: 100)
            while true {
                for (_, result) in page { if case .success(let r) = result { found.append(r) } }
                guard let next = cursor else { break }
                (page, cursor) = try await db.records(continuingMatchFrom: next, resultsLimit: 100)
            }
        } catch let error as CKError where error.code == .unknownItem {
            // Type jamais écrit : personne n'a encore rien signalé.
            return []
        }
        return found
    }

    private func build(_ r: CKRecord) -> ProblemReport {
        let fil = (r["fil"] as? String).flatMap { Self.decode($0) } ?? []
        let logs = (r["journaux"] as? [CKAsset])?.compactMap(\.fileURL) ?? []
        return ProblemReport(
            id: r.recordID.recordName,
            title: r["titre"] as? String ?? "",
            state: ReportState(rawValue: r["etat"] as? String ?? "") ?? .open,
            fixedIn: r["corrige"] as? String ?? "",
            device: r["appareil"] as? String ?? "",
            context: r["contexte"] as? String ?? "",
            author: r["auteur"] as? String ?? "",
            messages: fil,
            logs: logs,
            lines: (r["lignes"] as? NSNumber)?.intValue ?? 0,
            errors: (r["erreurs"] as? NSNumber)?.intValue ?? 0,
            lastFromDev: ((r["dernier"] as? NSNumber)?.intValue ?? 0) == 1,
            last: r["derniere"] as? Date ?? r.modificationDate ?? r.creationDate ?? Date())
    }

    // MARK: Écrire

    /// Le journal du jour, tel qu'il partira : le même en-tête que le bouton
    /// Copier de l'onglet Avancé, et l'instantané de l'application.
    func todayLog() -> (text: String, lines: Int, errors: Int) {
        let lines = LogStore.shared.lines
        let header = """
        Gramatix, journal du jour
        \(Date())
        \(Self.deviceLine())

        --- État de l'application ---
        \(Self.environmentProvider())

        --- Journal (\(lines.count) ligne(s)) ---
        """
        let text = header + "\n" + lines.joined(separator: "\n")
        // Une erreur se reconnaît à sa catégorie, celle que `GramatixLog.error`
        // écrit : « [error] ».
        let errors = lines.filter { $0.contains("[error]") }.count
        return (text, lines.count, errors)
    }

    /// Envoie un nouveau rapport. Rend son identifiant, nil si iCloud a refusé.
    func submit(text: String, attachLog: Bool, context: String) async -> String? {
        guard BoardCloud.isEntitled else { problem = bt(BoardPhrase.noEntitlement); return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !sending else { return nil }
        guard signedIn else { problem = bt(BoardPhrase.signIn); return nil }
        sending = true
        defer { sending = false }

        let id = "rapport-" + UUID().uuidString
        let log = attachLog ? todayLog() : (text: "", lines: 0, errors: 0)
        var logFile: URL?
        if attachLog {
            logFile = Self.writeTemp(Data(log.text.utf8), name: "journal-\(Self.stamp()).txt")
            guard logFile != nil else {
                problem = bt(BoardPhrase.offline)
                reportLog("le journal n'a pas pu être préparé")
                return nil
            }
        }
        let now = Date()
        let first = ReportMessage(id: UUID().uuidString, fromDev: false, text: trimmed, date: now,
                                  log: attachLog ? 0 : nil)
        let record = CKRecord(recordType: Self.type, recordID: CKRecord.ID(recordName: id))
        record["titre"] = Self.title(from: trimmed)
        record["fil"] = Self.encode([first])
        record["etat"] = ReportState.open.rawValue
        record["corrige"] = ""
        record["appareil"] = Self.deviceLine()
        record["contexte"] = context
        record["auteur"] = BoardHandle.current
        if let logFile { record["journaux"] = [CKAsset(fileURL: logFile)] }
        record["lignes"] = log.lines as NSNumber
        record["erreurs"] = log.errors as NSNumber
        record["dernier"] = 0 as NSNumber
        record["derniere"] = now

        do {
            let saved = try await db.save(record)
            remember(saved, authoredHere: true)
            UserDefaults.standard.set(true, forKey: Self.postedKey)
            reportLog("signalement envoyé : \(log.lines) ligne(s), \(log.errors) erreur(s)")
            problem = nil
            await refresh()
            return id
        } catch {
            problem = bt(BoardPhrase.offline)
            GramatixLog.error("signaler : envoi refusé, \(BoardCloud.describe(error))")
            return nil
        }
    }

    /// Ajoute un message au fil, avec le journal du moment si demandé.
    @discardableResult
    func reply(to id: String, text: String, attachLog: Bool) async -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty || attachLog else { return false }
        let fromDev = isAdmin && !mine.contains { $0.id == id }
        let logFile = attachLog
            ? Self.writeTemp(Data(todayLog().text.utf8), name: "journal-\(Self.stamp()).txt")
            : nil
        return await change(id, what: "réponse") { record in
            var fil = (record["fil"] as? String).flatMap { Self.decode($0) } ?? []
            var message = ReportMessage(id: UUID().uuidString, fromDev: fromDev, text: trimmed, date: Date())
            if let logFile {
                var assets = record["journaux"] as? [CKAsset] ?? []
                message.log = assets.count
                assets.append(CKAsset(fileURL: logFile))
                record["journaux"] = assets
            }
            fil.append(message)
            record["fil"] = Self.encode(fil)
            record["dernier"] = (fromDev ? 1 : 0) as NSNumber
            record["derniere"] = message.date
        }
    }

    /// L'Admin change l'état. Le changement s'écrit aussi dans le fil, pour que
    /// la personne le voie.
    @discardableResult
    func setState(_ id: String, _ state: ReportState, fixedIn: String = "") async -> Bool {
        await change(id, what: "état \(state.rawValue)") { record in
            var fil = (record["fil"] as? String).flatMap { Self.decode($0) } ?? []
            let event = ReportMessage(id: UUID().uuidString, fromDev: true, text: "", date: Date(),
                                      state: state.rawValue, fixedIn: fixedIn.isEmpty ? nil : fixedIn)
            fil.append(event)
            record["fil"] = Self.encode(fil)
            record["etat"] = state.rawValue
            record["corrige"] = fixedIn
            record["dernier"] = 1 as NSNumber
            record["derniere"] = event.date
        }
    }

    /// Relit la fiche, la change, l'écrit si personne ne l'a changée entre
    /// temps. Sinon relit et recommence : 3 essais, assez pour deux personnes
    /// qui écrivent à la même seconde.
    private func change(_ id: String, what: String, _ edit: (CKRecord) -> Void) async -> Bool {
        guard !sending else { return false }
        sending = true
        defer { sending = false }
        for attempt in 1...3 {
            do {
                let record = try await db.record(for: CKRecord.ID(recordName: id))
                edit(record)
                let (saved, _) = try await db.modifyRecords(saving: [record], deleting: [],
                                                            savePolicy: .ifServerRecordUnchanged,
                                                            atomically: true)
                for (_, result) in saved {
                    switch result {
                    case .failure(let error): throw error
                    case .success(let written): remember(written, authoredHere: false)
                    }
                }
                reportLog("\(what) écrite sur \(id) (essai \(attempt))")
                problem = nil
                await refresh()
                return true
            } catch let error as CKError where error.code == .serverRecordChanged && attempt < 3 {
                reportLog("\(what) : la fiche a changé entre temps, nouvel essai")
                continue
            } catch {
                problem = bt(BoardPhrase.offline)
                GramatixLog.error("signaler : \(what) refusée, \(BoardCloud.describe(error))")
                return false
            }
        }
        return false
    }

    // MARK: Outils

    /// Le titre : la première phrase, 70 signes au plus.
    private static func title(from text: String) -> String {
        let firstLine = text.split(whereSeparator: \.isNewline).first.map(String.init) ?? text
        let sentence = firstLine.split(separator: ".", maxSplits: 1).first.map(String.init) ?? firstLine
        let cut = sentence.trimmingCharacters(in: .whitespaces)
        if cut.isEmpty { return bt(BoardPhrase.reportTitle) }
        return cut.count > 70 ? String(cut.prefix(69)) + "…" : cut
    }

    static func deviceLine() -> String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        let system = ProcessInfo.processInfo.operatingSystemVersionString
        return "Mac, \(system), Gramatix \(version) (\(build))"
    }

    private static func encode(_ fil: [ReportMessage]) -> String {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        return (try? encoder.encode(fil)).flatMap { String(data: $0, encoding: .utf8) } ?? "[]"
    }

    private static func decode(_ text: String) -> [ReportMessage]? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return try? decoder.decode([ReportMessage].self, from: Data(text.utf8))
    }

    private static func writeTemp(_ data: Data, name: String) -> URL? {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("Signaler", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent(name)
        do { try data.write(to: url); return url } catch { return nil }
    }

    private static func stamp() -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd-HHmmss"
        return f.string(from: Date())
    }
}
