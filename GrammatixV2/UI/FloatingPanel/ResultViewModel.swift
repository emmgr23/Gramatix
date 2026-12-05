//
//  ResultViewModel.swift
//  Grammatix
//
//  Drives the floating panel. Runs ONE combined LLM call for all configured
//  widgets and parses the streamed response into per-widget state — much faster
//  than one generation per widget.
//

import SwiftUI
import Combine

/// Session-wide result cache: one entry per (widget fingerprint, text, language,
/// backend). Re-triggering the same selection, switching cards in the panel, or
/// deepening twice costs ZERO tokens — the section is replayed instantly.
/// In-memory only (cleared on quit), capped, LRU eviction.
@MainActor
enum PanelResultCache {
    private static var store: [String: String] = [:]
    private static var order: [String] = []
    private static let cap = 120

    /// The widget's identity inside a cache key — everything that changes what the
    /// model is asked for, and nothing else.
    static func spec(for widget: WidgetSpec) -> String {
        [widget.task.rawValue, widget.language ?? "", widget.tone ?? "",
         widget.customName ?? "", widget.customPrompt ?? "",
         widget.count.map(String.init) ?? "",
         widget.tenses?.joined(separator: ",") ?? ""].joined(separator: "|")
    }

    static func key(widget: WidgetSpec, text: String, language: String?,
                    detailed: Bool, backend: String, memory: String = "") -> String {
        let spec = spec(for: widget)
        // The memory folded into the prompt changes the output, so it MUST be part
        // of the key — otherwise re-running the same text serves results generated
        // under a different memory (stale). A short fingerprint keeps the key small.
        let memoryTag = memory.isEmpty ? "" : String(memory.hashValue)
        return "\(spec)§\(language ?? "")§\(detailed)§\(backend)§\(memoryTag)§\(text)"
    }

    static func get(_ key: String) -> String? {
        guard let value = store[key] else { return nil }
        // LRU refresh.
        if let i = order.firstIndex(of: key) { order.remove(at: i); order.append(key) }
        return value
    }

    static func set(_ key: String, _ value: String) {
        guard !value.isEmpty else { return }
        if store[key] == nil { order.append(key) }
        store[key] = value
        while order.count > cap { store[order.removeFirst()] = nil }
    }

    /// Drop the cached result of ONE section for this selection, leaving every
    /// other section's cache intact — so regenerating a single rephrasing can
    /// never disturb a translation the user is happy with.
    static func invalidate(widget: WidgetSpec, text: String) {
        let prefix = spec(for: widget) + "\u{00A7}"
        let suffix = "\u{00A7}" + text
        let doomed = order.filter { $0.hasPrefix(prefix) && $0.hasSuffix(suffix) }
        guard !doomed.isEmpty else { return }
        for key in doomed { store[key] = nil }
        order.removeAll { $0.hasPrefix(prefix) && $0.hasSuffix(suffix) }
    }

    /// Drop every section cached for THIS selection, whatever the widget, target
    /// language, backend or memory. The cache is what makes a re-trigger on the
    /// same sentence free, which is the behaviour we want by default — but a
    /// refresh the user explicitly asked for must reach the model, otherwise the
    /// button replays the very answer the user rejected.
    static func invalidate(text: String) {
        let suffix = "\u{00A7}" + text          // the key ends with "§<text>"
        let doomed = order.filter { $0.hasSuffix(suffix) }
        guard !doomed.isEmpty else { return }
        for key in doomed { store[key] = nil }
        order.removeAll { $0.hasSuffix(suffix) }
        GrammatixLog.llm("cache — dropped \(doomed.count) cached section(s) for this selection (manual refresh)")
    }
}

@MainActor
/// Un appel déjà lancé, mis de côté le temps que l'acteur principal se libère.
/// Voir le commentaire de `execute` : il existe uniquement pour que la requête
/// réseau parte pendant le premier dessin de la carte, et non après.
private struct PrewarmedCall {
    let stream: AsyncStream<String>
    let continuation: AsyncStream<String>.Continuation
    let usage: UsageBox
    let work: Task<Result<String, Error>, Never>
    let startedAt: Date
}

final class ResultViewModel: ObservableObject {

    struct TaskState {
        var output: String = ""
        var isLoading: Bool = true
        var error: String?
    }

    let sourceText: String
    /// The card's widgets. Mutable so a translation row's target language can be
    /// swapped live from the card (re-generating just that row).
    @Published private(set) var widgets: [WidgetSpec]
    @Published var states: [UUID: TaskState] = [:]

    /// VRAI TANT QU'UNE SECTION ATTEND ENCORE SA RÉPONSE.
    ///
    /// Sert au contrôleur de panneau, qui n'a pas le droit de recalculer la
    /// largeur de la carte de la même façon pendant l'arrivée du contenu et une
    /// fois qu'il est posé : tant que ça arrive, chaque nouvelle section change
    /// la forme mesurée, et suivre cette forme à la trace fait sauter la carte.
    var isStreaming: Bool { states.values.contains { $0.isLoading } }
    /// Card width — the controller widens it when content gets tall, so the card
    /// stays in reasonable proportions instead of growing only downward.
    @Published var cardWidth: CGFloat = 400
    /// Uniform zoom applied to the whole card (window + text together) via the
    /// bottom-right grip. 1.0 = normal size (the minimum — never smaller, so it
    /// can't clip); the controller caps the maximum. Double-click resets to 1.0.
    @Published var zoom: CGFloat = 1.0

    private let router: LLMRouter
    /// Toutes les tâches en vol pour la génération courante. Un handle unique se
    /// faisait écraser par chaque `execute` (un widget on-demand lancé pendant le
    /// stream initial rendait la tâche initiale inannulable) ; ici, `cancel()`
    /// annule TOUT ce qui court.
    private var jobs: [Task<Void, Never>] = []
    /// Numéro de génération, incrémenté par `cancel()`. Toute écriture d'état
    /// issue d'une génération antérieure est ignorée : sans ce garde, une
    /// réponse annulée (rerun, refresh) arrivait après la nouvelle, écrasait
    /// l'affichage et re-remplissait le cache avec le résultat rejeté.
    private var generation = 0
    private var widgetByID: [UUID: WidgetSpec]
    private var useDetailedRules = false
    private let priorityLanguages: [String]
    /// Interface language + immersion toggle — drive the explanation language of
    /// the Grammar-rules WHY, Define and Style sections.
    private let appLanguage: String
    private let immersion: Bool
    /// Builds the user's curated memory block for a given (language, tasks) — so it
    /// can be FILTERED per request (only relevant memories are sent). Returns "" when
    /// there is nothing relevant. Computed at request time, not at init.
    private let memoryProvider: @MainActor (String?, [LLMTask]) -> String
    /// Reports the estimated tokens spent by a completed request, tagged with the
    /// connection id that actually served it (for the per-connection usage meter).
    /// No-op by default (e.g. seeded History cards spend nothing).
    private let onUsage: @MainActor (String, Int) -> Void
    /// Reports a connection failure (name, message) and a pool-wide failure — feed
    /// the API notification centre so the user learns a model is down / rate-limited.
    private let onConnectionFailure: @MainActor (String, String) -> Void
    private let onAllConnectionsFailed: @MainActor (String) -> Void
    /// Reports that a connection ANSWERED but returned malformed/leaked content for
    /// one or more sections (connection name, comma-joined section labels). Feeds a
    /// distinct "Malformed response" notice so the user sees WHICH model misbehaved.
    private let onMalformedResponse: @MainActor (String, String) -> Void
    /// Rapporte le bilan de chaque appel au carnet de notes des connexions
    /// (ApiStatsStore) : succès/échec, temps jusqu'au premier mot, incidents
    /// de qualité attrapés par les garde-fous. C'est ce qui permet au Profil
    /// de répondre à « quelle API me sert le mieux ? » avec des faits.
    private let onApiStats: @MainActor (String, ApiStatsEvent) -> Void
    /// Set when the user manually picks the correction language (overrides detection).
    @Published private(set) var forcedLanguage: String?

    /// On-demand widgets the user has clicked (they behave like instant ones from
    /// then on — their result stays cached in `states`).
    @Published private(set) var requested: Set<UUID> = []

