//
//  AppUpdate.swift
//  Gramatix
//
//  METTRE GRAMATIX À JOUR DEPUIS GRAMATIX.
//
//  Porté de `Vigyl/Noyau/MiseAJour.swift` le 28/12, à la demande d'emm :
//  « dès qu'on publie quelque chose sur GitHub, que la mise à jour soit
//  proposée directement dans l'application, comme j'ai fait avec Vigyl ».
//
//  Une demande par jour à api.github.com, sans compte et sans identifiant, que
//  les réglages coupent. Tant qu'aucune version n'est publiée, GitHub répond
//  404 et rien ne s'affiche : le mécanisme peut donc vivre dans l'application
//  avant même la première release.
//
//  ============================================================================
//  CE QUI EST PORTÉ, ET CE QUI NE L'EST PAS
//  ============================================================================
//
//  Vigyl sait faire deux choses : installer une version publiée sur GitHub, et
//  installer une compilation fraîche prise dans DerivedData, qu'il fait
//  notariser au passage. La seconde n'existe que pour la boucle de
//  développement d'emm sur son propre Mac, et elle a besoin d'un profil
//  `notarytool` dans son trousseau. Elle n'est pas ici : Gramatix ne connaît
//  que les versions publiées, celles que tout le monde reçoit.
//
//  ============================================================================
//  RIEN NE S'INSTALLE SANS UN CLIC, ET JAMAIS AUTRE CHOSE QUE GRAMATIX
//  ============================================================================
//
//  Un dépôt GitHub peut être piraté, et une archive téléchargée est un fichier
//  comme un autre. Cinq barrières, dans cet ordre, avant que quoi que ce soit
//  remplace l'application :
//
//    1. La taille et l'empreinte SHA-256 annoncées par l'API de GitHub.
//    2. La signature : même identifiant de paquet et MÊME ÉQUIPE que
//       l'application qui tourne, vérifiée par `SecStaticCodeCheckValidity`,
//       extensions comprises. Une signature ne se falsifie pas, contrairement
//       à un nom de fichier.
//    3. Le numéro de version lu DANS l'app signée, pas sur la page : une
//       ancienne version republiée sous un nouveau tag s'arrête là. La
//       réinstaller remettrait un défaut déjà corrigé.
//    4. `spctl`, c'est-à-dire la question exacte que macOS posera au
//       lancement. Si macOS refuserait de l'ouvrir, on ne l'installe pas.
//    5. Le clic de la personne. Aucune étape ne démarre toute seule.
//
//  L'ÉCHANGE EST ATOMIQUE. `renamex_np` avec `RENAME_SWAP` échange les deux
//  dossiers d'un seul coup : à aucun instant /Applications n'est sans
//  Gramatix, et l'ancienne version reste entière à côté tant que la nouvelle
//  ne s'est pas lancée. Elle n'est effacée qu'au démarrage suivant, par la
//  nouvelle, ce qui prouve que la nouvelle sait démarrer.
//
//  L'ARCHIVE ATTENDUE EST UN .zip, PAS LE .dmg. Une release porte les deux :
//  le dmg pour qui télécharge à la main, le zip pour cette mécanique, parce
//  qu'un zip se déplie avec `ditto` sans rien monter sur le disque. C'est le
//  même partage que dans Vigyl.
//

import AppKit
import Combine
import CryptoKit
import Security

@MainActor
final class AppUpdate: ObservableObject {

    static let shared = AppUpdate()

    /// Le dépôt consulté. Une seule ligne à changer si le dépôt déménage.
    /// `nonisolated` parce que `onGitHub()` la lit hors du fil principal.
    nonisolated static let repository = "emmgr23/Gramatix"

    // MARK: Ce que l'écran observe

    enum State: Equatable {
        case idle
        case ready(Release)
        case running(Step)
        case failed(String)
    }

    enum Step: Equatable { case downloading, checking, replacing }

    struct Release: Equatable, Sendable {
        let version: String
        let archive: URL
        let bytes: Int
        let sha256: String?
        let page: URL
        var notes = ""
    }

