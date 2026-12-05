//
//  LogStore.swift
//  Grammatix
//
//  Persistent debug log. Everything is written to a per-DAY file on disk and kept
//  for 5 days (older days are pruned, a new day rolls over automatically). The
//  Advanced tab shows "today" live; pressing Clear only moves a VIEW cutoff so the
//  screen shows just what happened since — nothing is deleted from disk, so past
//  lines (and previous days) can always be reopened.
//

import Foundation
import Combine
import AppKit

/// What the log view is showing.
enum LogView: Equatable {
    case live          // today, only since the last Clear
    case today         // today, EVERYTHING (Clear doesn't hide anything here)
    case day(String)   // a saved past day, read-only
}

@MainActor
final class LogStore: ObservableObject {
    static let shared = LogStore()

    /// Today's lines (persisted + live).
    @Published private(set) var lines: [String] = []
    /// Live view starts here (Clear sets it to the current end → Live looks empty).
    @Published private(set) var viewCutoff: Int = 0
    @Published private(set) var view: LogView = .live
    @Published private(set) var pastLines: [String] = []

    private let retentionDays = 5
    private let memoryCap = 8000
    private var currentDayKey = ""
    private let dir: URL
    /// Lines dropped from memory by the cap since today's file was loaded —
    /// needed so the persisted Clear cutoff stays a valid FILE index.
    private var droppedFromMemory = 0
    /// Lignes pas encore versées (voir `append`).
    private var pending: [String] = []
    private var flushScheduled = false