    /// True when the card was reopened from History with cached results: every
    /// section is pre-filled and `run()` does nothing (no LLM call, no tokens).
    private(set) var isSeeded: Bool

    init(sourceText: String, router: LLMRouter, widgets: [WidgetSpec],
         priorityLanguages: [String] = [],
         appLanguage: String = "English", immersion: Bool = false,
         memoryProvider: @escaping @MainActor (String?, [LLMTask]) -> String = { _, _ in "" },
         onUsage: @escaping @MainActor (String, Int) -> Void = { _, _ in },
         onConnectionFailure: @escaping @MainActor (String, String) -> Void = { _, _ in },
         onAllConnectionsFailed: @escaping @MainActor (String) -> Void = { _ in },
         onMalformedResponse: @escaping @MainActor (String, String) -> Void = { _, _ in },
         onApiStats: @escaping @MainActor (String, ApiStatsEvent) -> Void = { _, _ in },
         seededOutputs: [UUID: String]? = nil) {
        self.sourceText = sourceText
        self.router = router
        self.widgets = widgets
        self.priorityLanguages = priorityLanguages
        self.appLanguage = appLanguage
        self.immersion = immersion
        self.memoryProvider = memoryProvider
        self.onUsage = onUsage
        self.onConnectionFailure = onConnectionFailure
        self.onAllConnectionsFailed = onAllConnectionsFailed
        self.onMalformedResponse = onMalformedResponse
        self.onApiStats = onApiStats
        self.widgetByID = Dictionary(uniqueKeysWithValues: widgets.map { ($0.id, $0) })
        self.isSeeded = seededOutputs != nil
        if let seededOutputs {
            // Reopened from History: fill every section with its cached content.
            for widget in widgets {
                states[widget.id] = TaskState(output: seededOutputs[widget.id] ?? "",
                                              isLoading: false, error: nil)
            }
        } else {
            // On-demand sections start idle (chip shown); instant ones start loading.
            for widget in widgets {
                states[widget.id] = TaskState(isLoading: !widget.isOnDemand)
            }
        }
    }

    // MARK: - Conversations (kept per language, persisted via History)

    /// Live bilingual chats, one per language, kept for the panel's lifetime. Owned by
    /// the view model (not the view) so the controller can read them at close to save
    /// them into the History entry.
    @Published var conversations: [String: ConversationModel] = [:]
    /// Messages restored from a reopened History card, per language — materialised into
    /// a live ConversationModel the first time that language's chat is opened.
    var seededConversations: [String: [ConversationMessage]] = [:]

    /// The messages to persist to History: the live chat when it was opened, else the
    /// restored messages (so a reopened-but-not-touched conversation survives re-close).
    func conversationMessagesForSaving() -> [String: [ConversationMessage]] {
        var out = seededConversations
        for (lang, model) in conversations where !model.messages.isEmpty {
            out[lang] = model.messages
        }
        return out.filter { !$0.value.isEmpty }
    }

    /// Whether a widget's section should be rendered (instant, or clicked).
    func isActive(_ widget: WidgetSpec) -> Bool {
        !widget.isOnDemand || requested.contains(widget.id)
    }

    /// The on-demand widgets not yet requested — rendered as chips on the card.
    var pendingWidgets: [WidgetSpec] {
        widgets.filter { $0.isOnDemand && !requested.contains($0.id) }
    }

    /// Generate ONE on-demand section (chip click). The result is cached in its
    /// state, so it is never generated twice for the same selection.
    func runWidget(_ id: UUID) {
        guard let widget = widgetByID[id], !requested.contains(id) else { return }
        requested.insert(id)
        states[id]?.isLoading = true
        GrammatixLog.llm("on-demand section requested: \(CombinedPromptBuilder.label(for: widget))")
        execute([widget], allowRetry: true)
    }

    /// Swap a translation row's target language, live from the card, and
    /// re-generate JUST that row (served instantly from cache if already known).
    func changeTranslationLanguage(_ id: UUID, to language: String) {
        guard let idx = widgets.firstIndex(where: { $0.id == id }),
              widgets[idx].task == .translate,
              widgets[idx].language != language else { return }
        var widget = widgets[idx]
        widget.language = language
        widgets[idx] = widget
        widgetByID[id] = widget
        // On-demand rows that were already generated stay "requested" so they keep
        // rendering; instant ones just reload.
        states[id] = TaskState(isLoading: true)
        GrammatixLog.llm("translation row → \(language)")
        execute([widget], allowRetry: true)
    }

    /// Post-process a parsed section (e.g. clean up the grammar-rules output).
    /// The aggressive "No change" cleanup is only for the terse local format;
    /// cloud models produce detailed paragraphs that we keep verbatim.
    private func postProcess(_ text: String, id: UUID) -> String {
        let task = widgetByID[id]?.task
        if task == .synonyms || task == .antonyms {
            return ResultViewModel.dedupeList(text)
        }
        if task == .translate {
            return ResultViewModel.stripDashes(text)
        }
        if task == .correct {
            // Models routinely pad the end of a line with spaces. Harmless on screen,
            // but a doubled space in the ANSWER is noise nobody wants, and that
            // used to be read as a disagreement and cost us the whole lesson.
            // We never change final punctuation either, so the result keeps the
            // SAME trailing punctuation as the source: a model that drops the period
            // would otherwise make the last word look "changed" (green).
            let tidied = text
                .replacingOccurrences(of: "[ \t]{2,}", with: " ", options: .regularExpression)
                .replacingOccurrences(of: " +\n", with: "\n", options: .regularExpression)
            return ResultViewModel.matchingTrailingPunctuation(of: tidied, to: sourceText)
        }
        guard task == .rules, !useDetailedRules else { return text }
        return ResultViewModel.cleanRules(text)
    }

    /// True when a widget's text is not real user-facing content but LEAKED
    /// internal structure — the raw evaluation MISTAKE fields (KEY:/CAT:/TYPE:/…)
    /// or the internal reconciliation note. Happens when a model, often while
    /// failing over under load, returns the wrong format. We show a clean error
    /// instead of dumping this at the user.
    static func looksLeaked(_ text: String) -> Bool {
        let u = text.uppercased()
        let rawFields = ["KEY:", "CAT:", "CAT=", "TYPE:", "NAME:", "WHY:", "WRONG:", "FIX:"]
            .reduce(0) { $0 + (u.contains($1) ? 1 : 0) }
        if rawFields >= 3 { return true }
        if text.range(of: "no change, but the previous correction",
                      options: .caseInsensitive) != nil { return true }
        return false
    }

    /// Returns `corrected` but with its trailing punctuation replaced by the
    /// source's, so the ending always matches the input (we never "correct" final
    /// punctuation). Leaves everything before the end untouched.
    static func matchingTrailingPunctuation(of corrected: String, to source: String) -> String {
        let isPunct: (Character) -> Bool = { ch in
            !ch.isLetter && !ch.isNumber && !ch.isWhitespace
        }
        // Source's trailing punctuation run (skipping any trailing whitespace).
        func trailingPunct(_ s: String) -> String {
            var chars = Array(s)
            while let last = chars.last, last.isWhitespace { chars.removeLast() }
            var tail: [Character] = []
            while let last = chars.last, isPunct(last) { tail.insert(last, at: 0); chars.removeLast() }
            return String(tail)
        }
        // Strip `corrected`'s own trailing whitespace + punctuation.
        var core = Array(corrected)
        while let last = core.last, last.isWhitespace { core.removeLast() }
        while let last = core.last, isPunct(last) { core.removeLast() }
        // Don't touch an empty/partial stream.
        guard !core.isEmpty else { return corrected }
        return String(core) + trailingPunct(source)
    }

    /// Deterministic guarantee (the prompt asks too, but models slip): no em/en
    /// dash ever survives in a translation — replaced by a comma.
    static func stripDashes(_ s: String) -> String {
        var t = s
        t = t.replacingOccurrences(of: " — ", with: ", ")
        t = t.replacingOccurrences(of: " – ", with: ", ")
        t = t.replacingOccurrences(of: "—", with: ", ")
        t = t.replacingOccurrences(of: "–", with: ", ")
        t = t.replacingOccurrences(of: ", ,", with: ",")
        t = t.replacingOccurrences(of: ",,", with: ",")
        return t
    }

