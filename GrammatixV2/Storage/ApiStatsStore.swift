//
//  ApiStatsStore.swift
//  GrammatixV2
//
//  LE CARNET DE NOTES DES CONNEXIONS (2026-08-08).
//
//  « Quelle API me donne les meilleurs résultats ? » ne peut pas se mesurer en
//  jugeant la grammaire (il faudrait un arbitre au-dessus des modèles), mais
//  elle se mesure très bien avec des faits que l'app constate elle-même à
//  chaque appel :
//
//    FIABILITÉ — l'appel a abouti ou non (échec réseau, quota, timeout).
//    QUALITÉ   — les incidents attrapés par NOS garde-fous : sections
//                malformées ou fuitées, réparations du filet orthographique,
//                interventions des gardes de cohérence (« aucune faute » alors
//                que le texte a changé, faute signalée mais jamais appliquée).
//                Ce sont des fautes DU MODÈLE, constatées, pas des opinions.
//    VITESSE   — temps jusqu'au premier mot : le délai que l'on SENT.
//
//  Le score sur 100 pondère fiabilité 45 %, qualité 35 %, vitesse 20 %.
//  L'usage (requêtes, tokens) vit dans UsageStore et n'influe PAS sur la
//  note : utiliser beaucoup une connexion ne la rend pas meilleure.
//

import Foundation
import Combine

/// Ce qu'un appel terminé rapporte au carnet de notes.
enum ApiStatsEvent {
    case success(firstWordSeconds: Double?, totalSeconds: Double,
                 malformedSections: Int, spellRepairs: Int, consistencyFixes: Int)
    case failure
}

/// Les compteurs cumulés d'une connexion.
struct ApiCallStats: Codable, Equatable {
    var okRequests = 0
    var failures = 0
    var malformedSections = 0
    var spellRepairs = 0
    var consistencyFixes = 0
    var firstWordSecondsSum: Double = 0
    var totalSecondsSum: Double = 0
    var timedCalls = 0
}

@MainActor
final class ApiStatsStore: ObservableObject {

    /// profileID (UUID string du profil API) → compteurs cumulés.
    @Published private(set) var stats: [String: ApiCallStats] = [:]

    private let defaults = UserDefaults.standard
    private let key = "apiCallStatsByProfile"

    init() { load() }

    func record(profileID: String, event: ApiStatsEvent) {
        guard !profileID.isEmpty else { return }
        var s = stats[profileID] ?? ApiCallStats()
        switch event {
        case let .success(firstWord, total, malformed, repairs, fixes):
            s.okRequests += 1
            s.malformedSections += max(0, malformed)
            s.spellRepairs += max(0, repairs)
            s.consistencyFixes += max(0, fixes)
            if let firstWord {
                s.firstWordSecondsSum += max(0, firstWord)
                s.totalSecondsSum += max(0, total)
                s.timedCalls += 1
            }
        case .failure:
            s.failures += 1
        }
        stats[profileID] = s
        save()
    }

    // MARK: - Lectures

    /// Part des appels aboutis (0…1). Nil sans aucun appel enregistré.
    func reliability(_ profileID: String) -> Double? {
        guard let s = stats[profileID], s.okRequests + s.failures > 0 else { return nil }
        return Double(s.okRequests) / Double(s.okRequests + s.failures)
    }

    /// Temps moyen jusqu'au premier mot, en secondes.
    func averageFirstWord(_ profileID: String) -> Double? {
        guard let s = stats[profileID], s.timedCalls > 0 else { return nil }
        return s.firstWordSecondsSum / Double(s.timedCalls)
    }

    /// Total des incidents de qualité attrapés par les garde-fous.
    func qualityIncidents(_ profileID: String) -> Int {
        guard let s = stats[profileID] else { return 0 }
        return s.malformedSections + s.spellRepairs + s.consistencyFixes
    }

    /// Le score sur 100 — nil tant que la connexion n'a pas trois appels :
    /// noter une API sur un seul appel serait un verdict, pas une statistique.
    func score(_ profileID: String) -> Int? {
        guard let s = stats[profileID] else { return nil }
        let total = s.okRequests + s.failures
        guard total >= 3 else { return nil }
        let reliability = Double(s.okRequests) / Double(total)
        let incidents = s.malformedSections + s.spellRepairs + s.consistencyFixes
        let quality = s.okRequests > 0
            ? Double(s.okRequests) / Double(s.okRequests + incidents)
            : 0
        // Vitesse : 1,0 à ≤ 1 s de premier mot, 0,0 à ≥ 10 s, linéaire entre
        // les deux. Sans mesure de temps (anciens appels), neutre à 0,5.
        let speed: Double
        if s.timedCalls > 0 {
            let avg = s.firstWordSecondsSum / Double(s.timedCalls)
            speed = max(0, min(1, (10 - avg) / 9))
        } else {
            speed = 0.5
        }
        return Int((100 * (0.45 * reliability + 0.35 * quality + 0.20 * speed)).rounded())
    }

    // MARK: - Persistance

    private func save() {
        if let data = try? JSONEncoder().encode(stats) { defaults.set(data, forKey: key) }
    }

    private func load() {
        guard let data = defaults.data(forKey: key),
              let decoded = try? JSONDecoder().decode([String: ApiCallStats].self, from: data) else { return }
        stats = decoded
    }
}