    @Published private(set) var state: State = .idle
    /// De 0 à 1 sur tout le tour. Le téléchargement est mesuré octet par
    /// octet ; le reste avance à l'horloge.
    @Published private(set) var progress = 0.0
    /// Ce qu'a répondu la dernière recherche demandée par un clic. Une
    /// recherche manuelle doit toujours dire quelque chose, même « tu es à
    /// jour » : un bouton qui ne répond rien passe pour cassé.
    @Published private(set) var answer: String?
    @Published private(set) var checking = false

    /// La demande quotidienne. Allumée au départ, coupable dans les réglages.
    @Published var daily: Bool = UserDefaults.standard.object(forKey: dailyKey) as? Bool ?? true {
        didSet { UserDefaults.standard.set(daily, forKey: Self.dailyKey) }
    }

    var isAvailable: Bool { if case .ready = state { return true } else { return false } }

    // MARK: Dedans

    private var pending: Release?
    private var work: Task<Void, Never>?
    private var clock: Task<Void, Never>?
    private var rounds: Task<Void, Never>?

    private static let dailyKey = "gramatix.update.daily"
    private static let askedKey = "gramatix.update.lastAsked"
    private static let oldCopyKey = "gramatix.update.oldCopy"

    nonisolated static let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0"
    nonisolated static let installed = URL(fileURLWithPath: "/Applications/Gramatix.app", isDirectory: true)

    private init() {}

    // MARK: Le tour de garde

    func start() {
        // La copie remplacée est gardée jusqu'ici : si cette ligne s'exécute,
        // c'est que la nouvelle version sait se lancer.
        if let path = UserDefaults.standard.string(forKey: Self.oldCopyKey) {
            UserDefaults.standard.removeObject(forKey: Self.oldCopyKey)
            Task.detached(priority: .background) { try? FileManager.default.removeItem(atPath: path) }
            GramatixLog.info("mise à jour installée depuis Gramatix")
        }
        // SEULEMENT POUR L'APP INSTALLÉE. Lancée depuis Xcode ou depuis le
        // dossier des téléchargements, il n'y aurait rien à remplacer, et
        // proposer une mise à jour à un développeur qui vient de compiler
        // n'aurait aucun sens.
        guard Bundle.main.bundleURL.standardizedFileURL == Self.installed.standardizedFileURL else { return }
        rounds = Task { [weak self] in
            while !Task.isCancelled {
                await self?.look()
                // Une heure : la fenêtre quotidienne ci-dessous fait le vrai
                // travail, cette boucle ne fait que lui donner l'occasion.
                do { try await Task.sleep(for: .seconds(3600)) } catch { return }
            }
        }
    }

    private var free: Bool {
        switch state {
        case .idle, .ready: return true
        case .running, .failed: return false
        }
    }

    private func look() async {
        guard daily, free, state == .idle else { return }
        // 20 heures plutôt que 24 : sans ça la demande glisse d'une heure
        // chaque jour et finit par tomber en pleine nuit.
        let last = UserDefaults.standard.object(forKey: Self.askedKey) as? Date ?? .distantPast
        guard -last.timeIntervalSinceNow > 72_000 else { return }
        UserDefaults.standard.set(Date(), forKey: Self.askedKey)
        if let r = try? await Self.onGitHub(), Self.isNewer(r.version, Self.version), free, state == .idle {
            offer(r)
        }
    }

    /// Le bouton des réglages : la même recherche, tout de suite, avec une
    /// réponse dans tous les cas.
    func checkNow() {
        guard !checking else { return }
        if case .failed = state { state = .idle }
        checking = true
        answer = nil
        Task {
            defer { checking = false }
            do {
                UserDefaults.standard.set(Date(), forKey: Self.askedKey)
                let r = try await Self.onGitHub()
                if Self.isNewer(r.version, Self.version) {
                    offer(r)
                } else {
                    answer = bt(BoardText(en: "Gramatix \(Self.version) is the latest version.",
                                          fr: "Gramatix \(Self.version) est la dernière version."))
                }
            } catch {
                answer = (error as? Refusal)?.text ?? error.localizedDescription
            }
        }
    }

