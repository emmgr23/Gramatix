//
//  ConversationView.swift
//  Grammatix
//
//  The conversation overlay: an iMessage-style bilingual chat that slides over
//  the floating card. Made for live chats in a foreign language (support chats,
//  marketplaces…): capture the other person's message anywhere on screen and
//  read it in YOUR language (left bubbles); type your reply in your language
//  and get it in THEIRS (right bubbles, auto-copied — ready to paste).
//

import SwiftUI
import Combine
import NaturalLanguage

struct ConversationMessage: Identifiable, Equatable, Codable, Hashable {
    enum Role: String, Codable { case incoming, outgoing }
    let id = UUID()
    let role: Role
    let original: String
    /// The language this bubble's translation is in — changeable per bubble
    /// via the little language button, which retranslates on the spot.
    var targetLanguage: String
    var translated: String = ""
    var pending = true
    var failed = false

    /// L'IDENTIFIANT NE FAIT PAS PARTIE DES DONNÉES ENREGISTRÉES, ET C'EST VOULU.
    ///
    /// Il ne sert qu'à SwiftUI, le temps d'une session, pour suivre une bulle
    /// dans une liste. Le déclarer sans le lister ici laissait le compilateur
    /// prévenir qu'il serait encodé mais jamais relu — un aller simple, donc du
    /// bruit dans le fichier d'historique. L'exclure explicitement supprime
    /// l'avertissement ET garde la compatibilité avec les conversations déjà
    /// enregistrées, qui n'ont jamais eu cette clé de leur côté non plus.
    private enum CodingKeys: String, CodingKey {
        case role, original, targetLanguage, translated, pending, failed
    }
}

@MainActor
final class ConversationModel: ObservableObject {
    @Published var messages: [ConversationMessage] = []
    @Published var draft = ""
    @Published var justCopied = false

    /// The OTHER side's language (the row the user tapped).
    let language: String
    /// The user's own language (app language).
    let myLanguage: String

    private let translate: (String, String) async throws -> String   // (text, target)
    private let captureSelection: () -> String?
    private let existingTranslation: (String) -> String?              // card row lookup

    init(language: String, myLanguage: String,
         seedOriginal: String?,
         existingTranslation: @escaping (String) -> String? = { _ in nil },
         translate: @escaping (String, String) async throws -> String,
         captureSelection: @escaping () -> String?,
         seededMessages: [ConversationMessage]? = nil) {
        self.language = language
        self.myLanguage = myLanguage
        self.translate = translate
        self.captureSelection = captureSelection
        self.existingTranslation = existingTranslation
        // Reopened from History: restore the saved messages (0 API calls) and SKIP the
        // fresh seed below. A message saved WHILE its translation was in flight would
        // spin forever, so settle it: a stored translation → shown; none → marked failed
        // (offers a retry) instead of a permanent spinner.
        if let seededMessages, !seededMessages.isEmpty {
            messages = seededMessages.map { m in
                guard m.pending else { return m }
                var fixed = m
                fixed.pending = false
                fixed.failed = m.translated.isEmpty
                return fixed
            }
            return
        }
        // Seed with the selection that opened the card, as the first incoming
        // message — reusing the card's own translation when one exists (0 calls).
        if let seedOriginal, !seedOriginal.isEmpty {
            let target = incomingTarget(for: seedOriginal)
            var seed = ConversationMessage(role: .incoming, original: seedOriginal,
                                           targetLanguage: target)
            if let ready = existingTranslation(target), !ready.isEmpty {
                seed.translated = ready
                seed.pending = false
                messages.append(seed)
            } else {
                messages.append(seed)
                run(messageID: seed.id, text: seedOriginal, target: target)
            }
        }
    }

    // MARK: Direction intelligence (local, zero tokens)

    /// Maps our language NAMES to Apple `NLLanguage` codes (both directions).
    private static let languageCodes: [String: String] = [
        "English": "en", "French": "fr", "Spanish": "es", "Portuguese": "pt",
        "Italian": "it", "German": "de", "Dutch": "nl", "Russian": "ru",
        "Greek": "el", "Korean": "ko"]

    private func code(for name: String) -> NLLanguage? {
        Self.languageCodes[name].map { NLLanguage(rawValue: $0) }
    }

