//
//  HistoryView.swift
//  Grammatix
//
//  The History tab: a list of every result the floating card produced (left),
//  with the selected entry's detail (right) — so the list stays visible while
//  browsing. Re-renders each section colour-coded (correction & rules).
//

import SwiftUI

struct HistoryView: View {
    @EnvironmentObject var services: ServiceContainer
    @State private var selectedID: HistoryEntry.ID?
    @State private var languageFilter: String?
    @State private var langByEntry: [UUID: String] = [:]   // detected-language cache ("" = unknown)

    private var entries: [HistoryEntry] { services.history.entries }

    /// The language of an entry: the stored value when present, otherwise detected
    /// from its corrected word (cached so old entries are filterable too).
    private func entryLanguage(_ e: HistoryEntry) -> String? {
        if let s = e.sourceLanguage, !s.isEmpty { return s }
        let cached = langByEntry[e.id]
        return (cached?.isEmpty == false) ? cached : nil
    }
    private var availableLanguages: [String] {
        Array(Set(entries.compactMap { entryLanguage($0) })).sorted()
    }
    private var filteredEntries: [HistoryEntry] {
        guard let lang = languageFilter else { return entries }
        return entries.filter { entryLanguage($0) == lang }
    }
    private var selectedEntry: HistoryEntry? { entries.first { $0.id == selectedID } }

