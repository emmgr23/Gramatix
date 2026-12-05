//
//  MemoryStore.swift
//  Grammatix
//
//  The user's CURATED memory: durable facts and preferences that tailor the AI's
//  output. This is the "declarative" half of the app's memory — the automatic half
//  (fautes → règles → faiblesses) a disparu avec la version 2.
//
//  MODEL: every memory belongs to a LANGUAGE (there is no global bucket). The user
//  adds language buckets in the Memory tab; each bucket has its own priority order
//  (drag to reorder) and its own per-request limit (default 3). For a request in
//  language L, the top `limit(L)` enabled memories of bucket L — in the user's
//  order — are folded into the prompt. Predictable, bounded, and token-aware.
//
//  Stored locally today (UserDefaults).
//

import Foundation
import Combine

struct MemoryEntry: Identifiable, Codable, Equatable, Hashable {
    let id: UUID
    var text: String
    var enabled: Bool
    let createdAt: Date
    /// The language bucket this memory belongs to (English name). `nil` = legacy
    /// "unassigned" (from before the language model) — surfaced so the user can
    /// assign it, never silently dropped.
    var language: String?
    /// Optional action scope — an LLMTask rawValue; nil = all actions.
    var actionRaw: String?

    var task: LLMTask? {
        get { actionRaw.flatMap { LLMTask(rawValue: $0) } }
        set { actionRaw = newValue?.rawValue }
    }

    init(id: UUID = UUID(), text: String, enabled: Bool = true, createdAt: Date = Date(),
         language: String? = nil, actionRaw: String? = nil) {
        self.id = id
        self.text = text
        self.enabled = enabled
        self.createdAt = createdAt
        self.language = language
        self.actionRaw = actionRaw
    }

    enum CodingKeys: String, CodingKey { case id, text, enabled, createdAt, language, actionRaw }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id        = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        text      = try c.decodeIfPresent(String.self, forKey: .text) ?? ""
        enabled   = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        language  = try c.decodeIfPresent(String.self, forKey: .language)
        actionRaw = try c.decodeIfPresent(String.self, forKey: .actionRaw)
    }
}

@MainActor
final class MemoryStore: ObservableObject {

    @Published private(set) var entries: [MemoryEntry] = []
    /// Language buckets the user has added, in display order.
    @Published private(set) var languageBuckets: [String] = []
    /// Per-language "applied per request" limit (default 3).
    @Published private(set) var limits: [String: Int] = [:]

    private let defaults = UserDefaults.standard
    private let entriesKey = "memoryEntries"
    private let bucketsKey = "memoryLanguageBuckets"
    private let limitsKey = "memoryLimits"

    private let defaultLimit = 3
    private let maxInjected = 25
    private let maxCharsPerEntry = 240

    init() {
        load()
        // Make sure every language used by an entry has a bucket.
        for l in Set(entries.compactMap { $0.language }) where !languageBuckets.contains(l) {
            languageBuckets.append(l)
        }
    }

    // MARK: Buckets & limits

    /// True when there are legacy memories with no language assigned yet.
    var hasUnassigned: Bool { entries.contains { $0.language == nil && !$0.text.trimmed.isEmpty } }

    func limit(for language: String) -> Int { limits[language] ?? defaultLimit }

    func setLimit(_ n: Int, for language: String) {
        limits[language] = max(1, min(15, n))
        saveLimits()
    }

    func addLanguage(_ language: String) {
        guard !language.isEmpty, !languageBuckets.contains(language) else { return }
        languageBuckets.append(language)
        if limits[language] == nil { limits[language] = defaultLimit }
        saveBuckets(); saveLimits()
    }

    /// Remove a language bucket AND all its memories.
    func removeLanguage(_ language: String) {
        languageBuckets.removeAll { $0 == language }
        limits[language] = nil
        entries.removeAll { $0.language == language }
        saveAll()
    }

    // MARK: Per-bucket reads

    /// Memories of a bucket, in priority order. Pass nil for the "unassigned" bucket.
    func entries(for language: String?) -> [MemoryEntry] {
        entries.filter { $0.language == language }
    }

    /// How many of a bucket's memories are enabled (drives the "X active" badge).
    func enabledCount(for language: String?) -> Int {
        entries.filter { $0.language == language && $0.enabled && !$0.text.trimmed.isEmpty }.count
    }

    /// Whether an entry is applied: enabled AND within the top `limit` of its bucket.
    func isApplied(_ entry: MemoryEntry) -> Bool {
        guard entry.enabled, let l = entry.language else { return false }
        let enabledBucket = entries.filter { $0.language == l && $0.enabled && !$0.text.trimmed.isEmpty }
        guard let idx = enabledBucket.firstIndex(where: { $0.id == entry.id }) else { return false }
        return idx < limit(for: l)
    }

    // MARK: Mutations

    func add(_ text: String, language: String?) {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        // New memory goes to the TOP of its bucket (highest priority) — insert
        // before the first entry of the same language, else at the front.
        let entry = MemoryEntry(text: clean, language: language)
        if let firstIdx = entries.firstIndex(where: { $0.language == language }) {
            entries.insert(entry, at: firstIdx)
        } else {
            entries.insert(entry, at: 0)
        }
        saveEntries()
    }

    func update(_ id: UUID, text: String) {
        guard let i = entries.firstIndex(where: { $0.id == id }) else { return }
        entries[i].text = text
        saveEntries()
    }

    func setEnabled(_ id: UUID, _ enabled: Bool) {
        guard let i = entries.firstIndex(where: { $0.id == id }) else { return }
        entries[i].enabled = enabled
        saveEntries()
    }

