//
//  ConnectionNoticeStore.swift
//  Grammatix
//
//  Records problems with the AI connections (a model failing, an invalid key, a
//  rate limit / quota hit, a network error, or the whole pool failing) so the API
//  tab can surface them as clear notifications and the sidebar can show an unread
//  badge. Populated by the request path (ResultViewModel) via ServiceContainer.
//

import Foundation
import Combine
import SwiftUI

struct ConnectionNotice: Identifiable, Codable, Equatable {
    enum Kind: String, Codable {
        case rateLimit, authError, network, allFailed, otherError, generationBlocked, malformedResponse

        var title: String {
            switch self {
            case .rateLimit:  return "Free limit reached"
            case .authError:  return "Invalid API key"
            case .network:    return "Network problem"
            case .allFailed:  return "No connection responded"
            case .otherError: return "Connection error"
            case .generationBlocked: return "Generation paused"
            case .malformedResponse: return "Malformed response"
            }
        }
        var systemImage: String {
            switch self {
            case .rateLimit:  return "hourglass"
            case .authError:  return "key.slash"
            case .network:    return "wifi.slash"
            case .allFailed:  return "exclamationmark.octagon.fill"
            case .otherError: return "exclamationmark.triangle.fill"
            case .generationBlocked: return "arrow.triangle.2.circlepath"
            case .malformedResponse: return "exclamationmark.bubble"
            }
        }
        var color: Color {
            switch self {
            case .allFailed, .authError: return .red
            default:                     return .orange
            }
        }
    }

    let id: UUID
    let date: Date
    let connection: String   // the connection's name ("" for a pool-wide event)
    let kind: Kind
    let detail: String       // the raw provider message, for context
    var read: Bool

    init(id: UUID = UUID(), date: Date = Date(), connection: String,
         kind: Kind, detail: String, read: Bool = false) {
        self.id = id; self.date = date; self.connection = connection
        self.kind = kind; self.detail = detail; self.read = read
    }

    /// A user-facing sentence for this notice.
    var message: String {
        let who = connection.isEmpty ? "" : "“\(connection)”: "
        switch kind {
        case .rateLimit:  return "\(who)the free limit was hit. It resets on the provider's schedule — meanwhile Grammatix falls back to another connection if you have one."
        case .authError:  return "\(who)the API key was rejected. Open the connection and paste a valid key."
        case .network:    return "\(who)couldn't reach the provider — check your internet connection."
        case .allFailed:  return "None of your connected models answered. Check your keys, limits and internet."
        case .otherError: return "\(who)\(detail.isEmpty ? "an error occurred." : detail)"
        case .generationBlocked: return detail.isEmpty
            ? "\(who)a grammar rule or flashcard couldn't be generated because the free limit was hit. Grammatix will retry automatically."
            : detail
        case .malformedResponse: return "\(who)returned a malformed response\(detail.isEmpty ? "" : " for \(detail)"). It was hidden and the section shows an error — run it again, or lower this connection's priority."
        }
    }
}

@MainActor
final class ConnectionNoticeStore: ObservableObject {

    @Published private(set) var notices: [ConnectionNotice] = []

    private let defaults = UserDefaults.standard
    private let key = "connectionNotices"
    private let cap = 50

    init() { load() }

    var unreadCount: Int { notices.filter { !$0.read }.count }

    /// Classify a raw provider error message into a notice kind.
    static func classify(_ message: String) -> ConnectionNotice.Kind {
        let m = message.lowercased()
        if m.contains("429") || m.contains("rate limit") || m.contains("quota")
            || m.contains("too many") || m.contains("limit reached") { return .rateLimit }
        if m.contains("401") || m.contains("403") || m.contains("unauthorized")
            || m.contains("invalid api key") || m.contains("authentication")
            || m.contains("api key") { return .authError }
        // PAS de test sur le mot « connection » seul : « Connection error
        // (500) » renvoyé par un fournisseur se faisait classer « problème
        // réseau », un diagnostic trompeur pour l'utilisateur.
        if m.contains("timed out") || m.contains("timeout") || m.contains("offline")
            || m.contains("network") || m.contains("could not connect")
            || m.contains("connection lost") || m.contains("connection refused") { return .network }
        return .otherError
    }

    /// Record one connection failure (deduped against an identical recent unread one).
    func record(connection: String, message: String) {
        let kind = Self.classify(message)
        // De-dupe: don't stack the same unread problem for the same connection.
        if notices.contains(where: { !$0.read && $0.connection == connection && $0.kind == kind }) {
            return
        }
        notices.insert(ConnectionNotice(connection: connection, kind: kind, detail: message), at: 0)
        trim(); save()
    }

    // (`recordGenerationBlocked` a été retiré le 2026-08-07 : plus aucun
    //  appelant depuis la V2. Le cas `Kind.generationBlocked` reste, lui, pour
    //  que les notices persistées par la V1 continuent de se décoder.)

    /// Record that a connection answered but garbled a section (naming the model
    /// and the section). Deduped per connection so one bad request = one notice.
    func recordMalformed(connection: String, sections: String) {
        if notices.contains(where: { !$0.read && $0.kind == .malformedResponse && $0.connection == connection }) { return }
        notices.insert(ConnectionNotice(connection: connection, kind: .malformedResponse, detail: sections), at: 0)
        trim(); save()
    }

    /// Record a pool-wide failure (every connection failed).
    func recordAllFailed(message: String) {
        if notices.contains(where: { !$0.read && $0.kind == .allFailed }) { return }
        notices.insert(ConnectionNotice(connection: "", kind: .allFailed, detail: message), at: 0)
        trim(); save()
    }

    func markAllRead() {
        guard unreadCount > 0 else { return }
        notices = notices.map { var n = $0; n.read = true; return n }
        save()
    }
    func dismiss(_ id: UUID) { notices.removeAll { $0.id == id }; save() }
    func clear() { notices.removeAll(); save() }

    private func trim() { if notices.count > cap { notices = Array(notices.prefix(cap)) } }

    private func save() {
        if let data = try? JSONEncoder().encode(notices) { defaults.set(data, forKey: key) }
    }
    private func load() {
        // LossyArray : une notice illisible (p.ex. un `Kind` inconnu écrit par
        // une version plus récente) est ignorée au lieu de vider tout l'historique.
        if let data = defaults.data(forKey: key),
           let decoded = try? JSONDecoder().decode(LossyArray<ConnectionNotice>.self, from: data) {
            notices = decoded.elements
        }
    }
}
