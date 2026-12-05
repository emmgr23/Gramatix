//
//  MemoryView.swift
//  Grammatix
//
//  The Memory tab. Memories are organised BY LANGUAGE: a bar of language tabs at
//  the top, each its own bucket with its own priority order (drag to reorder) and
//  its own per-request limit (default 3, set right above the add field). For a
//  request in a language, the top N memories of that bucket — in the user's order
//  — are applied; the rest stay visible but greyed ("over limit").
//

import SwiftUI

/// The dedicated Memory tab (sidebar).
struct MemoryTabView: View {
    var body: some View { MemorySection() }
}

struct MemorySection: View {
    @EnvironmentObject var services: ServiceContainer
    @State private var newText = ""
    @State private var tab: Tab?
    @FocusState private var addFocused: Bool

    enum Tab: Hashable { case language(String); case unassigned }

    private var store: MemoryStore { services.memory }
    private var lang: String { services.preferences.appLanguage }
    private func L(_ s: String) -> String { UIText.t(s, in: lang) }
    private func langName(_ l: String) -> String { UIText.language(l, in: lang) }

    static let scopeActions: [LLMTask] = [
        .correct, .rules, .rephrase, .translate, .synonyms, .antonyms,
        .conjugate, .tone, .define, .styleCheck,
    ]

    /// Languages that can still be added (priority languages first, then common).
    private var addableLanguages: [String] {
        let common = ["English", "French", "Spanish", "German", "Italian", "Portuguese", "Dutch", "Russian"]
        var pool = services.preferences.priorityLanguages
        for l in common where !pool.contains(l) { pool.append(l) }
        return pool.filter { !store.languageBuckets.contains($0) }
    }

    /// The bucket language for the selected tab (nil for the unassigned tab).
    private var bucketLanguage: String? {
        if case .language(let l) = tab { return l }
        return nil
    }
    private var isRealLanguage: Bool { if case .language = tab { return true }; return false }

    var body: some View {
        // Le titre « Memory » n'est plus dessiné ici : il est dans la barre
        // d'outils, comme celui de toutes les autres sections. Ce doublon
        // chevauchait le titre de la fenêtre.
        // `.filling` : la liste des mémoires défile toute seule. L'enfermer dans
        // un ScrollView figeait la fenêtre.
        SectionPage(fill: .filling,
                    subtitle: L("Things Grammatix remembers about you — applied to every correction and translation.")) {
            activeBadge
            languageBar

            if isRealLanguage || (tab == .unassigned && store.hasUnassigned) {
                if isRealLanguage { limitRow; addRow }
                if tab == .unassigned {
                    Text(L("These memories have no language yet — assign one so they can be applied."))
                        .font(.caption).foregroundStyle(.secondary)
                }
                memoryList
            } else {
                emptyState
            }
        }
        .onAppear { ensureSelection() }
        .onChange(of: store.languageBuckets) { _, _ in ensureSelection() }
    }

    private func ensureSelection() {
        let valid: Bool = {
            switch tab {
            case .language(let l): return store.languageBuckets.contains(l)
            case .unassigned:      return store.hasUnassigned
            case nil:              return false
            }
        }()
        if !valid {
            if let first = store.languageBuckets.first { tab = .language(first) }
            else if store.hasUnassigned { tab = .unassigned }
            else { tab = nil }
        }
    }

    // MARK: Header

    /// Le compteur de mémoires actives, seul rescapé de l'ancien en-tête.
    /// Aligné à droite pour ne pas concurrencer le titre de la barre d'outils.
    @ViewBuilder
    private var activeBadge: some View {
        if let l = bucketLanguage, store.enabledCount(for: l) > 0 {
            HStack {
                Spacer()
                Text("\(store.enabledCount(for: l)) \(L("active"))")
                    .font(.caption.weight(.semibold)).foregroundStyle(Color.accentColor)
                    .padding(.horizontal, 9).padding(.vertical, 3)
                    .background(Color.accentColor.opacity(0.15), in: Capsule())
            }
        }
    }

    // MARK: Language tabs

    private var languageBar: some View {
        HStack(spacing: 8) {
            if store.hasUnassigned {
                pill(title: L("Unassigned"), active: tab == .unassigned,
                     systemImage: "questionmark.circle") { tab = .unassigned }
            }
            ForEach(store.languageBuckets, id: \.self) { l in
                pill(title: langName(l), active: tab == .language(l),
                     systemImage: "globe") { tab = .language(l) }
            }
            addLanguageMenu
            Spacer(minLength: 0)
        }
    }