    /// The language a text is written in, via Apple's on-device detector (open
    /// mode — used only for logging).
    private func detectedLanguage(of text: String) -> String? {
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(text)
        guard let code = recognizer.dominantLanguage?.rawValue else { return nil }
        return Self.languageCodes.first { $0.value == code }?.key
    }

    /// Is `text` written in the conversation's ANCHOR language? Decided as a
    /// BINARY choice between the anchor language and my language — far more robust
    /// than open detection on short / lowercase text (e.g. "i have everything i
    /// need", which open mode mistakes for French). Falls back to open mode if the
    /// two codes are unknown.
    private func isInAnchorLanguage(_ text: String) -> Bool {
        guard let anchor = code(for: language), let mine = code(for: myLanguage),
              anchor != mine else {
            return detectedLanguage(of: text) == language
        }
        let recognizer = NLLanguageRecognizer()
        recognizer.languageConstraints = [anchor, mine]
        recognizer.processString(text)
        let hyp = recognizer.languageHypotheses(withMaximum: 2)
        let pAnchor = hyp[anchor] ?? 0
        let pMine = hyp[mine] ?? 0
        return pAnchor >= pMine
    }

    /// The conversation is anchored on ONE language (the one it was opened for).
    /// PREDICTABLE default: everything — typed OR captured — goes INTO that anchor
    /// language, so it's ready to send. The ONLY exception: text that is ALREADY in
    /// the anchor language flips to MY language so I can read it (no identity
    /// translation). A THIRD language (neither the anchor nor mine) still goes to
    /// the anchor — which is why typing/injecting French into an EN↔PT chat now
    /// behaves the same both ways.
    private func target(for text: String) -> String {
        detectedLanguage(of: text) == language ? myLanguage : language
    }

    private func incomingTarget(for text: String) -> String { target(for: text) }
    private func outgoingTarget(for text: String) -> String { target(for: text) }

    /// The button above the field: grabs whatever is selected on screen right
    /// now (the other person's last message) and translates it into MY language.
    func captureAndTranslate() {
        guard let text = captureSelection()?.trimmingCharacters(in: .whitespacesAndNewlines),
              !text.isEmpty else {
            GrammatixLog.capture("conversation — no selection to capture")
            return
        }
        addIncoming(text)
    }

    /// Translate an externally-provided selection as an incoming message. Used by
    /// the capture button AND by the global trigger while the conversation is open.
    func addIncoming(_ raw: String) {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        // Don't re-add the exact same message twice in a row.
        if let last = messages.last(where: { $0.role == .incoming }), last.original == text { return }
        let target = incomingTarget(for: text)
        let message = ConversationMessage(role: .incoming, original: text,
                                          targetLanguage: target)
        messages.append(message)
        GrammatixLog.capture("conversation — captured \(text.count) chars (detected \(detectedLanguage(of: text) ?? "?"), anchor \(language)) → translating to \(target)")
        run(messageID: message.id, text: text, target: target)
    }

    /// Send: my draft (in my language) becomes a right bubble in THEIR language,
    /// auto-copied so it's ready to paste into the real chat.
    func sendDraft() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        draft = ""
        let target = outgoingTarget(for: text)
        let message = ConversationMessage(role: .outgoing, original: text,
                                          targetLanguage: target)
        messages.append(message)
        run(messageID: message.id, text: text, target: target, copyWhenDone: true)
    }

    /// The per-bubble language button: retranslate THIS message into another
    /// language, in place. Outgoing bubbles re-copy the new translation.
    func changeLanguage(of message: ConversationMessage, to newLanguage: String) {
        guard newLanguage != message.targetLanguage,
              let i = messages.firstIndex(where: { $0.id == message.id }) else { return }
        messages[i].targetLanguage = newLanguage
        messages[i].pending = true
        messages[i].failed = false
        run(messageID: message.id, text: message.original, target: newLanguage,
            copyWhenDone: message.role == .outgoing)
    }

    func retry(_ message: ConversationMessage) {
        guard message.failed, let i = messages.firstIndex(where: { $0.id == message.id }) else { return }
        messages[i].failed = false
        messages[i].pending = true
        run(messageID: message.id, text: message.original,
            target: message.targetLanguage,
            copyWhenDone: message.role == .outgoing)
    }

    func copyTranslation(_ message: ConversationMessage) {
        guard !message.translated.isEmpty else { return }
        Clipboard.write(message.translated, reason: "conversation bubble copy")
        flashCopied()
    }

    private func run(messageID: UUID, text: String, target: String, copyWhenDone: Bool = false) {
        Task { [weak self] in
            guard let self else { return }
            do {
                let result = try await self.translate(text, target)
                guard let i = self.messages.firstIndex(where: { $0.id == messageID }) else { return }
                self.messages[i].translated = result
                self.messages[i].pending = false
                if copyWhenDone {
                    Clipboard.write(result, reason: "conversation result copy")
                    self.flashCopied()
                }
            } catch {
                guard let i = self.messages.firstIndex(where: { $0.id == messageID }) else { return }
                self.messages[i].pending = false
                self.messages[i].failed = true
                GrammatixLog.error("conversation translate failed: \(error.localizedDescription)")
            }
        }
    }

    private func flashCopied() {
        justCopied = true
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_800_000_000)
            justCopied = false
        }
    }
}