    init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        dir = base.appendingPathComponent("SyntaX/Logs", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        currentDayKey = Self.dayKey(Date())
        loadToday()
        pruneOld()
        NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification, object: nil, queue: .main
        ) { _ in MainActor.assumeIsolated { LogStore.shared.flushPending() } }
    }

    // MARK: Writing

    // ── UNE LIGNE DE JOURNAL NE DOIT PAS COÛTER UN ACCÈS DISQUE (2026-09-11).
    //
    // Chaque appel écrivait sa ligne tout seul : ouvrir le fichier, chercher la
    // fin, écrire, fermer. Quatre appels système par ligne, sur le thread
    // principal. Tant que le journal restait bavard par à-coups, personne ne le
    // voyait ; le jour où une boucle de mesure a produit des centaines de
    // lignes par seconde, c'est ce chemin-là qui a gelé la fenêtre, au point
    // que `performDrag` ne suivait plus la souris.
    //
    // Les lignes sont donc mises en file, puis versées par paquets : l'écriture
    // part sur une file d'attente dédiée, et la publication vers l'interface se
    // fait en une seule modification au lieu de cent. Rien n'est perdu : le
    // versement est déclenché au plus tard 250 ms après la première ligne en
    // attente, dès 200 lignes accumulées, et à la fermeture de l'application.
    func append(_ line: String) {
        rotateIfNeeded()
        pending.append(line)
        if pending.count >= 200 { flushPending(); return }
        guard !flushScheduled else { return }
        flushScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            self?.flushPending()
        }
    }

    /// Verse la file d'attente : une seule publication, une seule écriture.
    private func flushPending() {
        flushScheduled = false
        guard !pending.isEmpty else { return }
        let batch = pending
        pending.removeAll(keepingCapacity: true)

        lines.append(contentsOf: batch)
        if lines.count > memoryCap {
            let drop = lines.count - memoryCap
            lines.removeFirst(drop)
            viewCutoff = max(0, viewCutoff - drop)
            droppedFromMemory += drop
        }

        let url = fileURL(currentDayKey)
        let blob = batch.joined(separator: "\n") + "\n"
        Self.diskQueue.async { Self.appendToFile(blob, at: url) }
    }

    // MARK: View control

    /// What the Advanced tab shows for the current view.
    var displayLines: [String] {
        switch view {
        case .live:
            let start = min(max(0, viewCutoff), lines.count)
            return Array(lines[start...])
        case .today:
            return lines
        case .day:
            return pastLines
        }
    }

    var joined: String { displayLines.joined(separator: "\n") }

    /// Today's day key (for labelling the day picker).
    var todayKey: String { currentDayKey }

    var isLive: Bool { view == .live }

    /// Clear empties the LIVE view only. Today (and disk) keep everything.
    /// The cutoff is PERSISTED so cleared lines never reappear in Live after a
    /// restart — they remain available in Today and in the day files.
    func clear() {
        guard view == .live else { return }
        flushPending()
        viewCutoff = lines.count
        let d = UserDefaults.standard
        d.set(currentDayKey, forKey: "logClearDay")
        d.set(droppedFromMemory + lines.count, forKey: "logClearCutoff")
    }

    /// Past days saved on disk (newest first), today excluded.
    func pastDays() -> [String] {
        let keys = (try? FileManager.default.contentsOfDirectory(atPath: dir.path))?
            .filter { $0.hasSuffix(".log") }
            .map { String($0.dropLast(4)) } ?? []
        return keys.filter { $0 != currentDayKey }.sorted(by: >)
    }

    func select(_ newView: LogView) {
        view = newView
        if case .day(let key) = newView { pastLines = loadDay(key) }
        else { pastLines = [] }
    }

    // MARK: Persistence

    private func fileURL(_ dayKey: String) -> URL {
        dir.appendingPathComponent("\(dayKey).log")
    }

    /// File d'attente dédiée : le disque n'est jamais touché depuis le thread
    /// principal, et l'ordre des paquets est garanti par la sérialisation.
    private static let diskQueue = DispatchQueue(label: "com.emm.grammatix.logstore", qos: .utility)

    private nonisolated static func appendToFile(_ blob: String, at url: URL) {
        let data = blob.data(using: .utf8) ?? Data()
        if let handle = try? FileHandle(forWritingTo: url) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: data)
        } else {
            try? data.write(to: url)
        }
    }

    private func loadToday() {
        // Appliquer `memoryCap` DÈS le chargement : un jour très verbeux
        // chargeait sinon le fichier entier en mémoire au lancement, alors que
        // `append` plafonne à 8 000 lignes ensuite. `droppedFromMemory` garde le
        // compte pour que le cutoff persisté du Clear reste un index de FICHIER.
        var loaded = loadDay(currentDayKey)
        if loaded.count > memoryCap {
            droppedFromMemory = loaded.count - memoryCap
            loaded.removeFirst(droppedFromMemory)
        } else {
            droppedFromMemory = 0
        }
        lines = loaded
        // Restore the Live cutoff saved by Clear (same day only): Live stays
        // cleared across restarts, Today still shows the full day.
        let d = UserDefaults.standard
        if d.string(forKey: "logClearDay") == currentDayKey {
            let fileCutoff = d.integer(forKey: "logClearCutoff")
            viewCutoff = min(max(0, fileCutoff - droppedFromMemory), lines.count)
        } else {
            viewCutoff = 0
        }
    }

    private func loadDay(_ key: String) -> [String] {
        guard let text = try? String(contentsOf: fileURL(key), encoding: .utf8) else { return [] }
        var result = text.components(separatedBy: "\n")
        if result.last == "" { result.removeLast() }
        return result
    }

    private func rotateIfNeeded() {
        let today = Self.dayKey(Date())
        guard today != currentDayKey else { return }
        // Verser la veille DANS le fichier de la veille avant de changer de jour.
        flushPending()
        currentDayKey = today
        lines = []
        viewCutoff = 0
        droppedFromMemory = 0
        // A new day starts fresh: yesterday's Clear no longer applies.
        UserDefaults.standard.removeObject(forKey: "logClearDay")
        pruneOld()
    }

    private func pruneOld() {
        var keys = (try? FileManager.default.contentsOfDirectory(atPath: dir.path))?
            .filter { $0.hasSuffix(".log") }
            .map { String($0.dropLast(4)) } ?? []
        if !keys.contains(currentDayKey) { keys.append(currentDayKey) }
        for old in keys.sorted(by: >).dropFirst(retentionDays) where old != currentDayKey {
            try? FileManager.default.removeItem(at: fileURL(old))
        }
    }

    /// Formatter partagé (un DateFormatter neuf par appel est coûteux, et
    /// `dayKey` est appelé à chaque `append`).
    private static let dayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        f.locale = Locale(identifier: "en_US_POSIX")
        return f
    }()

    private static func dayKey(_ date: Date) -> String {
        dayFormatter.string(from: date)
    }
}