    private func offer(_ r: Release) {
        guard state != .ready(r) else { return }
        pending = r
        state = .ready(r)
        GramatixLog.info("mise à jour : la version \(r.version) est sur GitHub")
    }

    // MARK: GitHub

    struct Refusal: Error, Sendable { let text: String }

    /// La dernière version publiée, brouillons et essais exclus : c'est la
    /// règle de cette adresse.
    nonisolated static func onGitHub() async throws -> Release {
        var request = URLRequest(url: URL(string: "https://api.github.com/repos/\(repository)/releases/latest")!,
                                 cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        let (data, response) = try await URLSession.shared.data(for: request)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        if code == 404 {
            throw Refusal(text: bt(BoardText(en: "No version of Gramatix is published on GitHub yet.",
                                             fr: "Aucune version de Gramatix n'est publiée sur GitHub pour l'instant.")))
        }
        guard code == 200 else {
            throw Refusal(text: bt(BoardText(en: "GitHub answered \(code).", fr: "GitHub a répondu \(code).")))
        }
        guard let r = readRelease(data) else {
            throw Refusal(text: bt(BoardText(en: "The published version does not carry the expected archive.",
                                             fr: "La version publiée n'a pas l'archive attendue.")))
        }
        return r
    }

    /// À part pour pouvoir se vérifier. L'archive est un zip nommé Gramatix…,
    /// servi par github.com, et rien d'autre : une URL d'un autre hôte est
    /// refusée ici plutôt qu'au téléchargement.
    nonisolated static func readRelease(_ data: Data) -> Release? {
        struct Payload: Decodable {
            struct Asset: Decodable { let name: String, browser_download_url: URL, size: Int, digest: String? }
            let tag_name: String, html_url: URL, assets: [Asset], body: String?
        }
        guard let p = try? JSONDecoder().decode(Payload.self, from: data),
              let a = p.assets.first(where: {
                  $0.name.hasPrefix("Gramatix") && $0.name.hasSuffix(".zip")
                      && $0.browser_download_url.scheme == "https"
                      && $0.browser_download_url.host() == "github.com"
              })
        else { return nil }
        let number = p.tag_name.hasPrefix("v") ? String(p.tag_name.dropFirst()) : p.tag_name
        guard !number.isEmpty, number.allSatisfy({ $0.isNumber || $0 == "." }) else { return nil }
        return Release(version: number,
                       archive: a.browser_download_url,
                       bytes: a.size,
                       sha256: a.digest.flatMap { $0.hasPrefix("sha256:") ? String($0.dropFirst(7)) : nil },
                       page: p.html_url,
                       // 4 000 signes : au delà, la page de GitHub se lit mieux.
                       notes: String((p.body ?? "").trimmingCharacters(in: .whitespacesAndNewlines).prefix(4_000)))
    }

    /// 1.10 suit 1.9, et 1.0 ne suit pas 1.
    nonisolated static func isNewer(_ a: String, _ b: String) -> Bool {
        let x = a.split(separator: ".").map { Int($0) ?? 0 }
        let y = b.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(x.count, y.count) {
            let u = i < x.count ? x[i] : 0
            let v = i < y.count ? y[i] : 0
            if u != v { return u > v }
        }
        return false
    }

    // MARK: La signature

    /// Signature intacte, extensions comprises, par la MÊME ÉQUIPE que l'app
    /// qui tourne. L'équipe est lue sur l'app en cours plutôt qu'écrite en dur :
    /// un fork signé par quelqu'un d'autre se met à jour depuis son propre
    /// dépôt, avec sa propre équipe, sans rien changer ici.
    nonisolated static func signedByUs(_ app: URL) -> Bool {
        guard let team = team(Bundle.main.bundleURL), !team.isEmpty,
              team.allSatisfy({ $0.isLetter || $0.isNumber }) else { return false }
        var code: SecStaticCode?
        var rule: SecRequirement?
        guard SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code,
              SecRequirementCreateWithString(
                "anchor apple generic and identifier \"com.emm.Gramatix\" and certificate leaf[subject.OU] = \"\(team)\"" as CFString,
                [], &rule) == errSecSuccess, let rule
        else { return false }
        let strict = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSCheckNestedCode | kSecCSStrictValidate)
        return SecStaticCodeCheckValidity(code, strict, rule) == errSecSuccess
    }