    private var addLanguageMenu: some View {
        Menu {
            if addableLanguages.isEmpty {
                Text(L("All languages added"))
            } else {
                ForEach(addableLanguages, id: \.self) { l in
                    Button(langName(l)) { store.addLanguage(l); tab = .language(l) }
                }
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "plus").font(.caption2.weight(.bold))
                Text(L("Language")).font(.caption.weight(.medium))
            }
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(Color.primary.opacity(0.06), in: Capsule())
            .foregroundStyle(.secondary)
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
    }

    private func pill(title: String, active: Bool, systemImage: String,
                      action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: systemImage).font(.caption2)
                Text(title).font(.caption.weight(.medium))
            }
            .padding(.horizontal, 11).padding(.vertical, 5)
            .background(active ? Color.accentColor.opacity(0.20) : Color.primary.opacity(0.06),
                        in: Capsule())
            .overlay(Capsule().stroke(active ? Color.accentColor.opacity(0.55) : .clear, lineWidth: 1))
            .foregroundStyle(active ? Color.accentColor : .secondary)
        }
        .buttonStyle(.plain)
    }

    // MARK: Limit + cost (per language, above the add field)

    @ViewBuilder
    private var limitRow: some View {
        if let l = bucketLanguage {
            HStack(spacing: 12) {
                Label("≈ \(store.estimatedTokens(for: l)) \(L("tokens/request"))", systemImage: "bolt.fill")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Stepper(value: Binding(get: { store.limit(for: l) },
                                       set: { store.setLimit($0, for: l) }),
                        in: 1...15) {
                    Text("\(L("Applied per request")): \(store.limit(for: l))")
                        .font(.caption).foregroundStyle(.secondary)
                }
                .fixedSize()
            }
            Text(L("The top ones (drag to reorder) are applied; the rest are kept but greyed out."))
                .font(.caption2).foregroundStyle(.tertiary)
        }
    }

    // MARK: Add field

    @ViewBuilder
    private var addRow: some View {
        HStack(spacing: 12) {
            Image(systemName: "plus")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(addFocused ? Color.accentColor : .secondary)
            TextField(L("Add something to remember…"), text: $newText)
                .textFieldStyle(.plain).font(.body)
                .focused($addFocused)
                .onSubmit(commitNew)
            if !newText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Button(L("Add"), action: commitNew)
                    .buttonStyle(.borderedProminent).controlSize(.small)
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 14)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
            .strokeBorder(addFocused ? Color.accentColor.opacity(0.55) : Color.primary.opacity(0.09),
                          lineWidth: addFocused ? 1.5 : 1))
        .animation(.easeInOut(duration: 0.15), value: addFocused)
    }

    private func commitNew() {
        store.add(newText, language: bucketLanguage)
        newText = ""
    }

    // MARK: Memory list (reorderable)

    private var memoryList: some View {
        List {
            ForEach(store.entries(for: bucketLanguage)) { entry in
                MemoryRow(entry: entry, lang: lang,
                          applied: store.isApplied(entry),
                          languages: assignLanguages,
                          actions: Self.scopeActions,
                          onToggle: { store.setEnabled(entry.id, $0) },
                          onCommit: { store.update(entry.id, text: $0) },
                          onAction: { store.setAction(entry.id, $0) },
                          onAssignLanguage: { store.setLanguage(entry.id, $0) },
                          onDelete: { store.delete(entry.id) })
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                    .listRowBackground(Color.clear)
            }
            .onMove { from, to in
                store.move(language: bucketLanguage, fromOffsets: from, toOffset: to)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
    }

    /// Languages offered when assigning an unassigned memory.
    private var assignLanguages: [String] {
        var pool = store.languageBuckets
        for l in addableLanguages where !pool.contains(l) { pool.append(l) }
        return pool
    }

    // MARK: Empty state

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "globe.badge.chevron.backward")
                .font(.system(size: 34)).foregroundStyle(.secondary)
            Text(L("No languages yet")).font(.headline)
            Text(L("Add a language to start remembering things in it."))
                .font(.subheadline).foregroundStyle(.secondary)
            Menu {
                ForEach(addableLanguages, id: \.self) { l in
                    Button(langName(l)) { store.addLanguage(l); tab = .language(l) }
                }
            } label: {
                Label(L("Add a language"), systemImage: "plus")
            }
            .menuStyle(.borderlessButton).fixedSize().padding(.top, 4)
        }
        .frame(maxWidth: .infinity).padding(.vertical, 60)
    }
}

