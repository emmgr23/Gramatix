//
//  GrammatixLog.swift
//  Grammatix
//
//  Lightweight logging. Messages print to the Xcode console with a "[Grammatix]"
//  prefix, go to the unified logging system (subsystem "com.syntax.app"), and
//  are mirrored into the in-app LogStore (Advanced settings tab).
//

import Foundation
import AppKit

enum GrammatixLog {
    nonisolated static func trigger(_ message: String) { emit("trigger", message) }
    nonisolated static func llm(_ message: String)     { emit("llm", message) }
    nonisolated static func capture(_ message: String) { emit("capture", message) }
    nonisolated static func learn(_ message: String)   { emit("learn", message) }
    nonisolated static func info(_ message: String)    { emit("info", message) }
    nonisolated static func error(_ message: String)   { emit("error", message) }
    // (`mlx` et `lesson` ont été retirés le 2026-08-07 : plus aucun appelant
    //  depuis la suppression du moteur local et des leçons V1.)

    /// Generic entry point with an arbitrary category.
    nonisolated static func log(_ category: String, _ message: String) { emit(category, message) }

    nonisolated private static func emit(_ category: String, _ message: String) {
        // A single console line (the os.Logger mirror was duplicating every entry
        // in Xcode's console). The Advanced tab's LogStore still gets a copy.
        let line = "[\(category)] \(message)"
        print("[Grammatix]\(line)")

        let stamped = "\(Self.timestamp())  \(line)"
        Task { @MainActor in LogStore.shared.append(stamped) }
    }

    /// Formatter PARTAGÉ : un DateFormatter est coûteux à créer, et l'ancienne
    /// version en allouait un NEUF par ligne de log, sur des chemins chauds
    /// (streaming, redimensionnement). Immutable après création → sûr à
    /// partager entre threads.
    nonisolated private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss.SSS"
        return f
    }()

    nonisolated private static func timestamp() -> String {
        timeFormatter.string(from: Date())
    }
}

// ─────────────────────────────────────────────────────────────────────────────
//  Clipboard
//
//  TOUTE ÉCRITURE DANS LE PRESSE-PAPIERS PASSE PAR ICI, ET LAISSE UNE TRACE.
//
//  Le 7 août, un texte que personne ne reconnaissait s'est retrouvé dans le
//  presse-papiers après une correction — un bloc « Definition / EN / ES / PT »
//  introuvable dans tout le code de l'application. Impossible de dire si c'était
//  Grammatix ou un autre logiciel : les six points d'écriture étaient éparpillés
//  et muets.
//
//  Le coupable était BetterTouchTool, avec une action « PopUp AI Grammar » sur
//  le même clic droit maintenu. L'enquête est close et le témoin qui notait
//  chaque changement du presse-papiers a été retiré.
//
//  Ce point d'entrée unique, lui, reste : six appels éparpillés à
//  `NSPasteboard` étaient précisément ce qui rendait la question difficile à
//  trancher. Un seul endroit, un seul motif, et la prochaine fois la réponse
//  tiendra en une recherche.
// ─────────────────────────────────────────────────────────────────────────────


enum Clipboard {
    @MainActor
    static func write(_ text: String, reason: String) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
        _ = reason   // conservé pour la lisibilité des appels
    }
}