    private nonisolated static func team(_ app: URL) -> String? {
        var code: SecStaticCode?
        var info: CFDictionary?
        guard SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code,
              SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess
        else { return nil }
        return (info as? [String: Any])?[kSecCodeInfoTeamIdentifier as String] as? String
    }

    // MARK: Installer

    func install() {
        guard let release = pending else { return }
        switch state {
        case .ready, .failed: break
        case .idle, .running: return
        }
        // RIEN À REMPLACER QUAND RIEN N'EST INSTALLÉ (29/12).
        //
        // L'échange vise /Applications/Gramatix.app. Lancée depuis Xcode, cette
        // app n'existe pas, et `renamex_np` rendait ENOENT, affiché tel quel :
        //
        //     macOS would not replace the app (No such file or directory)
        //
        // emm a lu ça après un téléchargement réussi et cinq barrières
        // franchies, et il a cru la mécanique cassée. Elle ne l'était pas : elle
        // refusait correctement de remplacer une application absente, mais en
        // accusant macOS, et avec le vocabulaire d'un appel système.
        //
        // La boucle quotidienne portait déjà ce garde-fou. `checkNow`, lui, ne
        // l'a pas, et c'est voulu : chercher depuis une build de développement
        // est utile. C'est INSTALLER qui n'a pas de sens, et c'est donc ici que
        // la question se pose, une fois, avec des mots lisibles.
        guard Bundle.main.bundleURL.standardizedFileURL == Self.installed.standardizedFileURL else {
            state = .failed(bt(BoardPhrase.updateNotInstalled))
            GramatixLog.error("mise à jour : rien à remplacer, cette copie ne vient pas d'Applications")
            return
        }
        progress = 0
        advance(to: .downloading)
        work = Task {
            do {
                let prepared = try await Self.download(
                    release, onto: Self.installed,
                    received: { p in self.progress = max(self.progress, 0.85 * p) },
                    step: { s in self.advance(to: s) })
                advance(to: .replacing)
                // Annuler vaut jusqu'ici. 700 ms, le temps de lire
                // « Installation » avant que tout se ferme.
                try await Task.sleep(for: .milliseconds(700))
                try Task.checkCancellation()
                try Self.swap(prepared, with: Self.installed)
                progress = 1
                GramatixLog.info("mise à jour : \(release.version) installée, Gramatix se rouvre")
                // Après l'échange, l'ancienne est à la place de la nouvelle,
                // dans le dossier de travail.
                UserDefaults.standard.set(prepared.deletingLastPathComponent().path, forKey: Self.oldCopyKey)
                try Self.reopenAfterQuit(Self.installed)
                try? await Task.sleep(for: .milliseconds(600))
                NSApplication.shared.terminate(nil)
            } catch {
                guard !Task.isCancelled else { return }
                clock?.cancel()
                let text = (error as? Refusal)?.text ?? "\(error)"
                state = .failed(text)
                GramatixLog.error("mise à jour arrêtée : \(text)")
            }
        }
    }

    func cancel() {
        guard case .running(let step) = state, step != .replacing else { return }
        work?.cancel()
        clock?.cancel()
        work = nil
        clock = nil
        state = pending.map(State.ready) ?? .idle
        GramatixLog.info("mise à jour annulée")
    }

