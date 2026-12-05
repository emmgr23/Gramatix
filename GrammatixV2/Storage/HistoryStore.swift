//
//  HistoryStore.swift
//  Grammatix
//
//  Keeps a persistent trace of every result the floating card produced, so the
//  user can revisit past corrections/translations from the History tab even
//  after the card is closed.
//

import Foundation
import Combine

struct HistorySection: Codable, Equatable, Hashable {
    let title: String      // e.g. "Correction", "Grammar rules", "Translation · English"
    let content: String
    // Optional (added later → old entries decode them as nil) so the History
    // detail can render with the real card components.
    var taskRaw: String? = nil   // LLMTask rawValue
    var language: String? = nil  // translation target language
    var colorHex: String? = nil  // custom section colour

    var task: LLMTask? { taskRaw.flatMap { LLMTask(rawValue: $0) } }
}

struct HistoryEntry: Identifiable, Codable, Equatable, Hashable {
    let id: UUID
    let date: Date
    let sourceText: String
    let sections: [HistorySection]
    var sourceLanguage: String? = nil   // detected language (for the History filter)
    // Bilingual chats the user had on this card, per language. OPTIONAL (added later →
    // old entries decode as nil), so restoring them on reopen never breaks old history.
    var conversations: [String: [ConversationMessage]]? = nil
}

@MainActor
final class HistoryStore: ObservableObject {

    @Published private(set) var entries: [HistoryEntry] = []

    private let defaults = UserDefaults.standard
    private let key = "historyEntries"

    /// Max entries kept (set from Preferences). Lowering it trims immediately.
    var maxEntries = 300 {
        didSet {
            guard entries.count > maxEntries else { return }
            entries = Array(entries.prefix(maxEntries))
            save()
        }
    }

    init() { load() }

    /// Records a new entry (most recent first). Ignores empty results.
    func record(sourceText: String, sections: [HistorySection], sourceLanguage: String? = nil,
                conversations: [String: [ConversationMessage]] = [:]) {
        let clean = sections.filter { !$0.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        guard !clean.isEmpty else { return }
        let entry = HistoryEntry(id: UUID(), date: Date(), sourceText: sourceText,
                                 sections: clean, sourceLanguage: sourceLanguage,
                                 conversations: conversations.isEmpty ? nil : conversations)
        entries.insert(entry, at: 0)
        if entries.count > maxEntries { entries = Array(entries.prefix(maxEntries)) }
        save()
    }

    func delete(_ id: UUID) {
        entries.removeAll { $0.id == id }
        save()
    }

    func clear() {
        entries.removeAll()
        save()
    }

    // MARK: Persistence

    private func save() {
        if let data = try? JSONEncoder().encode(entries) {
            defaults.set(data, forKey: key)
        }
    }

    private func load() {
        // LossyArray : une entrée corrompue est ignorée au lieu de faire perdre
        // TOUT l'historique (l'échec global laissait `entries` vide, et la
        // prochaine sauvegarde écrasait le blob).
        guard let data = defaults.data(forKey: key),
              let decoded = try? JSONDecoder().decode(LossyArray<HistoryEntry>.self, from: data) else { return }
        entries = decoded.elements
    }
}