// MARK: - View

private struct BubblesHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

/// SwiftUI's `.scrollIndicators(.hidden)` is ignored when macOS runs legacy
/// scrollers ("Show scroll bars: Always"), and SwiftUI RE-CREATES the native
/// scroller on every content update — a one-shot removal isn't enough. This
/// finds the enclosing NSScrollView and keeps the scroller stripped via a
/// lightweight watchdog. Trackpad scrolling still works; our hair-thin custom
/// indicator is the only visible one.
private struct NativeScrollerRemover: NSViewRepresentable {
    final class Coordinator {
        weak var scrollView: NSScrollView?
        var timer: Timer?
        deinit { timer?.invalidate() }

        func attach(from view: NSView) {
            var current: NSView? = view
            while let v = current, !(v is NSScrollView) { current = v.superview }
            guard let scroll = current as? NSScrollView else { return }
            scrollView = scroll
            strip()
            guard timer == nil else { return }
            timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
                self?.strip()
            }
        }

        func strip() {
            guard let scroll = scrollView else { return }
            if scroll.hasVerticalScroller || scroll.hasHorizontalScroller {
                scroll.scrollerStyle = .overlay
                scroll.hasVerticalScroller = false
                scroll.hasHorizontalScroller = false
                scroll.autohidesScrollers = true
            }
            scroll.verticalScroller?.alphaValue = 0
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async { context.coordinator.attach(from: view) }
        return view
    }
    func updateNSView(_ nsView: NSView, context: Context) {
        DispatchQueue.main.async { context.coordinator.attach(from: nsView) }
    }
}

struct ConversationView: View {
    @ObservedObject var model: ConversationModel
    let fonts: CardFonts
    let onBack: () -> Void

    @FocusState private var fieldFocused: Bool
    /// Source texts are folded behind a "Source text" chip; this tracks which
    /// bubbles are currently unfolded.
    @State private var expandedSources: Set<UUID> = []
    /// High-water mark of the bubbles' height: the window only ever GROWS
    /// during a conversation (never shrinks on fold/unfold) — no layout jumps.
    @State private var maxBubblesHeight: CGFloat = 0

    /// Sizes to the CONTENT (the messages) — a compact chat that grows with the
    /// conversation, INDEPENDENT of the card behind it. So a big correction/translation
    /// card no longer forces a huge, empty conversation you can't shrink. A modest floor
    /// keeps room to type; past the ceiling the bubbles scroll (high-water mark, so it
    /// never shrinks mid-conversation).
    private var targetHeight: CGFloat {
        min(max(300, maxBubblesHeight + 140), 620)
    }

    var body: some View {
        VStack(spacing: 8) {
            header
            bubbles
            // The "copied" confirmation, just above the input bar.
            Text(model.justCopied ? "Translation copied — paste it in the chat" : " ")
                .font(fonts.caption)
                .foregroundStyle(.green)
                .frame(height: 13)
            inputBar
        }
        .frame(height: targetHeight)
        .animation(.easeOut(duration: 0.2), value: targetHeight)
        .onPreferenceChange(BubblesHeightKey.self) {
            maxBubblesHeight = max(maxBubblesHeight, $0)
        }
        // Auto-focus du champ de saisie à l'ouverture du chat : le binding
        // `fieldFocused` existait mais n'était jamais assigné, l'utilisateur
        // devait cliquer dans le champ avant de pouvoir taper.
        .onAppear { fieldFocused = true }
    }