    func setAction(_ id: UUID, _ task: LLMTask?) {
        guard let i = entries.firstIndex(where: { $0.id == id }) else { return }
        entries[i].task = task
        saveEntries()
    }

    /// Assign a language to a (legacy unassigned, or any) memory.
    func setLanguage(_ id: UUID, _ language: String?) {
        guard let i = entries.firstIndex(where: { $0.id == id }) else { return }
        entries[i].language = language
        if let l = language { addLanguage(l) }
        saveEntries()
    }

    func delete(_ id: UUID) {
        entries.removeAll { $0.id == id }
        saveEntries()
    }

    /// Reorder within ONE bucket (drag & drop), keeping other buckets in place.
    /// (Reimplements SwiftUI's `move(fromOffsets:toOffset:)` so the store needn't
    /// import SwiftUI.)
    func move(language: String?, fromOffsets: IndexSet, toOffset: Int) {
        let positions = entries.indices.filter { entries[$0].language == language }
        var bucket = positions.map { entries[$0] }
        let moving = fromOffsets.sorted().map { bucket[$0] }
        for i in fromOffsets.sorted(by: >) { bucket.remove(at: i) }
        let adjusted = toOffset - fromOffsets.filter { $0 < toOffset }.count
        bucket.insert(contentsOf: moving, at: min(max(adjusted, 0), bucket.count))
        for (i, pos) in positions.enumerated() { entries[pos] = bucket[i] }
        saveEntries()
    }

    // MARK: Prompt injection

    /// The block for ONE request, already scoped to `language` and `tasks`: the top
    /// `limit(language)` enabled memories of that language bucket, in the user's
    /// priority order. Empty when the language is unknown or has no active memory.
    func promptBlock(language: String?, tasks: [LLMTask]) -> String {
        guard let l = language else { return "" }   // no language → nothing to inject
        let taskSet = Set(tasks)
        // LE FILTRE PAR ACTION S'APPLIQUE AVANT LES PLAFONDS. Avant, le
        // `prefix(limit)` passait d'abord : des mémoires limitées à une autre
        // action consommaient les créneaux, et un bucket dont le haut de liste
        // était « translation only » n'injectait RIEN pour une correction alors
        // que des mémoires génériques attendaient juste derrière.
        let items = entries
            .filter { entry in
                entry.language == l && entry.enabled && !entry.text.trimmed.isEmpty
                    && (entry.task == nil || taskSet.isEmpty || taskSet.contains(entry.task!))
            }
            .prefix(min(limit(for: l), maxInjected))
            .map { entry -> String in
                let prefix = entry.task.map { "(only for the \(Self.taskEnglish($0)) section) " } ?? ""
                return "- " + prefix + String(entry.text.trimmed.prefix(maxCharsPerEntry))
            }
        guard !items.isEmpty else { return "" }
        return """
        USER MEMORY — durable facts and preferences about this user. Apply them to every section when relevant (e.g. spelling variant, tone/register, domain vocabulary, the user's name). Some items carry a condition in (parentheses) — apply those ONLY when the condition matches. They must NEVER change the meaning of the input, translate it against the requested language, or introduce a mistake; if a memory item conflicts with a section's own rules, the section's rules win:
        \(items.joined(separator: "\n"))
        """
    }

    /// Estimated extra prompt tokens for a language bucket (~4 chars/token).
    func estimatedTokens(for language: String?) -> Int {
        guard let l = language else { return 0 }
        let top = entries
            .filter { $0.language == l && $0.enabled && !$0.text.trimmed.isEmpty }
            .prefix(limit(for: l))
        guard !top.isEmpty else { return 0 }
        let chars = top.reduce(0) { $0 + min($1.text.trimmed.count, maxCharsPerEntry) }
        return max(1, (chars + 200) / 4)
    }

    private static func taskEnglish(_ t: LLMTask) -> String {
        switch t {
        case .correct:    return "correction"
        case .rules:      return "grammar rules"
        case .rephrase:   return "rephrasing"
        case .translate:  return "translation"
        case .synonyms:   return "synonyms"
        case .antonyms:   return "antonyms"
        case .conjugate:  return "conjugation"
        case .tone:       return "tone rewrite"
        case .define:     return "definition"
        case .styleCheck: return "style check"
        case .custom:     return "custom"
        case .pronounce:  return "pronunciation"
        case .wordFamily: return "word family"
        case .falseFriends: return "false friends"
        case .etymology:  return "etymology"
        case .explain:    return "explain"
        }
    }

    // MARK: Persistence

    private func saveEntries() {
        if let data = try? JSONEncoder().encode(entries) { defaults.set(data, forKey: entriesKey) }
    }
    private func saveBuckets() { defaults.set(languageBuckets, forKey: bucketsKey) }
    private func saveLimits() {
        if let data = try? JSONEncoder().encode(limits) { defaults.set(data, forKey: limitsKey) }
    }
    private func saveAll() { saveEntries(); saveBuckets(); saveLimits() }

    private func load() {
        // LossyArray : une entrée corrompue est ignorée au lieu de vider toute
        // la mémoire de l'utilisateur (que la prochaine sauvegarde aurait écrasée).
        if let data = defaults.data(forKey: entriesKey),
           let decoded = try? JSONDecoder().decode(LossyArray<MemoryEntry>.self, from: data) {
            entries = decoded.elements
        }
        languageBuckets = (defaults.array(forKey: bucketsKey) as? [String]) ?? []
        if let data = defaults.data(forKey: limitsKey),
           let decoded = try? JSONDecoder().decode([String: Int].self, from: data) {
            limits = decoded
        }
    }
}

private extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}