    /// Une étape commence, et la barre avance dans sa part. Le téléchargement
    /// est mesuré pour de vrai ; les autres avancent à l'horloge, de plus en
    /// plus lentement, pour qu'une étape plus longue que d'habitude ne donne
    /// jamais l'impression d'un blocage.
    private func advance(to step: Step) {
        guard !Task.isCancelled else { return }
        state = .running(step)
        clock?.cancel()
        let from: Double, to: Double, seconds: Double
        switch step {
        case .downloading: return
        case .checking:   (from, to, seconds) = (0.85, 0.96, 6)
        case .replacing:  (from, to, seconds) = (max(progress, 0.96), 0.99, 0.6)
        }
        progress = max(progress, from)
        let start = ContinuousClock.now
        clock = Task { [weak self] in
            while !Task.isCancelled, let self {
                let elapsed = start.duration(to: .now)
                let x = (Double(elapsed.components.seconds)
                         + Double(elapsed.components.attoseconds) / 1e18) / seconds
                self.progress = max(self.progress,
                                    from + (to - from) * (x < 0.8 ? x : 0.8 + 0.19 * (1 - exp(-(x - 0.8) * 2))))
                do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
            }
        }
    }

    /// La version publiée, mise à part et vérifiée. Elle est déjà notarisée
    /// par Apple : c'est `spctl`, donc macOS lui-même, qui le confirme.
    nonisolated static func download(_ release: Release, onto target: URL,
                                     received: @escaping @MainActor (Double) -> Void,
                                     step: @escaping @MainActor (Step) -> Void) async throws -> URL {
        // Sur le même volume que la cible : l'échange final n'est alors qu'un
        // changement de nom, instantané et sans copie.
        let folder = try FileManager.default.url(for: .itemReplacementDirectory, in: .userDomainMask,
                                                 appropriateFor: target, create: true)
        var keep = false
        defer { if !keep { try? FileManager.default.removeItem(at: folder) } }

        let zip = folder.appendingPathComponent("Gramatix.zip")
        let unzipped = folder.appendingPathComponent("unzipped", isDirectory: true)
        try await fetch(release.archive, into: zip, bytes: release.bytes, received: received)
        await step(.checking)

        guard try FileManager.default.attributesOfItem(atPath: zip.path)[.size] as? Int == release.bytes,
              try release.sha256.map({ try $0 == sha256(of: zip) }) ?? true
        else {
            throw Refusal(text: bt(BoardText(en: "the downloaded file is not the one GitHub announced",
                                             fr: "le fichier reçu n'est pas celui que GitHub annonce")))
        }
        try await require("/usr/bin/ditto", ["-x", "-k", zip.path, unzipped.path], timeout: 120,
                          otherwise: bt(BoardText(en: "the archive could not be opened",
                                                  fr: "l'archive n'a pas pu être ouverte")))
        try? FileManager.default.removeItem(at: zip)

        let app = folder.appendingPathComponent("Gramatix.app", isDirectory: true)
        try FileManager.default.moveItem(at: unzipped.appendingPathComponent("Gramatix.app"), to: app)

        guard signedByUs(app) else {
            throw Refusal(text: bt(BoardText(en: "the new version is not signed by the same team",
                                             fr: "la signature de la nouvelle version n'est pas la bonne")))
        }
        // Le numéro écrit DANS l'app signée, pas celui de la page : une
        // ancienne version republiée sous un nouveau tag s'arrête ici.
        let inside = (NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist"))?["CFBundleShortVersionString"] as? String) ?? "0"
        guard isNewer(inside, version) else {
            throw Refusal(text: bt(BoardText(en: "the archive holds version \(inside), which is not newer",
                                             fr: "l'archive contient la version \(inside), pas une plus récente")))
        }
        try await require("/usr/sbin/spctl", ["-a", "-t", "exec", app.path], timeout: 60,
                          otherwise: bt(BoardText(en: "macOS would refuse to open the new version",
                                                  fr: "macOS refuserait de lancer la nouvelle version")))
        try Task.checkCancellation()
        keep = true
        return app
    }

    /// Le téléchargement, et sa part reçue toutes les 100 ms.
    private nonisolated static func fetch(_ address: URL, into zip: URL, bytes: Int,
                                          received: @escaping @MainActor (Double) -> Void) async throws {
        let failed = Refusal(text: bt(BoardText(en: "the download did not complete",
                                                fr: "le téléchargement n'a pas abouti")))
        let sink = DownloadSink(zip)
        let session = URLSession(configuration: .ephemeral, delegate: sink, delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let task = session.downloadTask(with: address)
        let watch = Task {
            while !Task.isCancelled {
                await received(min(1, Double(task.countOfBytesReceived) / Double(max(bytes, 1))))
                try await Task.sleep(for: .milliseconds(100))
            }
        }
        defer { watch.cancel() }
        let ok = await withTaskCancellationHandler {
            await withCheckedContinuation { c in sink.wait(c); task.resume() }
        } onCancel: {
            task.cancel()
        }
        try Task.checkCancellation()
        guard ok else { throw failed }
        await received(1)
    }

    private nonisolated static func sha256(of file: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var digest = SHA256()
        // Par morceaux : une archive de plusieurs dizaines de mégaoctets n'a
        // pas à tenir en mémoire d'un seul bloc.
        while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty {
            digest.update(data: chunk)
        }
        return digest.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private nonisolated static func require(_ tool: String, _ arguments: [String],
                                            timeout: TimeInterval, otherwise text: String) async throws {
        let code = try await run(tool, arguments, timeout: timeout)
        guard code == 0 else { throw Refusal(text: text + " (\(code))") }
    }

    /// Un outil du système, son code de sortie, et un délai au bout duquel on
    /// le tue plutôt que d'attendre indéfiniment.
    private nonisolated static func run(_ tool: String, _ arguments: [String],
                                        timeout: TimeInterval) async throws -> Int32 {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        let deadline = Date().addingTimeInterval(timeout)
        while process.isRunning {
            if Date() > deadline { process.terminate(); return -1 }
            try await Task.sleep(for: .milliseconds(80))
        }
        return process.terminationStatus
    }

    /// LES DEUX APPS ÉCHANGENT LEUR PLACE D'UN SEUL COUP. À aucun instant
    /// /Applications n'est sans Gramatix, et l'ancienne reste entière à côté
    /// tant que la nouvelle ne s'est pas lancée.
    nonisolated static func swap(_ new: URL, with target: URL) throws {
        guard renamex_np(new.path, target.path, UInt32(RENAME_SWAP)) == 0 else {
            let why = String(cString: strerror(errno))
            throw Refusal(text: bt(BoardText(en: "macOS would not replace the app (\(why))",
                                             fr: "macOS ne laisse pas remplacer l'app (\(why))")))
        }
    }

    /// Attend la fin de ce Gramatix, 60 s au plus, fait relire son icône par
    /// le système, et ouvre le nouveau.
    nonisolated static func reopenAfterQuit(_ target: URL) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        let lsregister = "/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
        process.arguments = ["-c",
                             "n=0; while /bin/kill -0 \"$1\" 2>/dev/null && [ $n -lt 300 ]; do /bin/sleep 0.2; n=$((n+1)); done; /usr/bin/touch \"$2\"; \"$3\" -f \"$2\"; /usr/bin/open \"$2\"",
                             "sh", "\(ProcessInfo.processInfo.processIdentifier)", target.path, lsregister]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
    }
}

/// Range le fichier reçu à sa place, et ne rend la main qu'une seule fois.
private final class DownloadSink: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let place: URL
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Bool, Never>?
    private var stored = false

    init(_ place: URL) { self.place = place }

    func wait(_ c: CheckedContinuation<Bool, Never>) { lock.withLock { continuation = c } }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didFinishDownloadingTo location: URL) {
        // Le fichier temporaire disparaît dès que cette fonction rend la main.
        guard (downloadTask.response as? HTTPURLResponse)?.statusCode == 200,
              (try? FileManager.default.moveItem(at: location, to: place)) != nil else { return }
        lock.withLock { stored = true }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        let (c, ok) = lock.withLock { () -> (CheckedContinuation<Bool, Never>?, Bool) in
            defer { continuation = nil }
            return (continuation, stored && error == nil)
        }
        c?.resume(returning: ok)
    }
}