    // Back (top-left) only — each bubble carries its own language button.
    private var header: some View {
        HStack(spacing: 8) {
            Button(action: onBack) {
                HStack(spacing: 4) {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 10 * fonts.scale, weight: .semibold))
                    Text("Back")
                        .font(fonts.caption.weight(.semibold))   // same as “MainCard”
                }
                .foregroundStyle(.secondary)
                .padding(.vertical, 3).padding(.trailing, 8)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Back to the card")
            Spacer()
        }
        .padding(.bottom, 6)   // breathing room before the first message
    }

    private var bubbles: some View {
        GeometryReader { geo in
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 11) {
                        ForEach(Array(model.messages.enumerated()), id: \.element.id) { index, message in
                            if index > 0 {
                                // Between the old hairline and the too-thick version,
                                // with more breathing room on each side.
                                Rectangle()
                                    .fill(Color.secondary.opacity(0.28))
                                    .frame(height: 1)
                                    .padding(.vertical, 6)
                            }
                            bubble(message, available: geo.size.width)
                                .id(message.id)
                        }
                        // Stable bottom anchor. We scroll to THIS (a fixed id that
                        // always exists) rather than the newest message's id — which
                        // may not be laid out yet at the instant a message is injected
                        // while the panel sits in the background, the exact case where
                        // the old auto-scroll missed.
                        Color.clear.frame(height: 1).id(Self.bottomAnchor)
                    }
                    .padding(.vertical, 4)
                    .frame(maxWidth: .infinity)
                    // Measured so the whole overlay grows with long messages.
                    .background(
                        GeometryReader { proxy in
                            Color.clear.preference(key: BubblesHeightKey.self,
                                                   value: proxy.size.height)
                        }
                    )
                    .background(NativeScrollerRemover())
                }
                // NO scrollbar at all — the text gets the full width; trackpad
                // scrolling and the auto-pin to the latest message do the rest.
                .scrollIndicators(.hidden)
                // Pin to the bottom when a message is added AND when the content
                // grows (a translation lands a beat later and makes the bubble
                // taller). Driving the scroll off the MEASURED height means it runs
                // AFTER layout — so the new row always exists, which is why injecting
                // from another app now scrolls even though the panel isn't active.
                .onAppear { scrollToBottom(proxy, animated: false) }
                .onChange(of: model.messages.count) { _, _ in scrollToBottom(proxy) }
                .onChange(of: maxBubblesHeight) { _, _ in scrollToBottom(proxy) }
            }
        }
    }

    private static let bottomAnchor = "conversation.bottom"

    /// Scroll so the bottom anchor sits at the bottom of the viewport. Deferred to
    /// the next runloop tick so the just-changed layout is committed first.
    private func scrollToBottom(_ proxy: ScrollViewProxy, animated: Bool = true) {
        DispatchQueue.main.async {
            if animated {
                withAnimation(.easeOut(duration: 0.25)) {
                    proxy.scrollTo(Self.bottomAnchor, anchor: .bottom)
                }
            } else {
                proxy.scrollTo(Self.bottomAnchor, anchor: .bottom)
            }
        }
    }

    /// Collapse blank lines: keep single line breaks (they mirror the sentence /
    /// paragraph structure) but drop the empty lines between paragraphs, which
    /// otherwise leave big gaps in a translation. Also trims surrounding whitespace.
    private func tightened(_ text: String) -> String {
        text.replacingOccurrences(of: "[ \\t]*\\n[ \\t]*(\\n[ \\t]*)+",
                                  with: "\n", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    @ViewBuilder
    private func bubble(_ message: ConversationMessage, available: CGFloat) -> some View {
        // Simple transcript: EVERY message is left-aligned, full width. No bubbles,
        // no left/right, no per-side columns — so nothing can drift out of
        // alignment. The coloured language label is the only direction marker.
        VStack(alignment: .leading, spacing: 3) {
            languageButton(message, incoming: true)
            if message.pending {
                CardSpinner().padding(.vertical, 2)
            } else if message.failed {
                Button { model.retry(message) } label: {
                    Label("Translation failed — retry", systemImage: "arrow.clockwise")
                        .font(fonts.caption)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.orange)
            } else {
                // The translation is the star; CLICKING IT copies it.
                Text(tightened(message.translated))
                    .font(fonts.body)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    .onTapGesture { model.copyTranslation(message) }
                    .help("Click to copy this translation")
                sourceText(message)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The grey source text under the translation. SHORT originals (fit one line)
    /// are shown inline — no chevron. LONGER / multi-line ones are truncated to one
    /// line with a chevron to unfold. Always left-aligned, full width.
    @ViewBuilder
    private func sourceText(_ message: ConversationMessage) -> some View {
        let dim = Color.secondary
        let src = tightened(message.original)
        let expanded = expandedSources.contains(message.id)

        if expanded || src.contains("\n") {
            collapsibleSource(src, dim: dim, expanded: expanded, id: message.id)
        } else {
            // Single paragraph: show it fully if it fits one line (no chevron),
            // otherwise fall back to the truncated one-liner + chevron.
            ViewThatFits(in: .horizontal) {
                Text(src)
                    .font(fonts.caption).foregroundStyle(dim)
                    .lineLimit(1).fixedSize()
                collapsibleSource(src, dim: dim, expanded: false, id: message.id)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// One truncated line of source (or the full text when expanded) + a chevron
    /// to fold/unfold. Clicking the row toggles it. Always left-aligned, full width.
    private func collapsibleSource(_ src: String, dim: Color,
                                   expanded: Bool, id: UUID) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(src)
                .font(fonts.caption).foregroundStyle(dim)
                .lineLimit(expanded ? nil : 1)
                .truncationMode(.tail)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: expanded)
            Image(systemName: expanded ? "chevron.up" : "chevron.down")
                .font(.system(size: 7 * fonts.scale, weight: .bold))
                .foregroundStyle(dim)
            if !expanded { Spacer(minLength: 0) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .onTapGesture {
            withAnimation(.easeOut(duration: 0.18)) {
                if expanded { _ = expandedSources.remove(id) }
                else { _ = expandedSources.insert(id) }
            }
        }
        .help(expanded ? "Hide the full source text" : "Show the full source text")
    }

    /// The little language chip at the top of every bubble.
    private func languageButton(_ message: ConversationMessage, incoming: Bool) -> some View {
        Menu {
            ForEach(WidgetSpec.commonLanguages, id: \.self) { lang in
                Button((lang == message.targetLanguage ? "✓ " : "") + lang) {
                    model.changeLanguage(of: message, to: lang)
                }
            }
        } label: {
            HStack(spacing: 4) {
                // Flag before the name on the left; after it on the right — mirrors
                // the alignment so it reads outward from the edge.
                if incoming { LanguageFlags.view(for: message.targetLanguage, size: 11 * fonts.scale) }
                Text(message.targetLanguage)
                    .font(fonts.chip.weight(.semibold))
                    .foregroundStyle(LanguageFlags.accentColor(for: message.targetLanguage))
                if !incoming { LanguageFlags.view(for: message.targetLanguage, size: 11 * fonts.scale) }
            }
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("This message's language — pick another to retranslate it")
    }

    private var inputBar: some View {
        HStack(spacing: 8) {
            // Capturing a selection is now done by the global trigger (right-click
            // hold) while the conversation is open — no in-field button needed.
            TextField("Write anything…", text: $model.draft, axis: .vertical)
                .textFieldStyle(.plain)
                .font(fonts.body)
                // Grows in real time with what you type/paste, up to ~a paragraph;
                // beyond that it scrolls inside the field (keeps the chat usable).
                .lineLimit(1...10)
                .focused($fieldFocused)
                .onSubmit { model.sendDraft() }
                .padding(.horizontal, 10).padding(.vertical, 7)
                .background(Color.primary.opacity(0.06),
                            in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            Button { model.sendDraft() } label: {
                Image(systemName: "arrow.up.circle.fill")
                    .font(.system(size: 22 * fonts.scale))
                    .foregroundStyle(model.draft.trimmingCharacters(in: .whitespaces).isEmpty
                                     ? Color.secondary.opacity(0.5) : Color.accentColor)
            }
            .buttonStyle(.plain)
            .disabled(model.draft.trimmingCharacters(in: .whitespaces).isEmpty)
            .help("Translate to \(model.language) and copy — ready to paste in the chat")
        }
    }
}