    /// De-duplicates a comma-separated list (case-insensitive), keeping order.
    static func dedupeList(_ text: String) -> String {
        var seen = Set<String>()
        var kept: [String] = []
        for raw in text.components(separatedBy: ",") {
            let item = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !item.isEmpty else { continue }
            let key = item.lowercased()
            if seen.insert(key).inserted { kept.append(item) }
        }
        return kept.joined(separator: ", ")
    }

    /// Removes "no change" / identical-word lines from a rules section.
    static func cleanRules(_ text: String) -> String {
        var kept: [String] = []
        for raw in text.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }
            if line.lowercased().contains("no change") { continue }
            if let arrow = line.range(of: "→") {
                let trim = CharacterSet(charactersIn: " «»\"'")
                let before = line[..<arrow.lowerBound].trimmingCharacters(in: trim)
                let afterPart = String(line[arrow.upperBound...]).split(separator: ":").first.map(String.init) ?? ""
                let after = afterPart.trimmingCharacters(in: trim)
                if !before.isEmpty, before == after { continue }
            }
            kept.append(line)
        }
        return kept.isEmpty ? "No mistakes found." : kept.joined(separator: "\n")
    }

    func run() {
        // Reopened from History: everything is already filled — never call the LLM.
        guard !isSeeded else { return }
        // Only the INSTANT sections run up front; on-demand ones wait for their
        // chip to be clicked (fast panel, tokens only for what's consulted).
        let instant = widgets.filter { !$0.isOnDemand }
        guard !instant.isEmpty else { return }

        execute(instant, allowRetry: true)
    }

    /// One combined LLM call for `llmWidgets`. When the response comes back with
    /// sections missing (typically a TRUNCATED response — provider token limit or
    /// an early stop), the missing widgets are retried ONCE in a follow-up call,
    /// and everything is logged so the log tells the whole story.
    private func execute(_ llmWidgets: [WidgetSpec], allowRetry: Bool, skip: Set<String> = []) {
        // The connection POOL to try in priority order (failover). When nothing is
        // connected, fall back to the global active backend as a single entry.
        // `skip` drops connections that already answered incompletely/garbled on a
        // previous pass, so a missing-section retry lands on a DIFFERENT model.
        let pool: [(id: String, name: String, model: String, provider: LLMProvider)] = {
            let profiles = router.activeProviders().map { $0.profile }
            if profiles.isEmpty {
                return [(id: "primary", name: "default", model: "", provider: router.currentProvider())]
            }
            let filtered = profiles.filter { !skip.contains($0.id.uuidString) }
            let use = filtered.isEmpty ? profiles : filtered   // never leave the pool empty
            // FAIL-FAST 429 : toute connexion qui a une suivante derrière elle
            // jette immédiatement sur un 429 au lieu d'attendre Retry-After
            // (jusqu'à 15 s) — la bascule vers la connexion suivante est
            // instantanée. La DERNIÈRE reste patiente : sans plan B, attendre
            // vaut mieux qu'échouer.
            return use.enumerated().map { i, p in
                (id: p.id.uuidString, name: p.name,
                 model: p.model.isEmpty ? "auto" : p.model,
                 provider: router.provider(for: p, failFast: i < use.count - 1))
            }
        }()
        // "Name · model" for logs — kills the confusion when a profile is named
        // after one model but configured to run another.
        func tag(_ e: (id: String, name: String, model: String, provider: LLMProvider)) -> String {
            e.model.isEmpty ? e.name : "\(e.name) · \(e.model)"
        }
        let primaryProvider = pool[0].provider
        let primaryBackend = primaryProvider.backend.rawValue
        useDetailedRules = primaryProvider.backend.isCloud

        // The input's language, best-effort, so language-scoped memories can be
        // filtered out BEFORE the request (a forced language wins; else detect).
        let requestLanguage = forcedLanguage
            ?? CombinedPromptBuilder.detectLanguageName(sourceText, priority: priorityLanguages)
        // The memory folded into THIS request — computed up front because it is
        // part of the cache key (the same text with different memory is a different
        // result). Based on all requested widgets' tasks.
        let memory = memoryProvider(requestLanguage, llmWidgets.map { $0.task })

        // Token economy: serve any section already generated for this exact
        // (widget, text, language, backend, memory) from the session cache —
        // re-triggers, card switches and repeat deepens cost nothing.
        var toCall: [WidgetSpec] = []
        var hits = 0
        for widget in llmWidgets {
            let key = PanelResultCache.key(widget: widget, text: sourceText,
                                           language: forcedLanguage,
                                           detailed: useDetailedRules,
                                           backend: primaryBackend,
                                           memory: memory)
            if let cached = PanelResultCache.get(key) {
                states[widget.id]?.output = cached
                states[widget.id]?.isLoading = false
                hits += 1
            } else {
                toCall.append(widget)
            }
        }
        if hits > 0 {
            GrammatixLog.llm("cache — \(hits) section(s) served from session cache (0 tokens)")
        }
        guard !toCall.isEmpty else {
            reconcileCorrectionWithRules()
            reconcileRulesWithCorrection()
            return
        }
        let llmWidgets = toCall

        // CHRONOMÈTRE DE L'AVANT-RÉSEAU (2026-09-23).
        //
        // Le journal disait où partait le temps PENDANT l'appel, jamais AVANT.
        // Or entre « combined call » et « requête envoyée », le 23 septembre,
        // il s'écoulait 363 ms sans la moindre explication. Ces deux mesures
        // découpent ce trou : ce que coûte la fabrication du prompt, et ce que
        // coûte l'attente du thread principal avant que la requête ne parte.
        let buildStart = Date()
        let (prompt, mappings) = CombinedPromptBuilder.build(
            widgets: llmWidgets, text: sourceText,
            priorityLanguages: priorityLanguages, forcedLanguage: forcedLanguage,
            appLanguage: appLanguage, immersion: immersion,
            memory: memory)
        let buildMs = Date().timeIntervalSince(buildStart) * 1000
        let handoff = Date()
        GrammatixLog.llm(String(
            format: "combined call — %d widgets, %d connection(s), primary=%@ · prompt %d car. construit en %.0f ms%@",
            llmWidgets.count, pool.count, primaryBackend as NSString,
            prompt.system.count + prompt.user.count, buildMs,
            (allowRetry ? "" : " (retry of missing sections)") as NSString))

        // Memory diagnostics: prove (in the logs) exactly what — if anything — was
        // folded into this request, so its impact can be verified end-to-end.
        let memoryTrimmed = memory.trimmingCharacters(in: .whitespacesAndNewlines)
        if memoryTrimmed.isEmpty {
            GrammatixLog.log("memory", "no relevant memory for this request "
                + "(language=\(requestLanguage ?? "unknown"), tasks=\(llmWidgets.map { $0.task.rawValue }.joined(separator: ",")))")
        } else {
            let count = memoryTrimmed.split(separator: "\n").filter { $0.hasPrefix("- ") }.count
            GrammatixLog.log("memory", "injected \(count) item(s), \(memoryTrimmed.count) chars "
                + "(language=\(requestLanguage ?? "unknown"))")
            GrammatixLog.log("memory", "block sent to the model:\n\(memoryTrimmed)")
            // Adherence marker: name the sections the memory should shape, so the
            // log lets us (and the user) check the OUTPUT of each one honours it —
            // e.g. a "toujours vous" preference must show up in REPHRASE / TRANSLATION.
            let affected = llmWidgets.map { CombinedPromptBuilder.label(for: $0) }
            GrammatixLog.log("memory", "in effect for: \(affected.joined(separator: ", ")) — verify each section's output respects it")
        }

        // FAILOVER: try each connection in priority order. On a hard failure, reset
        // the sections and try the next connection; the first success wins. (Same
        // prompt for every attempt, so the model swap is transparent.)
        // ── LA REQUÊTE NE FAIT PLUS LA QUEUE DERRIÈRE LE DESSIN (2026-09-23).
        //
        // Mesuré, pas supposé : 334 ms entre « prompt prêt » et « requête
        // envoyée », sur une carte qui en dure 4 300. Tout ce fichier vit sur
        // l'acteur principal, la boucle de connexions comprise, parce qu'elle
        // écrit l'état des sections. La tâche qui lance l'appel était donc
        // programmée sur cet acteur, et l'acteur était occupé à dessiner la
        // carte et son verre pour la première fois. Le réseau partait après.
        //
        // On ne déplace pas la boucle, qui a besoin d'être là où est l'état :
        // on fait seulement partir la PREMIÈRE connexion tout de suite, sur une
        // tâche détachée, ici, pendant que `execute` est encore en train de
        // s'exécuter. Le flux est mis de côté ; quand la boucle démarre enfin,
        // elle le trouve déjà ouvert et parfois déjà rempli, au lieu de le
        // créer. Les connexions suivantes, en cas de bascule, sont créées
        // normalement : à ce moment-là l'acteur est libre et il n'y a plus rien
        // à gagner.
        //
        // Tout ce qui traverse la frontière est `Sendable` : le fournisseur
        // (protocole `LLMProvider: Sendable`), deux chaînes, la continuation du
        // flux, et `UsageBox` (verrouillée en interne).
        let gen = generation
        let prewarm: PrewarmedCall? = pool.first.map { first in
            let (stream, continuation) = AsyncStream<String>.makeStream()
            let box = UsageBox()
            let startedAt = Date()
            let work = Task.detached(priority: .userInitiated) { () -> Result<String, Error> in
                do {
                    let full = try await first.provider.complete(
                        system: prompt.system, user: prompt.user,
                        onToken: { chunk in continuation.yield(chunk) },
                        onUsage: { p, c, e in box.set(prompt: p, completion: c, estimated: e) }
                    )
                    continuation.finish()
                    return .success(full)
                } catch {
                    continuation.finish()
                    return .failure(error)
                }
            }
            return PrewarmedCall(stream: stream, continuation: continuation,
                                 usage: box, work: work, startedAt: startedAt)
        }

        let task = Task { [weak self] in
            guard let self else { prewarm?.work.cancel(); return }
            // La carte a pu être fermée pendant que cette tâche attendait son
            // tour sur l'acteur principal. La requête, elle, est déjà partie :
            // si plus personne ne l'attend, on la coupe au lieu de la laisser
            // consommer des jetons pour un résultat que nul ne lira.
            guard !Task.isCancelled, self.generation == gen else {
                prewarm?.work.cancel()
                return
            }
            var lastError: Error?

            for (i, entry) in pool.enumerated() {
                if i > 0 {
                    GrammatixLog.llm("failover — trying next connection: \(tag(entry))")
                    for widget in llmWidgets {
                        self.states[widget.id]?.output = ""
                        self.states[widget.id]?.error = nil
                        self.states[widget.id]?.isLoading = true
                    }
                }

                let stream: AsyncStream<String>
                let usageBox: UsageBox
                // Chronométrage pour le carnet de notes des connexions : le
                // départ de l'appel et l'arrivée du PREMIER mot (le délai que
                // l'utilisateur sent vraiment).
                let callStart: Date
                let work: Task<Result<String, Error>, Never>

                if i == 0, let pre = prewarm {
                    // La requête est déjà partie ; on récupère son flux.
                    stream = pre.stream
                    usageBox = pre.usage
                    callStart = pre.startedAt
                    work = pre.work
                    GrammatixLog.llm(String(
                        format: "départ réseau — %.0f ms après la construction du prompt "
                              + "(la boucle a pris la main %.0f ms plus tard)",
                        pre.startedAt.timeIntervalSince(handoff) * 1000,
                        Date().timeIntervalSince(handoff) * 1000))
                } else {
                    let (s, continuation) = AsyncStream<String>.makeStream()
                    let box = UsageBox()
                    stream = s
                    usageBox = box
                    callStart = Date()
                    work = Task.detached(priority: .userInitiated) { () -> Result<String, Error> in
                        do {
                            let full = try await entry.provider.complete(
                                system: prompt.system, user: prompt.user,
                                onToken: { chunk in continuation.yield(chunk) },
                                onUsage: { p, c, e in box.set(prompt: p, completion: c, estimated: e) }
                            )
                            continuation.finish()
                            return .success(full)
                        } catch {
                            continuation.finish()
                            return .failure(error)
                        }
                    }
                }
                var firstWordAt: Date?

                var buffer = ""
                // ON N'ANALYSE PLUS À CHAQUE FRAGMENT (2026-08-09), ET C'EST LA
                // CORRECTION DE LATENCE LA PLUS IMPORTANTE DU FICHIER.
                //
                // `parse` relit TOUT le tampon et, pour CHAQUE section, tente
                // jusqu'à trois recherches dont une expression régulière. Sur
                // une carte à sept sections et un millier de fragments, cela
                // faisait jusqu'à vingt mille balayages d'une chaîne qui
                // grossit, tous sur l'acteur principal.
                //
                // Le coût n'est pas seulement de l'affichage saccadé. La boucle
                // `for await` est le CONSOMMATEUR du flux réseau : tant qu'elle
                // travaille, elle ne lit pas. Le tampon de réception se remplit,
                // la fenêtre TCP se referme, et le serveur ralentit son envoi.
                // L'application se freinait donc elle-même, et le temps perdu
                // apparaissait dans le « total » comme si le fournisseur en
                // était responsable.
                //
                // Soixante millisecondes entre deux analyses sont invisibles à
                // l'œil — c'est quatre fois moins qu'un battement de paupière —
                // et divisent le travail par un ordre de grandeur. Le dernier
                // fragment est toujours analysé, quoi qu'il arrive : voir après
                // la boucle.
                var lastParse = Date.distantPast
                let parseInterval: TimeInterval = 0.06
                for await chunk in stream {
                    // Génération périmée (rerun/refresh/fermeture) : on arrête
                    // d'écrire l'état tout de suite.
                    if Task.isCancelled || self.generation != gen { break }
                    if firstWordAt == nil, !chunk.isEmpty { firstWordAt = Date() }
                    buffer += chunk
                    guard Date().timeIntervalSince(lastParse) >= parseInterval else { continue }
                    lastParse = Date()
                    let parsed = CombinedPromptBuilder.parse(buffer, mappings: mappings)
                    for (id, text) in parsed where !text.isEmpty {
                        let processed = self.postProcess(text, id: id)
                        // Don't stream leaked raw structure into OTHER widgets. The
                        // RULES widget legitimately uses WRONG/FIX/CAT/… labels, so
                        // it is exempt — RulesView renders/handles it.
                        // `.styleCheck` EST EXEMPTÉ AU MÊME TITRE QUE `.rules`,
                        // et son absence était un bug structurel. Le gabarit
                        // [STYLE] demande WRONG, FIX, TYPE et WHY — quatre des
                        // champs que `looksLeaked` compte comme une fuite dès
                        // qu'il en voit trois. Une réponse de style PARFAITEMENT
                        // conforme était donc jetée à tous les coups, classée
                        // malformée, redemandée sur une autre connexion qui
                        // renvoyait le même format, jetée à nouveau, puis rendue
                        // vide et sans erreur. Deux appels payés pour une
                        // section blanche, sur CHAQUE carte portant Style.
                        if self.widgetByID[id]?.task != .rules,
                           self.widgetByID[id]?.task != .styleCheck,
                           Self.looksLeaked(processed) { continue }
                        self.states[id]?.output = processed
                        self.states[id]?.isLoading = false
                    }
                }

                // L'annulation de la tâche externe ne se propage PAS à `work`
                // (Task indépendante) : on la propage à la main, sinon la
                // requête réseau continuait jusqu'au bout, consommait des
                // tokens, et son résultat périmé écrasait l'état et
                // re-remplissait le cache que l'utilisateur venait d'invalider.
                if Task.isCancelled || self.generation != gen {
                    work.cancel()
                    return
                }

                switch await work.value {
                case .success(let full):
                    // Défense : la génération a pu être annulée PENDANT
                    // `await work.value`. Ne rien appliquer de périmé.
                    guard !Task.isCancelled, self.generation == gen else { return }
                    // EXACT tokens when the provider reported usage (AlterHQ / OpenAI /
                    // Claude all do), else the character-based estimate.
                    let estTokens = max(1, (prompt.system.count + prompt.user.count + full.count + 3) / 4)
                    self.onUsage(entry.id, usageBox.tokens > 0 ? usageBox.tokens : estTokens)   // attribute to the connection used

                    let parsed = CombinedPromptBuilder.parse(full, mappings: mappings)
                    var missing: [WidgetSpec] = []
                    var malformed: [WidgetSpec] = []
                    for widget in llmWidgets {
                        let text = self.postProcess(parsed[widget.id] ?? "", id: widget.id)
                        // The RULES widget legitimately uses the WRONG/FIX/CAT/… field
                        // labels, so it must NOT be treated as "leaked structure" —
                        // RulesView parses those (and shows its own clean fallback if
                        // it can't). The leak guard is for the OTHER widgets only.
                        // Même exemption qu'au-dessus : voir le commentaire du
                        // filtre de streaming. C'est ici que le second appel
                        // était déclenché.
                        if widget.task != .rules, widget.task != .styleCheck,
                           Self.looksLeaked(text) {
                            // Malformed / leaked structure → don't cache; collect it
                            // to retry on ANOTHER connection (a model that garbles a
                            // section shouldn't be trusted to fix it).
                            let label = CombinedPromptBuilder.label(for: widget)
                            malformed.append(widget)
                            self.states[widget.id]?.output = ""
                            self.states[widget.id]?.isLoading = false
                            // Note the malformation only — DON'T promise a retry here:
                            // whether a retry is even possible depends on how many
                            // connections exist, which is decided below. Announcing
                            // "will retry on another connection" before that check is
                            // misleading with a single connection (there is none).
                            GrammatixLog.llm("⚠️ malformed/leaked content from \(tag(entry)) for section “\(label)” — discarding this section")
                        } else if !text.isEmpty {
                            self.states[widget.id]?.output = text
                            self.states[widget.id]?.error = nil
                            self.states[widget.id]?.isLoading = false
                            // Clé de cache attribuée au backend qui a RÉELLEMENT
                            // servi la réponse (après failover), pas au primaire :
                            // sinon la sortie du modèle B est rejouée comme si
                            // elle venait du modèle A.
                            PanelResultCache.set(
                                PanelResultCache.key(widget: widget, text: self.sourceText,
                                                     language: self.forcedLanguage,
                                                     detailed: self.useDetailedRules,
                                                     backend: entry.provider.backend.rawValue,
                                                     memory: memory),
                                text)
                        } else {
                            missing.append(widget)
                        }
                    }
                    GrammatixLog.llm("combined call — done via \(tag(entry)) (\(full.count) chars)")
                    let appliedFixes = self.reconcileCorrectionWithRules()
                    let spellRepairs = self.applySpellSafetyNet()
                    let rebuiltBlocks = self.reconcileRulesWithCorrection()
                    // Le bilan de l'appel part au carnet de notes de la
                    // connexion (Profil → Connexions) : chaque intervention
                    // d'un garde-fou est une faute DU MODÈLE, constatée.
                    self.onApiStats(entry.id, .success(
                        firstWordSeconds: firstWordAt.map { $0.timeIntervalSince(callStart) },
                        totalSeconds: Date().timeIntervalSince(callStart),
                        malformedSections: malformed.count,
                        spellRepairs: spellRepairs,
                        consistencyFixes: appliedFixes + rebuiltBlocks))
                    // Print each section's FINAL content — so the log alone tells the
                    // whole story of a card (no screenshot needed to review quality).
                    for widget in llmWidgets {
                        let label = CombinedPromptBuilder.label(for: widget)
                        if let err = self.states[widget.id]?.error {
                            GrammatixLog.llm("  [\(label)] ⚠️ \(err)")
                        } else {
                            let out = (self.states[widget.id]?.output ?? "")
                                .replacingOccurrences(of: "\n", with: " ⏎ ")
                            GrammatixLog.llm("  [\(label)] \(out.isEmpty ? "—" : out)")
                        }
                    }
                    // Sections this connection couldn't deliver (empty OR garbled).
                    let toRetry = missing + malformed
                    if !toRetry.isEmpty {
                        let labels = toRetry.map { CombinedPromptBuilder.label(for: $0) }.joined(separator: ", ")
                        // Only retry when there is ANOTHER connection to try. Re-asking
                        // the SAME model won't help (it just garbled/dropped it), and
                        // with a single connection the "retry on the next connection"
                        // would fall back onto that very connection — a wasted call.
                        let anotherConnectionExists = self.router.activeProviders().contains {
                            $0.profile.id.uuidString != entry.id && !skip.contains($0.profile.id.uuidString)
                        }
                        if allowRetry, anotherConnectionExists {
                            GrammatixLog.llm("⚠️ \(toRetry.count) section(s) incomplete/garbled from \(tag(entry)): \(labels) — retrying on the NEXT connection")
                            for w in toRetry { self.states[w.id] = TaskState(isLoading: true) }
                            self.execute(toRetry, allowRetry: false, skip: skip.union([entry.id]))
                        } else if allowRetry {
                            // UNE SEULE CONNEXION : ON REDEMANDE QUAND MÊME, UNE FOIS.
                            //
                            // Le commentaire d'origine disait qu'il est inutile de
                            // réinterroger le même modèle. C'est vrai quand il a
                            // massacré la réponse, faux quand il l'a TRONQUÉE. Le
                            // 6 août gpt-4.1 a rendu 134 tokens et lâché quatre
                            // sections d'un coup, puis a recommencé au tour suivant.
                            // Ce n'est pas une incapacité, c'est un arrêt prématuré,
                            // et la deuxième demande ne porte plus que sur les
                            // sections manquantes : un prompt beaucoup plus court,
                            // pour une tâche beaucoup plus simple.
                            //
                            // `allowRetry: false` sur ce deuxième passage interdit
                            // toute boucle : au pire, deux appels au lieu d'un, et
                            // seulement quand une section manque vraiment.
                            GrammatixLog.llm("⚠️ \(toRetry.count) section(s) non rendue(s) par \(tag(entry)) : \(labels) — une seule connexion, on redemande UNIQUEMENT ces sections")
                            for w in toRetry { self.states[w.id] = TaskState(isLoading: true) }
                            self.execute(toRetry, allowRetry: false, skip: skip)
                        } else {
                            // Deuxième échec d'affilée, ou plus rien à essayer.
                            // Là, on ne réinsiste pas : on dégrade proprement.
                            GrammatixLog.llm("⚠️ \(toRetry.count) section(s) not delivered by \(tag(entry)): \(labels) — no other connection to try, not retrying")
                            let multipleConnections = self.router.activeProviders().count > 1
                            for widget in toRetry {
                                if widget.task == .styleCheck || widget.task == .pronounce
                                    || widget.task == .wordFamily || widget.task == .falseFriends
                                    || widget.task == .etymology || widget.task == .explain {
                                    // These enrichments are optional/cosmetic — a glitch
                                    // there is benign: show nothing, never an error banner.
                                    self.states[widget.id]?.output = ""
                                    self.states[widget.id]?.error = nil
                                } else if widget.task == .rules, self.correctionIsClean() {
                                    // A single correct word (or already-clean text): the
                                    // model often omits RULES because there's nothing to
                                    // fix. That's NOT a failure — it means "no mistakes",
                                    // so show the clean state instead of an error banner.
                                    self.states[widget.id]?.output = "OK: No mistakes found in this selection."
                                    self.states[widget.id]?.error = nil
                                } else {
                                    self.states[widget.id]?.error = "Couldn't get this section — run it again."
                                }
                                self.states[widget.id]?.isLoading = false
                            }
                            // The "malformed response" banner tells the user to lower a
                            // connection's priority — only meaningful with 2+ connections.
                            // With a single connection that advice is moot, so stay silent.
                            if multipleConnections {
                                self.onMalformedResponse(tag(entry), labels)
                            }
                        }
                    }
                    return   // SUCCESS → stop, no failover

                case .failure(let error):
                    if error is CancellationError { return }   // user cancelled → stop
                    guard !Task.isCancelled, self.generation == gen else { return }
                    lastError = error
                    let msg = (error as? LLMError)?.errorDescription ?? error.localizedDescription
                    GrammatixLog.llm("connection \(tag(entry)) failed: \(msg)")
                    self.onConnectionFailure(tag(entry), msg)   // → API notification centre
                    self.onApiStats(entry.id, .failure)         // → carnet de notes
                    // loop continues to the next connection, if any
                }
            }

            // Every connection failed.
            guard !Task.isCancelled, self.generation == gen else { return }
            let msg = (lastError as? LLMError)?.errorDescription
                ?? lastError?.localizedDescription ?? "All connections failed."
            for widget in llmWidgets {
                self.states[widget.id]?.error = msg
                self.states[widget.id]?.isLoading = false
            }
            if pool.count > 1 { self.onAllConnectionsFailed(msg) }
            GrammatixLog.llm("combined call — ERROR (all \(pool.count) connection(s) failed): \(msg)")
        }
        jobs.append(task)
    }


    // MARK: - Les phrases que l'application écrit elle-même

    /// TROIS PHRASES QUI ATTERRISSENT DANS LA CARTE, ET QUI ÉTAIENT EN FRANÇAIS
    /// EN DUR (2026-08-10).
    ///
    /// Le filet orthographique et la reconstruction de blocs n'affichent pas des
    /// messages d'interface : ils écrivent du TEXTE DE CARTE, posé juste à côté
    /// des explications du modèle. Deux de ces trois phrases étaient écrites en
    /// français quelle que soit la langue de l'application, si bien qu'un
    /// utilisateur anglophone lisait « La forme attendue est » au milieu d'une
    /// carte entièrement anglaise. Rien ne le signalait, parce que l'auteur de
    /// ces lignes lisait le français.
    ///
    /// Une seule table, les dix langues de l'interface, repli anglais. Les
    /// langues absentes de cette liste ne sont pas des langues d'interface : il
    /// n'y a donc rien à traduire pour elles.
    private struct NetPhrases {
        let rebuilt: String
        let expected: (String, String) -> String
        let unknown: (String) -> String
    }

    private var netPhrases: NetPhrases {
        switch appLanguage {
        case "French":
            return NetPhrases(
                rebuilt: "Le modèle a appliqué cette correction sans la signaler, bloc reconstruit automatiquement depuis la différence entre ta sélection et le texte corrigé.",
                expected: { w, f in "« \(w) » n'existe pas. La forme attendue est « \(f) »." },
                unknown: { n in "Attention : \(n) ne figure pas dans le dictionnaire. Vérifie l'orthographe." })
        case "Spanish":
            return NetPhrases(
                rebuilt: "El modelo aplicó esta corrección sin indicarla, bloque reconstruido automáticamente a partir de la diferencia entre tu selección y el texto corregido.",
                expected: { w, f in "« \(w) » no existe. La forma esperada es « \(f) »." },
                unknown: { n in "Atención: \(n) no figura en el diccionario. Comprueba la ortografía." })
        case "Portuguese":
            return NetPhrases(
                rebuilt: "O modelo aplicou esta correção sem a assinalar, bloco reconstruído automaticamente a partir da diferença entre a tua seleção e o texto corrigido.",
                expected: { w, f in "« \(w) » não existe. A forma esperada é « \(f) »." },
                unknown: { n in "Atenção: \(n) não consta do dicionário. Verifica a ortografia." })
        case "Italian":
            return NetPhrases(
                rebuilt: "Il modello ha applicato questa correzione senza segnalarla, blocco ricostruito automaticamente dalla differenza tra la tua selezione e il testo corretto.",
                expected: { w, f in "« \(w) » non esiste. La forma attesa è « \(f) »." },
                unknown: { n in "Attenzione: \(n) non figura nel dizionario. Controlla l'ortografia." })
        case "German":
            return NetPhrases(
                rebuilt: "Das Modell hat diese Korrektur vorgenommen, ohne sie zu melden. Der Block wurde automatisch aus dem Unterschied zwischen deiner Auswahl und dem korrigierten Text erstellt.",
                expected: { w, f in "« \(w) » existiert nicht. Die erwartete Form ist « \(f) »." },
                unknown: { n in "Achtung: \(n) steht nicht im Wörterbuch. Prüfe die Schreibweise." })
        case "Dutch":
            return NetPhrases(
                rebuilt: "Het model heeft deze correctie toegepast zonder ze te melden. Het blok is automatisch opgebouwd uit het verschil tussen je selectie en de gecorrigeerde tekst.",
                expected: { w, f in "« \(w) » bestaat niet. De verwachte vorm is « \(f) »." },
                unknown: { n in "Let op: \(n) staat niet in het woordenboek. Controleer de spelling." })
        case "Russian":
            return NetPhrases(
                rebuilt: "Модель применила это исправление, не указав его. Блок восстановлен автоматически из разницы между вашим выделением и исправленным текстом.",
                expected: { w, f in "« \(w) » не существует. Ожидаемая форма: « \(f) »." },
                unknown: { n in "Внимание: \(n) отсутствует в словаре. Проверьте написание." })
        case "Greek":
            return NetPhrases(
                rebuilt: "Το μοντέλο εφάρμοσε αυτή τη διόρθωση χωρίς να την αναφέρει. Το μπλοκ ανακατασκευάστηκε αυτόματα από τη διαφορά ανάμεσα στην επιλογή σου και το διορθωμένο κείμενο.",
                expected: { w, f in "« \(w) » δεν υπάρχει. Ο αναμενόμενος τύπος είναι « \(f) »." },
                unknown: { n in "Προσοχή: \(n) δεν υπάρχει στο λεξικό. Έλεγξε την ορθογραφία." })
        case "Korean":
            return NetPhrases(
                rebuilt: "모델이 이 수정을 보고하지 않고 적용했습니다. 선택한 문장과 수정된 문장의 차이에서 블록을 자동으로 재구성했습니다.",
                expected: { w, f in "« \(w) »는 존재하지 않습니다. 올바른 형태는 « \(f) »입니다." },
                unknown: { n in "주의: \(n)은(는) 사전에 없습니다. 철자를 확인하세요." })
        default:
            return NetPhrases(
                rebuilt: "The model applied this fix without reporting it. The block was rebuilt automatically from the difference between your selection and the corrected text.",
                expected: { w, f in "« \(w) » does not exist. The expected form is « \(f) »." },
                unknown: { n in "Warning: \(n) is not in the dictionary. Check the spelling." })
        }
    }

    /// Consistency pass: every fix reported in RULES must be APPLIED in the
    /// CORRECTION. Models sometimes report a mistake yet forget to fix it (e.g.
    /// RULES says "A quanto tempo → Há quanto tempo" while the correction still
    /// reads "A quanto tempo"). When the wrong fragment still sits verbatim,
    /// uniquely and on word boundaries in the correction, apply the fix ourselves.
    /// Retourne le nombre de correctifs appliqués À LA PLACE du modèle — chaque
    /// unité est un incident de qualité porté au carnet de notes de la connexion.
    @discardableResult
    private func reconcileCorrectionWithRules() -> Int {
        guard let correctID = widgets.first(where: { $0.task == .correct })?.id,
              let rulesID = widgets.first(where: { $0.task == .rules })?.id,
              var correction = states[correctID]?.output, !correction.isEmpty,
              let rules = states[rulesID]?.output, !rules.isEmpty else { return 0 }

        var applied = 0
        // `trusted` écarte les blocs dont le champ FIX était un paragraphe et
        // non une valeur : voir `RuleBlock.trusted`. Ils restent visibles sur la
        // carte, ils ne réécrivent plus le texte de l'utilisateur.
        for block in RulesParser.parse(rules) where !block.isOK && block.trusted {
            let wrong = block.wrong.trimmingCharacters(in: .whitespaces)
            let fix = block.fix.trimmingCharacters(in: .whitespaces)
            // Conservative guards: a real change, a fragment long enough to be
            // unambiguous, SHORT (a word or two — never a whole clause), a fix that
            // carries no meta-commentary "(…)", and a fix not already present.
            // Without the length/paren guards a garbled model can smuggle a whole
            // sentence + note like "… (no change, but …)" into the correction.
            // Ceinture et bretelles avec le nettoyage de RulesParser : une flèche
            // encore présente dans la valeur veut dire que le modèle a recopié le
            // format dans le contenu. On ne colle jamais ça dans le texte corrigé.
            let hasArrow = ["→", "⇒", "=>", "->"].contains { fix.contains($0) || wrong.contains($0) }
            guard !hasArrow else { continue }
            guard wrong.count >= 3, wrong.count <= 40, fix.count <= 40,
                  !fix.isEmpty, !fix.contains("("), wrong != fix,
                  !correction.contains(fix) else { continue }
            // The fragment must occur EXACTLY once…
            guard let r = correction.range(of: wrong),
                  correction.range(of: wrong, range: r.upperBound..<correction.endIndex) == nil
            else { continue }
            // …and on word boundaries (never inside another word).
            let beforeOK = r.lowerBound == correction.startIndex
                || !correction[correction.index(before: r.lowerBound)].isLetter
            let afterOK = r.upperBound == correction.endIndex
                || !correction[r.upperBound].isLetter
            guard beforeOK, afterOK else { continue }

            correction.replaceSubrange(r, with: fix)
            applied += 1
            GrammatixLog.llm("reconciled correction with rules: \"\(wrong)\" → \"\(fix)\"")
        }
        if applied > 0 { states[correctID]?.output = correction }
        return applied
    }

    /// True when the Correction returned the text UNCHANGED — i.e. there was nothing to
    /// fix. Used to render an empty RULES section as "no mistakes" (a correct word)
    /// rather than a "couldn't get this section" error.
    private func correctionIsClean() -> Bool {
        guard let cid = widgets.first(where: { $0.task == .correct })?.id,
              let out = states[cid]?.output, !out.isEmpty else { return false }
        return out.trimmingCharacters(in: .whitespacesAndNewlines)
            == sourceText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// GARDE MIROIR de `reconcileCorrectionWithRules` : le modèle a APPLIQUÉ
    /// des corrections mais RULES prétend « OK, aucune faute ».
    ///
    /// Observé le 2026-08-08 sur gpt-4-turbo : sélection avec une faute,
    /// CORRECTION rendue corrigée (« …le temps de répondre. »), et RULES = « OK:
    /// no spelling or grammar mistake in this selection ». La carte mentait :
    /// la Correction montrait le changement en vert, les Règles le niaient.
    ///
    /// Ici, on reconstruit des blocs WRONG/FIX depuis la DIFFÉRENCE RÉELLE
    /// entre la sélection et la correction — zéro invention : chaque bloc est
    /// un changement que le modèle a effectivement fait. Les retouches
    /// cosmétiques que le prompt demande de ne pas signaler (point final,
    /// majuscule initiale, apostrophe typographique) sont filtrées.
    /// Retourne le nombre de blocs reconstruits — chaque bloc est un mensonge
    /// du modèle (« aucune faute ») démenti par sa propre correction, porté au
    /// carnet de notes de la connexion.
    @discardableResult
    private func reconcileRulesWithCorrection() -> Int {
        guard let correctID = widgets.first(where: { $0.task == .correct })?.id,
              let rulesID = widgets.first(where: { $0.task == .rules })?.id,
              let rawCorrection = states[correctID]?.output,
              let rules = states[rulesID]?.output else { return 0 }
        let correction = rawCorrection.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !correction.isEmpty else { return 0 }
        // Ne s'applique que quand RULES dit « rien à signaler ».
        let rulesTrimmed = rules.trimmingCharacters(in: .whitespacesAndNewlines)
        guard rulesTrimmed.isEmpty || rulesTrimmed.uppercased().hasPrefix("OK:") else { return 0 }

        let source = sourceText.trimmingCharacters(in: .whitespacesAndNewlines)
        let pairs = WordDiff.editPairs(from: source, to: correction)
            .filter { !Self.isCosmeticEdit(wrong: $0.wrong, fix: $0.fix) }
        guard !pairs.isEmpty else { return 0 }

        // WHY dans la langue de l'interface (voir `netPhrases`).
        let why = netPhrases.rebuilt
        let blocks = pairs.map { pair in
            """
            WRONG: \(pair.wrong.isEmpty ? "∅" : pair.wrong)
            FIX: \(pair.fix.isEmpty ? "∅" : pair.fix)
            WHY: \(why)
            """
        }
        states[rulesID]?.output = blocks.joined(separator: "\n\n")
        states[rulesID]?.error = nil
        GrammatixLog.llm("rules guard — RULES said OK while the correction CHANGED the text; rebuilt \(pairs.count) block(s) from the actual diff: "
            + pairs.map { "«\($0.wrong)» → «\($0.fix)»" }.joined(separator: ", "))
        return pairs.count
    }

    /// Vrai quand la paire ne touche ni lettre ni chiffre une fois normalisée
    /// (ponctuation finale ajoutée, majuscule initiale, apostrophe courbe…) :
    /// le prompt demande de ne PAS signaler ces retouches, le garde ne doit
    /// pas les réintroduire comme des fautes.
    private static func isCosmeticEdit(wrong: String, fix: String) -> Bool {
        func core(_ s: String) -> String {
            s.lowercased()
                .replacingOccurrences(of: "\u{2019}", with: "'")
                .replacingOccurrences(of: "\u{00A0}", with: " ")
                .filter { $0.isLetter || $0.isNumber }
        }
        return core(wrong) == core(fix)
    }

    /// Deterministic, curated safety nets applied to the finished CORRECTION — catch
    /// the rare hard cases even a strong model slips on, with ZERO hallucination risk
    /// (each guard only ever rewrites its exact known patterns). Currently: French
    /// invariable pronominal participles ("elle s'est rendue compte" → "rendu"). A
    /// no-op for every other language and every other sentence.
    /// LE PLANCHER : aucun mot inexistant ne survit à une correction.
    ///
    /// Le modèle rend parfois le texte inchangé en annonçant qu'il est propre.
    /// C'est le pire résultat possible : faux et affirmatif. Ce filet interroge le
    /// dictionnaire système (zéro token, hors ligne) sur la correction FINIE.
    ///
    /// Deux issues, jamais le silence :
    /// un mot inconnu avec une correction sûre est réparé et affiché comme une
    /// faute ordinaire ; un mot inconnu sans correction sûre n'est pas réécrit au
    /// hasard, mais il remplace le message « aucune faute » par un avertissement
    /// qui le nomme.
    ///
    /// Il ne juge que l'orthographe. « Grâce au retard du train » lui paraît
    /// parfait, et c'est normal : chaque mot existe. Il tient une seule promesse,
    /// mais il la tient toujours.
    /// Retourne le nombre de mots que le filet a dû réparer sur la sortie du
    /// modèle — porté au carnet de notes de la connexion.
    @discardableResult
    private func applySpellSafetyNet() -> Int {
        guard let correctID = widgets.first(where: { $0.task == .correct })?.id,
              let correction = states[correctID]?.output, !correction.isEmpty else { return 0 }
        guard let language = forcedLanguage
                ?? CombinedPromptBuilder.detectLanguageName(sourceText,
                                                            priority: priorityLanguages)
        else {
            // SILENCE INTERDIT. Sans cette ligne, un filet qui ne s'est jamais
            // exécuté ressemble dans le log à un filet qui n'a rien trouvé, et les
            // deux se réparent à des endroits opposés.
            GrammatixLog.llm("filet orthographique — langue indéterminée, filet non appliqué")
            return 0
        }

        // Les autres langues que CET utilisateur écrit. Un mot qui existe en
        // portugais ne doit faire taire le filet que si l'utilisateur écrit du
        // portugais ; sinon « bijous » passe pour une faute étrangère et l'app
        // annonce « aucune faute » sur une phrase qui en contient une.
        let userLanguages = priorityLanguages.filter { $0 != language }

        // UN TEXTE N'EST PAS FAUX À MOITIÉ (2026-08-10).
        //
        // Le 10 août, une phrase espagnole prise pour du français est repartie
        // avec política changé en politisa, empresa en empressa, remoto en
        // remote, et trois règles inventées pour justifier le massacre. La
        // détection de langue a été réparée à la source, mais un filet dont le
        // dégât maximal est de RÉÉCRIRE le texte de l'utilisateur ne peut pas
        // dépendre d'une seule ligne de défense.
        //
        // Celle-ci ne dépend d'aucune détection. Elle compte simplement : quand
        // le dictionnaire ne reconnaît pas un mot sur trois, ce n'est pas le
        // texte qui est fautif, c'est le dictionnaire qui n'est pas le bon. Une
        // phrase mal orthographiée contient une faute, parfois deux ; jamais un
        // tiers de ses mots. Dans le doute, le filet se tait, et il dit pourquoi.
        let eligibleWords = correction
            .split(whereSeparator: { !$0.isLetter })
            .filter { $0.count >= 3 }
            .count
        let firstLook = SpellSafetyNet.analyse(in: correction, languageName: language,
                                               alsoValidIn: userLanguages)
        if eligibleWords >= 4, firstLook.misses.count * 3 >= eligibleWords {
            GrammatixLog.llm("filet orthographique — \(firstLook.misses.count) mot(s) inconnu(s) sur "
                + "\(eligibleWords) en \(language) : ce n'est pas le texte qui est faux, c'est la langue "
                + "retenue. Filet NON appliqué, le texte du modèle est laissé intact.")
            return 0
        }

        let (repaired, applied) = SpellSafetyNet.repair(correction, languageName: language,
                                                        alsoValidIn: userLanguages)
        let scan = SpellSafetyNet.analyse(in: repaired, languageName: language,
                                          alsoValidIn: userLanguages)
        let unresolved = scan.misses

        // LE FILET REND TOUJOURS SON VERDICT, MÊME QUAND IL EST VIDE.
        //
        // « il dit qu'il n'y a aucune faute » a trois causes possibles : le filet ne
        // s'est pas exécuté, il a regardé et n'a rien vu, ou il a vu et s'est tu.
        // Tant que le log ne disait rien dans les trois cas, aucun rapport de bug
        // n'était exploitable. Maintenant il tranche en une ligne.
        let mute = scan.suppressed.map { "« \($0.word) » (\($0.reason))" }.joined(separator: ", ")
        GrammatixLog.llm("filet orthographique [\(language)] — \(applied.count) réparé(s), "
            + "\(unresolved.count) inconnu(s) sans correction sûre, "
            + "\(scan.suppressed.count) écarté(s)\(mute.isEmpty ? "" : " : " + mute)")

        guard !applied.isEmpty || !unresolved.isEmpty else { return 0 }

        if repaired != correction {
            states[correctID]?.output = repaired
            GrammatixLog.llm("filet orthographique — le modèle a laissé passer "
                + applied.map { "« \($0.word) » → « \($0.suggestion ?? "?") »" }
                    .joined(separator: ", "))
        }
        for m in unresolved {
            GrammatixLog.llm("filet orthographique — « \(m.word) » est inconnu du dictionnaire, aucune correction sûre")
        }

        guard let rulesID = widgets.first(where: { $0.task == .rules })?.id else { return applied.count }
        let current = states[rulesID]?.output ?? ""
        let lower = current.lowercased()

        // Un bloc par mot réparé, sauf si le modèle en parlait déjà. KEY est laissé
        // vide EXPRÈS : le routeur décidera, et en mode pack seul une faute qui ne
        // tombe sur aucune règle curée n'enseigne rien du tout. Le filet ne peut
        // donc pas fabriquer de règle bidon.
        var blocks: [String] = []
        for m in applied {
            guard let fix = m.suggestion, !lower.contains(m.word.lowercased()) else { continue }
            blocks.append("""
            WRONG: \(m.word)
            FIX: \(fix)
            TYPE: Spelling
            CAT: spelling
            WHY: \(netPhrases.expected(m.word, fix))
            """)
        }

        // Le message « aucune faute » ne doit jamais coexister avec un mot inconnu.
        let hadOnlyOK = current.isEmpty
            || current.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("OK:")
        if !unresolved.isEmpty {
            let names = unresolved.map { "« \($0.word) »" }.joined(separator: ", ")
            let warning = "OK: " + netPhrases.unknown(names)
            // NE JAMAIS EFFACER L'ANALYSE DU MODÈLE (2026-08-10). Cette branche
            // écrasait la section RÈGLES entière dès qu'UN mot était inconnu du
            // dictionnaire — un nom propre, un terme technique, un emprunt
            // suffisait. L'utilisateur perdait l'explication qu'il venait de
            // payer, remplacée par un avertissement sur un mot que le modèle
            // avait eu raison de laisser tranquille. L'avertissement s'ajoute
            // maintenant, il ne se substitue plus.
            let existing = current.trimmingCharacters(in: .whitespacesAndNewlines)
            let keepsModel = !existing.isEmpty && !existing.hasPrefix("OK:")
            states[rulesID]?.output = ((keepsModel ? [existing] : []) + blocks + [warning])
                .joined(separator: "\n\n")
        } else if !blocks.isEmpty {
            states[rulesID]?.output = hadOnlyOK
                ? blocks.joined(separator: "\n\n")
                : (current + "\n\n" + blocks.joined(separator: "\n\n"))
        }
        states[rulesID]?.error = nil
        return applied.count
    }

    /// Manual refresh, from the card's header button. Throws away everything
    /// cached for this selection and generates the whole card again, so the user
    /// gets a genuinely new answer instead of a replay. On-demand sections that
    /// were already opened come back too; untouched chips stay chips.
    func refresh() {
        cancel()
        PanelResultCache.invalidate(text: sourceText)
        GrammatixLog.llm("manual refresh — regenerating the card (session cache bypassed)")
        isSeeded = false              // a card reopened from History is live again
        let alreadyOpened = requested
        for widget in widgets {
            let active = !widget.isOnDemand || alreadyOpened.contains(widget.id)
            states[widget.id] = TaskState(isLoading: active)
        }
        run()
        // run() only covers the instant sections; the on-demand ones the user had
        // already opened are regenerated here so the card comes back complete.
        let reopened = widgets.filter { $0.isOnDemand && alreadyOpened.contains($0.id) }
        if !reopened.isEmpty { execute(reopened, allowRetry: true) }
    }

    /// Manual refresh of ONE section, by its position in the card. Everything else
    /// on the card is left exactly as it is: same text, same cache, untouched. This
    /// is the fix for "I only wanted a better rephrasing and it redid my
    /// translations" — a regeneration should never be all-or-nothing.
    func refreshWidget(at index: Int) {
        guard widgets.indices.contains(index) else { return }
        let widget = widgets[index]
        cancel()
        PanelResultCache.invalidate(widget: widget, text: sourceText)
        GrammatixLog.llm("manual refresh — regenerating \(CombinedPromptBuilder.label(for: widget)) ONLY (cache bypassed)")
        if widget.isOnDemand { requested.insert(widget.id) }
        states[widget.id] = TaskState(isLoading: true)
        execute([widget], allowRetry: true)
    }

    /// Re-runs the whole card, forcing the correction language (manual override).
    /// On-demand sections go back to their chip state (their cached result was
    /// computed for the wrong language).
    func rerun(forcingLanguage language: String) {
        forcedLanguage = language
        cancel()
        requested = []
        for widget in widgets {
            states[widget.id] = TaskState(isLoading: !widget.isOnDemand)
        }
        run()
    }

    func cancel() {
        // Invalide la génération AVANT d'annuler : toute écriture d'état encore
        // en vol devient un no-op, même si une tâche met du temps à mourir.
        generation &+= 1
        for task in jobs { task.cancel() }
        jobs.removeAll()
    }

    // MARK: Conversation mode

    /// Small, ad-hoc translation call for the conversation overlay.
    func conversationTranslate(_ text: String, to target: String) async throws -> String {
        let provider = router.currentProvider()
        let system = """
        You are a precise translator. Translate the user's message into \(target). \
        Output ONLY the translation: no quotes, no comments, no alternatives. \
        Keep the tone and register of the original (informal stays informal, \
        formal stays formal). NEVER use em dashes (—) or en dashes (–) in the \
        translation, even if the original contains them: replace them with a \
        comma, a colon or a new sentence, whichever reads most naturally.
        """
        let result = try await provider.complete(system: system, user: text, onToken: { _ in })
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return ResultViewModel.stripDashes(result)
    }

    /// The already-generated translation for a language row (conversation seed).
    func translationOutput(for language: String) -> String? {
        guard let widget = widgets.first(where: { $0.task == .translate && $0.language == language })
        else { return nil }
        let out = states[widget.id]?.output ?? ""
        return out.isEmpty ? nil : out
    }

    /// The CORRECTED sentence when the card produced one, else the raw selection.
    /// Used to seed a conversation with clean text (fixed typos) rather than the
    /// mistaken original the user highlighted.
    var correctedSourceText: String {
        if let widget = widgets.first(where: { $0.task == .correct }),
           let out = states[widget.id]?.output.trimmingCharacters(in: .whitespacesAndNewlines),
           !out.isEmpty {
            return out
        }
        return sourceText
    }
}