    private func detectEntryLanguage(_ entry: HistoryEntry) -> String? {
        let corrected = entry.sections.first {
            $0.task == .correct || $0.title.hasPrefix("Correction")
        }?.content
        let basis = (corrected?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
            ? corrected! : entry.sourceText
        let trimmed = basis.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.contains(where: { $0.isWhitespace }) {
            return CombinedPromptBuilder.detectLanguageName(
                basis, priority: services.preferences.priorityLanguages)
        }
        return CombinedPromptBuilder.sourceLanguageUpfront(
            forWord: trimmed, priority: services.preferences.priorityLanguages)
    }

    private func refreshLanguages() {
        // Reconstruit le cache sur les ids VIVANTS uniquement : l'ancien code ne
        // purgeait jamais les entrées supprimées (fuite lente), et le
        // déclencheur `onChange(of: entries.count)` ratait le cas
        // suppression + ajout simultanés (count inchangé). Passer par les ids
        // couvre les deux.
        var map: [UUID: String] = [:]
        for e in entries {
            map[e.id] = langByEntry[e.id] ?? (detectEntryLanguage(e) ?? "")
        }
        langByEntry = map
    }

    var body: some View {
        Group {
            if entries.isEmpty {
                ContentUnavailableView(
                    "No history yet",
                    systemImage: "clock.arrow.circlepath",
                    description: Text("Results you generate appear here after the card closes.")
                )
            } else {
                HSplitView {
                    VStack(spacing: 0) {
                        // Header, mirroring Rules ("Rules · French") and
                        // Practice ("Decks · French"): title on the left, the
                        // SAME shared language control on the right — one UX
                        // for all three sections. Here it also offers "All
                        // languages".
                        // Le nom de la section est déjà en haut de la fenêtre :
                        // le répéter ici ne faisait que voler une ligne. À sa
                        // place, la commande qui appartient vraiment à cette
                        // liste, l'effacement, et le filtre de langue.
                        HStack {
                            Button(role: .destructive) { services.history.clear() } label: {
                                Label("Clear all", systemImage: "trash")
                            }
                            .buttonStyle(.borderless)
                            .disabled(entries.isEmpty)
                            Spacer()
                            LanguageScopeControl(selection: $languageFilter,
                                                 languages: availableLanguages,
                                                 allowAll: true)
                        }
                        .padding(.horizontal, 12)
                        .padding(.top, 8).padding(.bottom, 4)
                        // No divider: the quiet header and the spacing do the
                        // separating — a hairline here is just noise.

                        List(selection: $selectedID) {
                            ForEach(filteredEntries) { entry in
                                row(entry).tag(entry.id)
                            }
                            .onDelete { offsets in
                                for index in offsets { services.history.delete(filteredEntries[index].id) }
                            }
                        }
                        .scrollIndicators(.hidden)
                        Divider()
                        historyLimitFooter
                    }
                    // Middle list. macOS sizes the first split pane at its MIN width
                    // (the flexible detail pane eats the rest), so the default width
                    // is driven by minWidth — set it wide here.
                    .frame(minWidth: 494, idealWidth: 494, maxWidth: 720)

                    // The detail fills the rest, so there's no empty space beside
                    // the card and the divider stays draggable.
                    detailPane
                        .frame(minWidth: 440, maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .onChange(of: languageFilter) { _, _ in
            if let sel = selectedID, !filteredEntries.contains(where: { $0.id == sel }) {
                selectedID = filteredEntries.first?.id
            }
        }
        .onChange(of: entries.map(\.id)) { _, _ in refreshLanguages() }
        .onAppear {
            if selectedID == nil { selectedID = entries.first?.id }
            refreshLanguages()
        }
    }

    @ViewBuilder
    private var detailPane: some View {
        if let entry = selectedEntry {
            HistoryDetailView(entry: entry)
        } else {
            ContentUnavailableView(
                "Select a result",
                systemImage: "doc.text.magnifyingglass",
                description: Text("Pick an item on the left to see its details.")
            )
        }
    }

    /// How many results History keeps (older ones are trimmed automatically).
    private var historyLimitFooter: some View {
        HStack(spacing: 10) {
            Text("Entries to keep").font(.callout)
            Slider(value: Binding(
                get: { Double(services.preferences.historyLimit) },
                set: { services.preferences.historyLimit = min(max(Int($0.rounded()), 50), 200) }
            ), in: 50...200)
            Text("\(services.preferences.historyLimit)")
                .foregroundStyle(.secondary).monospacedDigit()
                .frame(width: 34, alignment: .trailing)
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .help("Older results beyond this number are removed automatically.")
    }

    private func row(_ entry: HistoryEntry) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(entry.sourceText)
                .font(.callout)
                .lineLimit(2)
            Text(entry.date, format: .dateTime.day().month().hour().minute())
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
    }
}

struct HistoryDetailView: View {
    @EnvironmentObject var services: ServiceContainer
    let entry: HistoryEntry
    private let groups: [ResultGroup]
    private let outputs: [UUID: String]

    init(entry: HistoryEntry) {
        self.entry = entry
        let built = Self.build(entry)
        self.groups = built.groups
        self.outputs = built.outputs
    }

    private var fonts: CardFonts { CardFonts(scale: 1.0) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .firstTextBaseline) {
                    Text(entry.date, format: .dateTime.weekday().day().month().year().hour().minute())
                        .font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    // Export this card as a TRANSPARENT PNG (alpha background,
                    // rounded corners cut out, the dark tint half-see-through) —
                    // drop it on any backdrop, e.g. the website's gradient, and
                    // the background shows through like the real glass card.
                    Button {
                        shareCardImage()
                    } label: {
                        Label(UIText.t("Share", in: services.preferences.appLanguage),
                              systemImage: "square.and.arrow.up")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("Save this card as a transparent PNG in Downloads")

                    // Reopen this result as the live floating card (cached content —
                    // no LLM call), so its actions (conversation, copy…) work again.
                    Button {
                        services.reopenHistoryCard(entry)
                    } label: {
                        Label(UIText.t("Reopen", in: services.preferences.appLanguage),
                              systemImage: "arrow.up.forward.app")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    // Reopen AND regenerate: same card, same selection, but a fresh
                    // answer from the model instead of the stored one. Pick ONE
                    // section, or the whole card — regenerating a rephrasing must
                    // never cost you a translation you were happy with.
                    Menu {
                        ForEach(Array(entry.sections.enumerated()), id: \.offset) { index, section in
                            Button(section.title) {
                                services.reopenHistoryCard(entry, refreshSection: index)
                            }
                        }
                        Divider()
                        Button(UIText.t("Everything", in: services.preferences.appLanguage)) {
                            services.reopenHistoryCard(entry, refresh: true)
                        }
                    } label: {
                        Label(UIText.t("Refresh", in: services.preferences.appLanguage),
                              systemImage: "arrow.clockwise")
                    }
                    .menuStyle(.button)
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .fixedSize()
                    .help("Reopen this card and regenerate one section, or all of them")
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text("Selection").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    Text(entry.sourceText)
                        .font(.callout).textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(services.preferences.liquidGlassWindow
                    ? AnyShapeStyle(.ultraThinMaterial)
                    : AnyShapeStyle(Color(nsColor: .controlBackgroundColor)),
                    in: RoundedRectangle(cornerRadius: 10))

                // The exact card appearance: same SectionCard components as the
                // live floating card, on a card-like dark backdrop.
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(groups) { group in
                        SectionCard(
                            group: group,
                            sourceText: entry.sourceText,
                            fonts: fonts,
                            pickerLanguages: [],
                            forcedLanguage: nil,
                            stateFor: { wid in
                                ResultViewModel.TaskState(output: outputs[wid] ?? "",
                                                          isLoading: false, error: nil)
                            },
                            onCopy: copy,
                            onReplace: copy,          // history: copy (no live selection)
                            onForceLanguage: { _ in },
                            canChangeLanguage: false,  // read-only archive
                            appLanguage: services.preferences.appLanguage
                        )
                    }
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .fill(services.preferences.liquidGlassWindow
                            ? AnyShapeStyle(.ultraThinMaterial)
                            : AnyShapeStyle(Color(red: 0.11, green: 0.12, blue: 0.13)))
                )
            }
            .padding(20)
        }
    }

    private func copy(_ text: String) {
        Clipboard.write(text, reason: "history copy button")
    }

    // MARK: Share as transparent PNG

    /// Renders the card OFF-SCREEN — same `SectionCard` components as the live
    /// card, on the card's rounded dark tint but NO opaque backdrop — and saves
    /// it as a 2× PNG with a real alpha channel to ~/Downloads, revealed in the
    /// Finder. The corners are cut out and the tint is semi-transparent, so the
    /// card composites onto any background (a website gradient, a slide) the
    /// way the real glass card sits over the screen.
    @MainActor
    private func shareCardImage() {
        // THE CARD AS DISPLAYED — same width, same zoom, same appearance. The
        // export mirrors the live panel: the saved card width × the saved zoom
        // decide the dimensions, the fonts scale with the zoom exactly like the
        // floating card's do, and the active card's own tint (shade + opacity)
        // paints the translucent background. What you share is what you saw.
        let z = min(max(CGFloat(services.preferences.cardZoom), 0.85), 1.8)
        let look = services.preferences.activeCard.appearance
        let exportWidth = CGFloat(services.preferences.panelWidth) * z
        let export = CardExportView(groups: groups,
                                    pendingWidgets: Self.pendingWidgets(
                                        for: entry, in: services.preferences.activeCard),
                                    outputs: outputs,
                                    sourceText: entry.sourceText,
                                    fonts: CardFonts(scale: z),
                                    zoom: z,
                                    colored: look.showColors,
                                    shade: look.backgroundShade,
                                    opacity: look.backgroundOpacity,
                                    appLanguage: services.preferences.appLanguage)
            // + the transparent margin around the card (the close dot lives in
            // it) — the CARD itself stays exactly `exportWidth` wide.
            .frame(width: exportWidth + 20 * z)
            .environment(\.colorScheme, .dark)
        let renderer = ImageRenderer(content: export)
        renderer.scale = 2      // retina-crisp at the exact on-screen size
        guard let cg = renderer.cgImage else { return }
        let rep = NSBitmapImageRep(cgImage: cg)
        guard let data = rep.representation(using: .png, properties: [:]) else { return }

        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        let name = "Grammatix card \(formatter.string(from: Date())).png"
        guard let downloads = FileManager.default.urls(for: .downloadsDirectory,
                                                       in: .userDomainMask).first else { return }
        let url = downloads.appendingPathComponent(name)
        do {
            try data.write(to: url)
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } catch {
            GrammatixLog.log("history", "share failed — \(error.localizedDescription)")
        }
    }

    // MARK: Rebuild the card's groups (translations merged) + the output map.

    /// The card's actions that this entry never ran — i.e. the chips that were
    /// still waiting at the bottom of the card when it was on screen. Matched by
    /// TASK, because a history entry stores its sections, not the widget IDs.
    private static func pendingWidgets(for entry: HistoryEntry, in card: Card) -> [WidgetSpec] {
        let ran = Set(entry.sections.map { resolveTask($0) })
        return card.expandedWidgets.filter { $0.isOnDemand && !ran.contains($0.task) }
    }

    private static func build(_ entry: HistoryEntry) -> (groups: [ResultGroup], outputs: [UUID: String]) {
        var groups: [ResultGroup] = []
        var outputs: [UUID: String] = [:]
        var translations: [ResultGroup.Item] = []
        var translationSlot: Int?
        var translationColor: String?

        for (i, section) in entry.sections.enumerated() {
            let task = resolveTask(section)
            let wid = UUID()
            outputs[wid] = section.content
            if task == .translate {
                if translationSlot == nil { translationSlot = groups.count }
                if translationColor == nil { translationColor = section.colorHex }
                translations.append(.init(widgetID: wid,
                                          label: section.language ?? translationLabel(section.title)))
            } else {
                let label = (task == .conjugate)
                    ? (section.language ?? translationLabel(section.title)) : nil
                groups.append(ResultGroup(
                    id: "\(entry.id.uuidString)-\(i)",
                    task: task,
                    items: [.init(widgetID: wid, label: label)],
                    colorHex: section.colorHex
                ))
            }
        }
        if !translations.isEmpty {
            let g = ResultGroup(id: "\(entry.id.uuidString)-translation", task: .translate,
                                items: translations, colorHex: translationColor)
            groups.insert(g, at: min(translationSlot ?? groups.count, groups.count))
        }
        return (groups, outputs)
    }

    private static func resolveTask(_ section: HistorySection) -> LLMTask {
        if let t = section.task { return t }
        let title = section.title
        if title.hasPrefix("Grammar") { return .rules }
        if title.hasPrefix("Rephrasing") { return .rephrase }
        if title.hasPrefix("Conjugation") { return .conjugate }
        if title.hasPrefix("Translation") { return .translate }
        if title.hasPrefix("Synonyms") { return .synonyms }
        if title.hasPrefix("Antonyms") { return .antonyms }
        return .correct
    }

    private static func translationLabel(_ title: String) -> String? {
        // "Translation · English" → "English"
        if let r = title.range(of: "·") {
            return String(title[r.upperBound...]).trimmingCharacters(in: .whitespaces)
        }
        return nil
    }
}

// MARK: - Card export (transparent PNG for sharing)

/// The card as a self-contained, render-anywhere view: the "Grammatix" header,
/// the real `SectionCard` components, the rounded dark tint — and NOTHING
/// opaque behind it. `ImageRenderer` keeps the alpha channel, so everything
/// outside the rounded rectangle is fully transparent and the tint itself lets
/// the destination background glow through, like the live glass card does.
private struct CardExportView: View {
    let groups: [ResultGroup]
    /// The card's on-demand actions — the row of chips at the bottom of the live
    /// card. The export used to stop after the sections, so a shared card silently
    /// lost the part that shows everything ELSE Grammatix can do on that selection.
    var pendingWidgets: [WidgetSpec] = []
    let outputs: [UUID: String]
    let sourceText: String
    let fonts: CardFonts
    let zoom: CGFloat
    let colored: Bool
    let shade: Double
    let opacity: Double
    /// Interface language, so the card's own chrome (e.g. "Nothing to correct.")
    /// is exported in the language the user actually reads.
    var appLanguage: String = "English"

    var body: some View {
        VStack(alignment: .leading, spacing: 12 * zoom) {
            HStack(spacing: 6) {
                Image(systemName: "rectangle.on.rectangle")
                    .font(.system(size: 12 * zoom, weight: .semibold))
                Text("Grammatix").font(fonts.sectionTitle)
            }
            .foregroundStyle(Color.white.opacity(0.82))

            ForEach(Array(groups.enumerated()), id: \.element.id) { index, group in
                if !colored, index > 0 { Divider() }
                SectionCard(
                    group: group,
                    sourceText: sourceText,
                    fonts: fonts,
                    pickerLanguages: [],
                    forcedLanguage: nil,
                    stateFor: { wid in
                        ResultViewModel.TaskState(output: outputs[wid] ?? "",
                                                  isLoading: false, error: nil)
                    },
                    onCopy: { _ in },
                    onReplace: { _ in },
                    onForceLanguage: { _ in },
                    canChangeLanguage: false,
                    colored: colored,
                    appLanguage: appLanguage
                )
            }

            // The bottom row, exactly as the live card draws it: a divider in the
            // minimal look, then the chips. Rendered as plain, non-interactive
            // content — an image has nothing to tap.
            if !pendingWidgets.isEmpty {
                if !colored {
                    Divider().opacity(0.5).padding(.vertical, 2 * zoom)
                }
                OnDemandChipsRow(widgets: pendingWidgets, fonts: fonts,
                                 colored: colored) { _ in }
            }
        }
        // The live card's geometry, verbatim: 14pt padding and the 18pt corner
        // radius, both scaled by the zoom — so the export IS the card as it
        // stood on screen, to the point.
        .padding(14 * zoom)
        .background(
            // The card's OWN tint (the appearance's shade + opacity), on a
            // transparent canvas: everything outside the rounded shape is pure
            // alpha, and the tint itself is exactly as see-through as the live
            // card's, so the destination background (the website's gradient)
            // shows through it like the screen does behind the real card. The
            // only thing a flat file cannot carry is the live blur — on the
            // site, a CSS backdrop-filter can supply it if wanted.
            RoundedRectangle(cornerRadius: 18 * zoom, style: .continuous)
                .fill(Color(white: shade).opacity(opacity))
        )
        // The red close dot — the card's signature. Same size, same colour and
        // same corner geometry as the live card's `CloseDot` at rest (centre
        // sitting on the rounded corner), so the export keeps the one detail
        // that says "this is a real floating window", not a flat mockup.
        .overlay(alignment: .topTrailing) {
            let cornerInset = 18.0 * zoom * (1 - 1 / 2.0.squareRoot())
            let off = 9.0 * zoom - cornerInset
            Circle()
                .fill(Color(red: 1.0, green: 0.46, blue: 0.45))
                .frame(width: 18 * zoom, height: 18 * zoom)
                .scaleEffect(0.92)
                .offset(x: off, y: -off)
        }
        .padding(10 * zoom)   // room so the dot is never clipped by the render
    }
}