// MARK: - One memory row

private struct MemoryRow: View {
    let entry: MemoryEntry
    let lang: String
    let applied: Bool
    let languages: [String]
    let actions: [LLMTask]
    let onToggle: (Bool) -> Void
    let onCommit: (String) -> Void
    let onAction: (LLMTask?) -> Void
    let onAssignLanguage: (String?) -> Void
    let onDelete: () -> Void

    @State private var text: String = ""
    @FocusState private var focused: Bool

    private func L(_ s: String) -> String { UIText.t(s, in: lang) }
    private func langName(_ l: String) -> String { UIText.language(l, in: lang) }
    private func taskName(_ t: LLMTask) -> String { UIText.t(Self.taskKey(t), in: lang) }

    private var overLimit: Bool { entry.enabled && !applied && entry.language != nil }

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            Toggle("", isOn: Binding(get: { entry.enabled }, set: { onToggle($0) }))
                .labelsHidden().toggleStyle(.switch).controlSize(.small)

            VStack(alignment: .leading, spacing: 8) {
                TextField("", text: $text)
                    .textFieldStyle(.plain).font(.body)
                    .focused($focused)
                    .onSubmit { onCommit(text) }
                    .onChange(of: focused) { _, f in if !f { onCommit(text) } }

                HStack(spacing: 8) {
                    if entry.language == nil { assignLanguageMenu }
                    actionMenu
                    if overLimit { overLimitBadge }
                }
            }

            Spacer(minLength: 8)

            Button(action: onDelete) {
                Image(systemName: "xmark.circle.fill").font(.system(size: 15)).foregroundStyle(.secondary)
            }
            .buttonStyle(.plain).help("Delete")
        }
        .padding(.horizontal, 16).padding(.vertical, 14)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .opacity(entry.enabled ? (applied || entry.language == nil ? 1 : 0.5) : 0.5)
        .onAppear { text = entry.text }
        .onChange(of: entry.text) { _, v in if !focused { text = v } }
    }

    private var overLimitBadge: some View {
        Text(L("over limit"))
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 7).padding(.vertical, 2)
            .background(Color.orange.opacity(0.18), in: Capsule())
            .foregroundStyle(.orange)
    }

    private var assignLanguageMenu: some View {
        Menu {
            ForEach(languages, id: \.self) { l in
                Button(langName(l)) { onAssignLanguage(l) }
            }
        } label: {
            chip(icon: "globe.badge.chevron.backward", text: L("Assign a language"), active: true)
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
    }

    private var actionMenu: some View {
        Menu {
            Button(L("All actions")) { onAction(nil) }
            Divider()
            ForEach(actions, id: \.self) { t in
                Button(taskName(t)) { onAction(t) }
            }
        } label: {
            chip(icon: "wand.and.stars",
                 text: entry.task.map(taskName) ?? L("All actions"),
                 active: entry.task != nil)
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
    }

    private func chip(icon: String, text: String, active: Bool) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon).font(.system(size: 9, weight: .semibold))
            Text(text).font(.caption)
        }
        .padding(.horizontal, 8).padding(.vertical, 3)
        .background(active ? Color.accentColor.opacity(0.16) : Color.primary.opacity(0.06), in: Capsule())
        .foregroundStyle(active ? Color.accentColor : .secondary)
    }

    static func taskKey(_ t: LLMTask) -> String {
        switch t {
        case .correct:    return "Correction"
        case .rules:      return "Grammar rules"
        case .rephrase:   return "Rephrasing"
        case .translate:  return "Translation"
        case .synonyms:   return "Synonyms"
        case .antonyms:   return "Antonyms"
        case .conjugate:  return "Conjugation"
        case .tone:       return "Tone"
        case .define:     return "Define"
        case .styleCheck: return "Style check"
        case .custom:     return "Custom"
        case .pronounce:  return "Pronunciation"
        case .wordFamily: return "Word family"
        case .falseFriends: return "False friends"
        case .etymology:  return "Etymology"
        case .explain:    return "Explain"
        }
    }
}
