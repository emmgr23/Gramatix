//
//  ResultView.swift
//  Grammatix
//
//  The floating card. Renders the active card's results grouped by kind (all
//  translations share one section), colour-coded and compact, and reports its
//  natural height so the panel auto-sizes to fit the content exactly.
//

import SwiftUI
import AppKit
import NaturalLanguage

private struct ContentHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

/// Explicit, scalable fonts for the card. macOS ignores `dynamicTypeSize`, so we
/// size everything ourselves from a single scale factor. All MAIN content uses
/// the same `body` size, so sections look consistent.
struct CardFonts {
    var scale: CGFloat = 1

    var sectionTitle: Font { .system(size: 13 * scale, weight: .semibold) }
    var body: Font { .system(size: 13 * scale) }
    var bodyEmph: Font { .system(size: 13 * scale, weight: .semibold) }
    var bodySmall: Font { .system(size: 11.5 * scale) }   // rule explanation
    var label: Font { .system(size: 11 * scale, weight: .semibold) }
    var caption: Font { .system(size: 11 * scale) }
    var chip: Font { .system(size: 10 * scale, weight: .bold) }
}

struct ResultView: View {
    @ObservedObject var viewModel: ResultViewModel
    var cardMargin: CGFloat = 0
    var showClose: Bool = false
    var closeOnLeft: Bool = false
    /// Zoom drag from the bottom-right grip (the controller scales the panel).
    var onWindowResize: (ResizePhase, CGSize) -> Void = { _, _ in }
    var pickerLanguages: [String] = []
    /// The active card's name + the other cards, for in-panel switching. Picking
    /// another card re-runs the panel on the SAME selection.
    var cardName: String? = nil
    var availableCards: [(id: UUID, name: String)] = []
    var onSwitchCard: (UUID) -> Void = { _ in }
    var onPreferredHeight: (CGFloat) -> Void
    var onReplace: (String) -> Void
    var onClose: () -> Void
    /// Live cards close after a replace; a card reopened from History keeps open.
    var replaceClosesCard: Bool = true
    /// Conversation mode: the user's own language + a way to read the current
    /// on-screen selection (the other person's message in a live chat).
    var myLanguage: String = "English"
    var onCaptureSelection: () -> String? = { nil }
    /// Notifies the controller when the translation conversation opens (non-nil)
    /// or closes (nil), so the global trigger can feed selections into it.
    var onConversationChange: (ConversationModel?) -> Void = { _ in }
    /// Coloured sections vs the minimal look (from the user's preference).
    var showColors: Bool = true
    /// The app's interface language, for localizing card chrome (e.g. the bottom
    /// "Save this word in the deck" button).
    var appLanguage: String = "English"
    /// Experimental Apple Liquid Glass look: the card floats as a real Liquid
    /// Glass panel (the AppKit blur backdrop is hidden in this mode). Off = the
    /// current card, untouched.
    var liquidGlass: Bool = false
    /// In Liquid Glass mode, a dark tint laid over the glass to keep the card's
    /// light text readable — driven by the same shade + opacity the user already
    /// controls with the background sliders.
    var glassTintShade: Double = 0.13
    var glassTintOpacity: Double = 0.45

    @State private var conversationModel: ConversationModel?
    /// La fenêtre qui porte la carte, lue une fois par `WindowReader`.
    @State private var hostWindow: NSWindow?
    /// Origine de la fenêtre au début du geste de déplacement.
    @State private var dragStartOrigin: NSPoint?
    /// Position ÉCRAN du curseur au début du geste. Repère fixe, seul
    /// repère utilisable quand c'est la fenêtre elle-même qui bouge.
    @State private var dragStartMouse: NSPoint?

    /// SONDE du diagnostic [glass] (temporaire) : ce que SwiftUI CROIT être
    /// l'état actif À L'INTÉRIEUR de la carte. Le contrôleur épingle .active
    /// dans l'environnement — si cette sonde loggue un passage à .inactive,
    /// l'épinglage ne tient pas ; si elle reste .active pendant que le verre
    /// givre quand même, le changement vient du compositeur système (hors de
    /// portée de SwiftUI) et le plan B s'impose.
    @Environment(\.controlActiveState) private var glassProbeState

    private static func stateName(_ s: ControlActiveState) -> String {
        switch s {
        case .key:      return "key"
        case .active:   return "active"
        case .inactive: return "inactive"
        @unknown default: return "unknown"
        }
    }

    /// The grip's zoom drives the FONT scale (and the card width) directly, so the
    /// whole card is re-laid-out crisply at the new size — no rasterised scaleEffect
    /// (which blurred the text and emitted fractional-size warnings).
    private var fonts: CardFonts { CardFonts(scale: viewModel.zoom) }

    // L'OVERLAY D'INACTIVITÉ A ÉTÉ RETIRÉ (2026-08-08, demande explicite).
    //
    // Quand la carte perdait le statut de fenêtre active, un voile sombre
    // (`inactiveFill`, plancher 0,55) se posait par-dessus le verre pour
    // compenser la réfraction que le système cesse de dessiner. Résultat vécu :
    // cliquer ailleurs transformait la carte translucide en plaque gris foncé,
    // exactement ce que l'utilisateur ne voulait pas. Le fond AppKit
    // (NSVisualEffectView, `state = .active` dans le contrôleur) continue de
    // flouter même fenêtre inactive, et la teinte choisie par l'utilisateur
    // reste appliquée : la transparence survit désormais au clic ailleurs.

    var body: some View {
        let z = viewModel.zoom
        // The card content, re-laid-out at the zoom scale: FONTS scale (crisp) and
        // the width scales too, so wrapping stays proportional. The translucent
        // "glass" comes from the GlassBackdropView behind the hosting view.
        let card = Group {
            if let model = conversationModel {
                // The conversation slides in from the LEFT over the card; Back
                // (top-left) returns to the card at any time.
                ConversationView(model: model, fonts: fonts) {
                    withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
                        conversationModel = nil
                    }
                    onConversationChange(nil)
                }
                .transition(.move(edge: .leading).combined(with: .opacity))
                .onDisappear { onConversationChange(nil) }
            } else {
                mainSections
            }
        }
        // Inner padding + width scale with the zoom → a proportional, crisp zoom.
        .padding(EdgeInsets(top: 14 * z, leading: 14 * z, bottom: 14 * z, trailing: 14 * z))
        .frame(width: viewModel.cardWidth * z, alignment: .top)
        // The single resize grip lives inside the card's bottom-right corner.
        .overlay(alignment: .bottomTrailing) {
            windowResizeControl.padding([.trailing, .bottom], 2)
        }

        // The transparent margin gives the close button room to live outside the
        // card. The whole thing is measured so the panel sizes to fit. In Liquid
        // Glass mode the card floats as a real Liquid Glass panel (the AppKit blur
        // backdrop behind it is hidden by the controller); otherwise the card is
        // transparent and that AppKit backdrop provides the glass.
        //
        // POURQUOI LE VERRE NE GIVRE PLUS AU CLIC AILLEURS : le matériau système
        // suit l'état key de la FENÊTRE (prouvé par la sonde [glass] du 8 août).
        // La parade n'est pas ici mais dans FloatingPanel.resignKey(), qui est
        // avalé : la fenêtre ne perd jamais son apparence key, donc le verre
        // garde sa réfraction vive en permanence.
        Group {
            if liquidGlass {
                // `.clear` is the see-through Liquid Glass variant (vs the frosted
                // `.regular`): at 0 % opacity the card is genuinely transparent; the
                // shade/opacity tint on top brings back readability as it's raised.
                // `.interactive()` A ÉTÉ RETIRÉ (2026-09-12), ET C'EST LUI QUI
                // COLLAIT LA CARTE À L'ÉCRAN.
                //
                // Ce modificateur demande au verre de RÉAGIR au pointeur. Pour
                // cela il installe sa propre prise en charge des événements sur
                // toute la surface du panneau de verre, c'est-à-dire sur toute
                // la carte. Le clic gauche n'atteignait donc plus jamais la
                // surface de déplacement posée derrière : le journal du
                // 12 septembre montre huit clics d'affilée reçus par
                // `NSHostingView`, et pas un seul par `DragNSView`.
                //
                // Ce que `.interactive()` apportait, c'est une réaction lumineuse
                // à l'appui. Sur un bouton, c'est juste. Sur le FOND d'une
                // fenêtre, cela n'a aucun sens et cela coûte le déplacement.
                card
                    .glassEffect(
                        .clear
                            .tint(Color(white: glassTintShade).opacity(glassTintOpacity)),
                        in: RoundedRectangle(cornerRadius: 18 * z, style: .continuous)
                    )
            } else {
                card
            }
        }
        // ── LA PASTILLE DE FERMETURE VIT AU-DESSUS DU VERRE (2026-09-23).
        //
        // Elle était posée en surcouche sur la CARTE, donc à l'intérieur de
        // `glassEffect(in: RoundedRectangle(...))`. Or cette forme ne sert pas
        // qu'à dessiner : elle DÉCOUPE ce qu'elle contient. La pastille est
        // centrée sur le coin arrondi, donc la moitié de sa zone sensible tombe
        // dehors, et cette moitié-là était retranchée. D'où le défaut filmé le
        // 23 septembre, incompréhensible autrement : le sud-ouest du bouton
        // répond, le nord-est ne répond pas. Ce n'est pas la zone qui est mal
        // placée, c'est sa moitié extérieure qui n'existait pas.
        //
        // Posée ICI, après le verre, elle n'est plus dans aucune forme de
        // découpe. Son centre reste exactement sur le coin arrondi, comme avant.
        .overlay(alignment: closeOnLeft ? .topLeading : .topTrailing) {
            if showClose {
                let cornerInset = 18.0 * (1 - 1 / 2.0.squareRoot())   // ≈ 5.27
                // La zone sensible fait 30 points pour un dessin de 18 : le cadre
                // déborde de 6 points tout autour, et il faut les rendre, sinon
                // le point rouge se décale vers l'intérieur.
                let hitPad = (CloseDot.hitSide - 18.0) / 2              // = 6
                let off = 9.0 - cornerInset + hitPad                    // ≈ 9.73
                CloseDot(action: onClose)
                    .offset(x: closeOnLeft ? -off : off, y: -off)
            }
        }
        // Drag the card by its background — explicitly, because the panel no longer
        // lets AppKit do it (see FloatingPanel). Sitting BEHIND everything, it only
        // ever sees the clicks nothing else wanted.
        .background(WindowDragSurface())
        // Sonde [glass] (temporaire) — voir `glassProbeState`.
        .onAppear {
            GrammatixLog.log("glass", "view controlActiveState at appear: \(Self.stateName(glassProbeState)) · liquidGlass=\(liquidGlass)")
        }
        .onChange(of: glassProbeState) { old, new in
            GrammatixLog.log("glass", "view controlActiveState \(Self.stateName(old)) → \(Self.stateName(new))")
        }
            .padding(cardMargin)
            // UN REPÈRE, PAS UN BOUTON. Le déplacement se joue au niveau de la
            // fenêtre (voir `FloatingPanel.sendEvent`) : cette barre ne reçoit
            // aucun clic et n'en a pas besoin. Elle est là pour que la bande de
            // préhension se voie, au lieu d'être une bonne surprise de 16 points
            // que personne ne trouve. Discrète au repos, c'est une indication,
            // pas un ornement.
            .overlay(alignment: .top) {
                Capsule()
                    .fill(Color.secondary.opacity(0.28))
                    .frame(width: 34, height: 4)
                    .padding(.top, (cardMargin - 4) / 2)
                    .allowsHitTesting(false)
            }
            // ── DÉPLACER LA CARTE SOUS macOS 27 (2026-09-12).
            //
            // Le conteneur Liquid Glass revendique les événements de souris sur
            // toute sa surface : une vue AppKit posée derrière la carte ne reçoit
            // plus jamais de `mouseDown`. Vérifié des deux côtés — verre éteint,
            // le déplacement revient ; verre allumé, il disparaît.
            //
            // Mais SwiftUI, lui, continue de distribuer les événements à SES
            // propres vues : les boutons de la carte répondent toujours. On
            // déplace donc la fenêtre avec un geste SwiftUI, pas avec une vue
            // AppKit. `.gesture` et non `.simultaneousGesture` : les gestes des
            // enfants gardent la priorité, donc un bouton reste un bouton et le
            // texte reste sélectionnable. Seules les zones qui ne veulent de rien
            // déplacent la carte.
            .background(WindowReader { hostWindow = $0 })
            .gesture(
                // ── LA TRANSLATION DE SWIFTUI NE PEUT PAS SERVIR ICI (2026-09-12).
                //
                // `value.translation` est mesurée dans un repère attaché à la
                // FENÊTRE. Or c'est précisément la fenêtre qu'on déplace : à
                // chaque pas, le repère bouge avec elle, et la mesure suivante
                // est faussée d'autant. Le résultat se voit à l'image près sur
                // la vidéo — la carte tremble, part en biais, puis décroche et
                // ne suit plus la souris du tout. Ce n'est pas de la latence,
                // c'est une boucle : on mesure un déplacement avec une règle
                // que ce déplacement emporte.
                //
                // `NSEvent.mouseLocation` est en coordonnées ÉCRAN, un repère
                // fixe que rien de ce qu'on fait ne peut bouger. On repart donc
                // à chaque image de la position absolue du curseur et de
                // l'origine mémorisée au premier instant du geste : aucune
                // accumulation, aucune dérive possible, la carte est toujours
                // exactement là où la souris l'a emmenée.
                // SIX POINTS, PAS DEUX. Avec un seuil de deux points, la moindre
                // crispation de la main entre l'appui et le relâchement était lue
                // comme un glissement, et le bouton visé ne recevait jamais son
                // clic. Le journal du 12 septembre en garde la trace : « prise de
                // la carte » puis « déplacée de (+0,+0) ». Six points laissent
                // passer les clics et n'enlèvent rien au déplacement.
                DragGesture(minimumDistance: 6, coordinateSpace: .global)
                    .onChanged { _ in
                        guard let window = hostWindow else { return }
                        // LA POIGNÉE EST PRIORITAIRE, ET C'ÉTAIT LE VRAI DÉFAUT.
                        //
                        // Quand on tire la poignée du coin, elle pose un verrou de
                        // position pour qu'aucun autre écrivain ne bouge la carte
                        // pendant le redimensionnement. Or ce geste-ci commençait
                        // par EFFACER ce verrou, puis tirait la fenêtre dans son
                        // coin pendant que la poignée la ramenait dans le sien.
                        // Cinquante-six images de bras de fer, visibles dans le
                        // journal : « top-left (457,1135) → (323,1194) Δ146.4 »,
                        // répété à chaque image. Un verrou posé veut dire qu'un
                        // autre geste a la main : on s'efface.
                        if (window as? FloatingPanel)?.lockedTopLeft != nil { return }
                        if dragStartOrigin == nil {
                            (window as? FloatingPanel)?.isUserMoving = true
                            dragStartOrigin = window.frame.origin
                            dragStartMouse = NSEvent.mouseLocation
                            GrammatixLog.log("drag", String(
                                format: "prise de la carte @top-left(%.0f,%.0f)",
                                window.frame.origin.x, window.frame.maxY))
                        }
                        guard let origin = dragStartOrigin,
                              let mouse = dragStartMouse else { return }
                        let now = NSEvent.mouseLocation
                        window.setFrameOrigin(NSPoint(x: origin.x + (now.x - mouse.x),
                                                      y: origin.y + (now.y - mouse.y)))
                    }
                    .onEnded { _ in
                        if let window = hostWindow, let origin = dragStartOrigin {
                            GrammatixLog.log("drag", String(
                                format: "déplacée de (%+.0f,%+.0f) → top-left(%.0f,%.0f)",
                                window.frame.origin.x - origin.x,
                                window.frame.origin.y - origin.y,
                                window.frame.origin.x, window.frame.maxY))
                        }
                        (hostWindow as? FloatingPanel)?.isUserMoving = false
                        dragStartOrigin = nil
                        dragStartMouse = nil
                    }
            )
            // Filet : si un clic atteint malgré tout le fond, il déplace aussi.
            .background(WindowDragSurface())
            .background(
                GeometryReader { proxy in
                    Color.clear.preference(key: ContentHeightKey.self, value: proxy.size.height)
                }
            )
            .onPreferenceChange(ContentHeightKey.self) { height in
                onPreferredHeight(height)   // full outer height (already zoom-scaled)
            }
            // PIN THE CARD TO THE WINDOW'S TOP. Without this, NSHostingView
            // centres the content whenever the window is momentarily taller than
            // the card (the window's height is estimated/animated, the content's
            // is exact) — and a centred card slides by half of every mismatch,
            // which reads as the TEXT trembling even when the window is steady.
            // Pinned, any transient mismatch is an invisible sliver of empty
            // margin at the bottom; the content itself never moves.
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private func resizeIcon() -> some View {
        Image("ResizeIcon")
            .resizable().renderingMode(.template)
            .frame(width: 16, height: 16)
            .foregroundStyle(.secondary)
            .opacity(0.1)                          // ghost-faint — barely there
    }

    /// BOTTOM-RIGHT — the single resize grip. Drag to zoom the whole card (window
    /// AND text scale together); double-click resets to the normal size.
    private var windowResizeControl: some View {
        WindowResizeSurface(onResize: onWindowResize)
            .frame(width: 30, height: 30)          // generous grab target
            .overlay(resizeIcon().allowsHitTesting(false))
            .help("Drag to resize the card — keep going past the edge and the text zooms too. Double-click to reset")
    }

    // MARK: Card-level selection header (single-word, no Correction section)

    @State private var showHeaderLangPicker = false

    private var isSingleWordSelection: Bool {
        let t = viewModel.sourceText.trimmingCharacters(in: .whitespacesAndNewlines)
        return !t.isEmpty && !t.contains { $0.isWhitespace }
    }

    private var hasCorrectionGroup: Bool { groups.contains { $0.task == .correct } }

    /// The detected language of the selected word — same priority-biased logic as
    /// the Correction subtitle, so a word valid in several languages files under
    /// the user's own language. A manual override wins.
    private var selectionLanguageLabel: String? {
        let word = viewModel.sourceText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !word.isEmpty else { return nil }
        if let forced = viewModel.forcedLanguage { return forced }
        if !pickerLanguages.isEmpty,
           let lang = pickerLanguages.first(where: { CombinedPromptBuilder.isValidSpelling(word, languageName: $0) }) {
            return lang
        }
        return CombinedPromptBuilder.detectLanguageName(word, priority: pickerLanguages)
    }

    /// Shows the looked-up word + its detected language (with manual override)
    /// when Correction isn't there to carry that information itself.
    @ViewBuilder
    private var selectionHeader: some View {
        if isSingleWordSelection, !hasCorrectionGroup {
            let word = viewModel.sourceText.trimmingCharacters(in: .whitespacesAndNewlines)
            VStack(alignment: .leading, spacing: 6 * fonts.scale) {
                HStack(spacing: 6) {
                    Button { copy(word) } label: {
                        Text(word)
                            .font(fonts.body.weight(.medium))
                            .textSelection(.enabled)
                    }
                    .buttonStyle(.plain)
                    .help("Click to copy")
                    if let lang = selectionLanguageLabel {
                        Button { showHeaderLangPicker.toggle() } label: {
                            HStack(spacing: 3) {
                                Text("· \(lang) word")
                                if !pickerLanguages.isEmpty {
                                    Image(systemName: "chevron.down")
                                        .font(.system(size: 8, weight: .semibold))
                                }
                            }
                            // Semibold + brighter than `.secondary`: at 11pt on
                            // dark glass the regular-weight hairlines melt into
                            // the blur — weight is what makes it legible, not
                            // size, so the header keeps its quiet hierarchy.
                            .font(fonts.caption.weight(.semibold))
                            .foregroundStyle(Color.primary.opacity(0.72))
                        }
                        .buttonStyle(.plain)
                        .help("Wrong language? Pick the correct one")
                    }
                    Spacer()
                }
                if showHeaderLangPicker, !pickerLanguages.isEmpty {
                    HStack(spacing: 6) {
                        Text("Language:").font(fonts.caption).foregroundStyle(.secondary)
                        ForEach(pickerLanguages, id: \.self) { lang in
                            Button {
                                viewModel.rerun(forcingLanguage: lang)
                                showHeaderLangPicker = false
                            } label: {
                                Text(lang)
                                    .font(fonts.caption)
                                    .padding(.horizontal, 8).padding(.vertical, 3)
                                    .background(Color.secondary.opacity(0.18), in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                        Spacer()
                    }
                }
            }
            .padding(.bottom, 4 * fonts.scale)
        }
    }

    /// The card's normal content (sections + chips), swapped out while the
    /// conversation overlay is open.
    private var mainSections: some View {
        VStack(alignment: .leading, spacing: 10 * fonts.scale) {
            // Card switcher: the active card's name, tappable when there are
            // other cards — picking one re-runs everything on the same selection.
            if let cardName, availableCards.count > 1 {
                Menu {
                    ForEach(availableCards, id: \.id) { card in
                        Button((card.name == cardName ? "✓ " : "") + card.name) {
                            if card.name != cardName { onSwitchCard(card.id) }
                        }
                    }
                } label: {
                    HStack(spacing: 6) {   // same air as a section's icon↔title
                        Image(systemName: "square.on.square")
                            .font(.system(size: 10 * fonts.scale, weight: .semibold))
                        Text(cardName)
                            .font(fonts.caption.weight(.semibold))
                    }
                    .foregroundStyle(.secondary)
                    .contentShape(Rectangle())
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("Switch card — click to pick another (reruns on the same selection)")
                // A touch of air between this header and the first section.
                .padding(.bottom, 5 * fonts.scale)
            }
            // For a single-word lookup where Correction is hidden (Sentences only),
            // the language indicator + manual override that Correction used to
            // provide would be lost — so show the word and its detected language
            // here, right under the card name.
            selectionHeader
            ForEach(Array(groups.enumerated()), id: \.element.id) { index, group in
                // Minimal mode: a thin separator between sections (instead of the
                // tinted section cards).
                if !showColors, index > 0 {
                    Divider().opacity(0.5)
                        .padding(.vertical, 2 * fonts.scale)
                }
                SectionCard(
                    group: group,
                    sourceText: viewModel.sourceText,
                    fonts: fonts,
                    pickerLanguages: pickerLanguages,
                    forcedLanguage: viewModel.forcedLanguage,
                    stateFor: { viewModel.states[$0] ?? ResultViewModel.TaskState() },
                    onCopy: copy,
                    onReplace: replace,
                    onForceLanguage: { viewModel.rerun(forcingLanguage: $0) },
                    onConversation: { openConversation($0) },
                    onChangeTranslationLanguage: { viewModel.changeTranslationLanguage($0, to: $1) },
                    colored: showColors,
                    appLanguage: appLanguage
                )
            }
            // Bottom row: the on-demand chips.
            // (Toute la chaîne « Save this word » a été retirée le 2026-08-07 :
            //  `onSaveVocab` n'était jamais assigné, le bouton ne pouvait donc
            //  jamais apparaître — vestige du deck Practice de la V1.)
            if !viewModel.pendingWidgets.isEmpty {
                if !showColors {
                    Divider().opacity(0.5).padding(.vertical, 2 * fonts.scale)
                }
                HStack(alignment: .center, spacing: 8) {
                    OnDemandChipsRow(widgets: viewModel.pendingWidgets, fonts: fonts,
                                     colored: showColors) {
                        viewModel.runWidget($0)
                    }
                    Spacer(minLength: 8)
                }
                .padding(.trailing, 18 * fonts.scale)   // clear the corner resize grip
            }
        }
    }

    // MARK: Conversation mode

    /// The language NAME the given text is written in (Apple's on-device detector).
    /// Used to anchor the conversation's "my language" on the highlighted source.
    private func detectedLanguageName(of text: String) -> String? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return nil }
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(t)
        guard let code = recognizer.dominantLanguage?.rawValue else { return nil }
        let names = ["en": "English", "fr": "French", "es": "Spanish",
                     "pt": "Portuguese", "it": "Italian", "de": "German",
                     "nl": "Dutch", "ru": "Russian", "el": "Greek", "ko": "Korean"]
        return names[code]
    }

    /// Opens the bilingual chat overlay for one translation language, seeded
    /// with the card's selection and its already-generated translation.
    private func openConversation(_ language: String) {
        guard !language.isEmpty else { return }
        // REUSE this language's conversation if it already exists (kept for the card's
        // lifetime) — so leaving and coming back, or hopping between languages, keeps
        // every chat's messages and half-typed draft intact.
        let model: ConversationModel
        if let existing = viewModel.conversations[language] {
            model = existing
        } else {
            // "My language" for the chat is the language of what I HIGHLIGHTED (the
            // card's source text) — e.g. I selected French → French. So when I later
            // type in the anchor language (Portuguese), it comes back to French, not
            // to the UI language. Falls back to the UI language if detection fails or
            // the source is already the anchor language.
            // Seed the chat with the CORRECTED text (typos fixed), not the raw
            // selection — so the conversation starts from clean text.
            let seed = viewModel.correctedSourceText
            let sourceLang = detectedLanguageName(of: seed)
            let myLang = (sourceLang != nil && sourceLang != language) ? sourceLang! : myLanguage
            model = ConversationModel(
                language: language,
                myLanguage: myLang,
                seedOriginal: seed,
                // The card's own translation rows are reused when the seed's
                // target matches one — zero extra calls.
                // `weak` obligatoire : le modèle est stocké dans
                // `viewModel.conversations`, une capture forte créerait un cycle
                // de rétention VM → dictionnaire → modèle → closure → VM qui
                // fuiterait tout le view-model à chaque conversation ouverte.
                existingTranslation: { [weak viewModel] in viewModel?.translationOutput(for: $0) },
                translate: { [weak viewModel] text, target in
                    guard let viewModel else { throw CancellationError() }
                    return try await viewModel.conversationTranslate(text, to: target)
                },
                captureSelection: onCaptureSelection,
                // Reopened from History: restore this language's saved messages instead
                // of a fresh seed (0 API calls). nil for a live card → normal seed.
                seededMessages: viewModel.seededConversations[language]
            )
            viewModel.conversations[language] = model
        }
        withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
            conversationModel = model
        }
        onConversationChange(model)
    }

    // MARK: Grouping (all translations collapse into a single section)

    private var groups: [ResultGroup] {
        var result: [ResultGroup] = []
        var translations: [ResultGroup.Item] = []
        var translationSlot: Int?

        var translationColorHex: String?

        // Only ACTIVE widgets render as sections (instant ones, plus on-demand
        // ones already clicked). The rest live in the chips row.
        for widget in viewModel.widgets where viewModel.isActive(widget) {
            if widget.task == .translate {
                if translationSlot == nil { translationSlot = result.count }
                if translationColorHex == nil { translationColorHex = widget.colorHex }
                translations.append(.init(widgetID: widget.id, label: widget.language))
            } else {
                result.append(ResultGroup(
                    id: widget.id.uuidString,
                    task: widget.task,
                    // Carry the language label for conjugation sections.
                    items: [.init(widgetID: widget.id,
                                  label: widget.task == .conjugate ? widget.language : nil)],
                    colorHex: widget.colorHex,
                    // Tone / Custom sections carry their precise name.
                    titleOverride: (widget.task == .tone || widget.task == .custom)
                        ? widget.title : nil,
                    copyable: widget.customCopyable ?? true
                ))
            }
        }
        if !translations.isEmpty {
            let group = ResultGroup(id: "translation", task: .translate,
                                    items: translations, colorHex: translationColorHex)
            result.insert(group, at: min(translationSlot ?? result.count, result.count))
        }
        return result
    }

    private func copy(_ text: String) {
        Clipboard.write(text, reason: "card copy button")
    }

    private func replace(_ text: String) {
        onReplace(text)
        // Live cards close after replacing (replace-and-dismiss); a card reopened
        // from History stays open so you can inject several times and close it
        // yourself.
        if replaceClosesCard { onClose() }
    }
}

// MARK: - Close button (red macOS-style dot, straddling the card edge)

private struct CloseDot: View {
    let action: () -> Void
    @State private var hovering = false

    /// Côté de la zone sensible. Le dessin fait 18 points, la zone 30 : on vise
    /// large, on dessine petit. Voir `hitSide` au point d'appel pour le recalage.
    static let hitSide: CGFloat = 30

    var body: some View {
        Button(action: action) {
            ZStack {
                // LE SURVOL EST DÉCIDÉ PAR CE RECTANGLE, ET PAR LUI SEUL.
                //
                // Avant, il était décidé par le dessin lui-même, qui grandit de
                // 0,92 à 1,18 au survol. La géométrie qui sert à tester le survol
                // bougeait donc pendant l'animation déclenchée par ce même survol,
                // et le pointeur se retrouvait par instants hors de la forme en
                // cours de calcul : la croix clignotait puis disparaissait, au
                // centre du bouton, là où elle aurait dû être la plus sûre.
                //
                // La zone est maintenant fixe, rectangulaire et indépendante de
                // toute animation. Le dessin, lui, ne participe plus du tout au
                // test : tant que la souris est dans le carré, la croix reste.
                Color.clear
                    .frame(width: Self.hitSide, height: Self.hitSide)
                    .contentShape(Rectangle())

                ZStack {
                    // Rouge clair au repos, rouge de fermeture macOS au survol.
                    Circle().fill(hovering ? Color(red: 1.0, green: 0.36, blue: 0.34)
                                           : Color(red: 1.0, green: 0.46, blue: 0.45))
                    Image(systemName: "xmark")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundStyle(.black.opacity(hovering ? 0.6 : 0))
                }
                .overlay(Circle().strokeBorder(Color.black.opacity(hovering ? 0.18 : 0), lineWidth: 0.5))
                .frame(width: 18, height: 18)
                // Au repos ≈ la taille du bouton de fermeture natif ; un peu plus au survol.
                .scaleEffect(hovering ? 1.18 : 0.92)
                .shadow(color: .black.opacity(hovering ? 0.25 : 0), radius: 1.5, y: 0.5)
                .allowsHitTesting(false)
            }
            .frame(width: Self.hitSide, height: Self.hitSide)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .keyboardShortcut(.cancelAction)
        .onHover { hovering = $0 }
        .animation(.spring(response: 0.25, dampingFraction: 0.6), value: hovering)
        .help("Close")
    }
}

// MARK: - A grouped section

struct ResultGroup: Identifiable {
    struct Item: Identifiable {
        let widgetID: UUID
        let label: String?      // language name, for translations
        var id: UUID { widgetID }
    }
    let id: String
    let task: LLMTask
    let items: [Item]
    var colorHex: String? = nil   // custom accent; nil = task default
    var titleOverride: String? = nil   // e.g. "Tone · Friendly", a custom action's name
    /// .custom: true = copyable block + ⇄ replace; false = plain read-only text.
    var copyable: Bool = true

    var title: String {
        titleOverride ?? (task == .translate ? "Translation" : task.title)
    }

    /// Accent colour: the user's custom colour if set, else the task default.
    var color: Color { CardColors.resolve(hex: colorHex, task: task) }
}

/// Default section accent colours, and resolution of a custom hex override.
enum CardColors {
    /// A curated palette of 15 MAXIMALLY-DISTINCT colours — one per task, each from
    /// a different colour family (spread around the wheel, with lightness variation
    /// so even close hues stay separable). Every pair was checked so no two sections
    /// ever look alike, whichever ones a card shows together. The familiar anchors
    /// are kept (Correction green, Rules blue, Translation purple, Synonyms orange,
    /// Antonyms rose). Previously-clashing sections are pulled apart: Rephrasing →
    /// indigo, Define → magenta, Pronunciation → sky, so the old teal/cyan cluster is
    /// gone; False friends → slate so it no longer reads like Antonyms' rose.
    static func `default`(for task: LLMTask) -> Color {
        let hex: String
        switch task {
        case .correct:      hex = "#34C759"   // green
        case .rules:        hex = "#0A84FF"   // blue
        case .rephrase:     hex = "#5E5CE6"   // indigo
        case .translate:    hex = "#AF52DE"   // purple
        case .synonyms:     hex = "#FF9500"   // orange
        case .antonyms:     hex = "#FF375F"   // rose
        case .conjugate:    hex = "#00C7BE"   // teal
        case .tone:         hex = "#FFC400"   // gold
        case .define:       hex = "#FF52C4"   // magenta
        case .custom:       hex = "#30D98A"   // mint
        case .styleCheck:   hex = "#A2734C"   // brown
        case .pronounce:    hex = "#34AADC"   // sky
        case .wordFamily:   hex = "#96D62E"   // lime
        case .falseFriends: hex = "#8896B5"   // slate
        case .etymology:    hex = "#FF6B4A"   // coral
        case .explain:      hex = "#FFD426"   // yellow (a lightbulb)
        }
        return Color(hex: hex) ?? .gray
    }

    static func resolve(hex: String?, task: LLMTask) -> Color {
        if let hex, !hex.isEmpty, let c = Color(hex: hex) { return c }
        return `default`(for: task)
    }
}

extension Color {
    /// Builds a colour from a "#RRGGBB" (or "RRGGBB") hex string.
    init?(hex: String) {
        var s = hex.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("#") { s.removeFirst() }
        guard s.count == 6, let v = UInt32(s, radix: 16) else { return nil }
        self.init(
            .sRGB,
            red: Double((v >> 16) & 0xFF) / 255,
            green: Double((v >> 8) & 0xFF) / 255,
            blue: Double(v & 0xFF) / 255,
            opacity: 1
        )
    }

    /// Returns "#RRGGBB" for this colour (best-effort via NSColor).
    func toHex() -> String {
        let ns = NSColor(self).usingColorSpace(.sRGB) ?? NSColor.gray
        let r = Int((ns.redComponent * 255).rounded())
        let g = Int((ns.greenComponent * 255).rounded())
        let b = Int((ns.blueComponent * 255).rounded())
        return String(format: "#%02X%02X%02X", r, g, b)
    }
}

/// Flag emoji for a language NAME (English key, as stored on widgets). Covers the
/// common languages; anything without a clear single-country flag falls back to 🌐.
enum LanguageFlags {
    private static let map: [String: String] = [
        "English": "🇬🇧", "French": "🇫🇷", "Spanish": "🇪🇸", "Portuguese": "🇵🇹",
        "German": "🇩🇪", "Italian": "🇮🇹", "Dutch": "🇳🇱", "Russian": "🇷🇺",
        "Greek": "🇬🇷", "Korean": "🇰🇷", "Japanese": "🇯🇵", "Chinese": "🇨🇳",
        "Arabic": "🇸🇦", "Polish": "🇵🇱", "Turkish": "🇹🇷", "Swedish": "🇸🇪",
        "Norwegian": "🇳🇴", "Danish": "🇩🇰", "Finnish": "🇫🇮", "Czech": "🇨🇿",
        "Hungarian": "🇭🇺", "Romanian": "🇷🇴", "Ukrainian": "🇺🇦", "Hebrew": "🇮🇱",
        "Hindi": "🇮🇳", "Thai": "🇹🇭", "Vietnamese": "🇻🇳", "Indonesian": "🇮🇩",
        "Malay": "🇲🇾", "Filipino": "🇵🇭", "Tagalog": "🇵🇭", "Bulgarian": "🇧🇬",
        "Croatian": "🇭🇷", "Serbian": "🇷🇸", "Slovak": "🇸🇰", "Slovenian": "🇸🇮",
        "Persian": "🇮🇷", "Farsi": "🇮🇷", "Bengali": "🇧🇩", "Urdu": "🇵🇰",
        "Tamil": "🇮🇳", "Swahili": "🇰🇪", "Afrikaans": "🇿🇦", "Icelandic": "🇮🇸",
        "Estonian": "🇪🇪", "Latvian": "🇱🇻", "Lithuanian": "🇱🇹",
        // Élargissement du 2026-08-08 : le menu circulaire propose désormais
        // TOUTES les langues, pas les quatorze courantes. Sans ces entrées, un
        // anneau composé de langues moins répandues n'aurait affiché qu'une
        // rangée de globes identiques, donc illisible d'un coup d'œil — ce que
        // l'anneau demande précisément de savoir faire. Ajouts seulement :
        // aucune correspondance existante n'est touchée.
        "Albanian": "🇦🇱", "Bosnian": "🇧🇦", "Macedonian": "🇲🇰",
        "Belarusian": "🇧🇾", "Georgian": "🇬🇪", "Armenian": "🇦🇲",
        "Azerbaijani": "🇦🇿", "Kazakh": "🇰🇿", "Uzbek": "🇺🇿",
        "Mongolian": "🇲🇳", "Pashto": "🇦🇫", "Punjabi": "🇮🇳",
        "Gujarati": "🇮🇳", "Marathi": "🇮🇳", "Telugu": "🇮🇳",
        "Kannada": "🇮🇳", "Malayalam": "🇮🇳", "Sinhala": "🇱🇰",
        "Nepali": "🇳🇵", "Burmese": "🇲🇲", "Khmer": "🇰🇭", "Lao": "🇱🇦",
        "Amharic": "🇪🇹", "Somali": "🇸🇴", "Hausa": "🇳🇬", "Yoruba": "🇳🇬",
        "Zulu": "🇿🇦", "Irish": "🇮🇪", "Maltese": "🇲🇹",
        "Luxembourgish": "🇱🇺", "Ancient Greek": "🇬🇷",
        // Ces deux-là n'ont pas de drapeau national ; celui de leur nation
        // constitutive est le seul qui les désigne sans ambiguïté.
        "Welsh": "🏴󠁧󠁢󠁷󠁬󠁳󠁿", "Scottish Gaelic": "🏴󠁧󠁢󠁳󠁣󠁴󠁿",
        // Catalan, basque, galicien, kurde et espéranto restent volontairement
        // sur le globe : aucun drapeau ne les désigne sans prendre parti.
    ]
    static func emoji(for language: String) -> String {
        map[language.trimmingCharacters(in: .whitespaces)] ?? "🌐"
    }

    /// Languages with a custom bundled flag image (no emoji flag exists), else nil.
    static func assetName(for language: String) -> String? {
        switch language.trimmingCharacters(in: .whitespaces) {
        case "Latin": return "LatinFlag"      // SPQR — the Roman standard
        default:      return nil
        }
    }

    /// A consistent accent colour per language (for the minimal conversation
    /// labels). Cosmetic — just gives each language its own identity.
    static func accentColor(for language: String) -> Color {
        switch language.trimmingCharacters(in: .whitespaces) {
        case "English":    return .blue
        case "French":     return .purple
        case "Spanish":    return .pink
        case "Portuguese": return .green
        case "German":     return .orange
        case "Italian":    return .teal
        case "Dutch":      return .cyan
        case "Russian":    return .red
        case "Greek":      return .indigo
        case "Korean":     return .mint
        case "Japanese":   return .pink
        case "Chinese":    return .red
        case "Arabic":     return .green
        default:           return .accentColor
        }
    }

    /// A flag for a language: the custom image when there is one, else the emoji.
    /// Both go in the SAME fixed-width cell, centred, so every flag lines up in a
    /// column (image and emoji cells no longer drift). The image height is tuned to
    /// an emoji flag's visible height.
    static func view(for language: String, size: CGFloat) -> some View {
        let cell = size * 1.35
        return Group {
            if let asset = assetName(for: language) {
                Image(asset).resizable().scaledToFit().frame(height: size * 0.68)
            } else {
                Text(emoji(for: language)).font(.system(size: size))
            }
        }
        .frame(width: cell, alignment: .center)
    }
}

struct SectionCard: View {
    let group: ResultGroup
    var sourceText: String = ""
    var fonts: CardFonts = CardFonts()
    var pickerLanguages: [String] = []
    var forcedLanguage: String?
    let stateFor: (UUID) -> ResultViewModel.TaskState
    let onCopy: (String) -> Void
    let onReplace: (String) -> Void
    var onForceLanguage: (String) -> Void = { _ in }
    /// Opens the bilingual conversation overlay for a translation language.
    var onConversation: (String) -> Void = { _ in }
    /// Swap a translation row's target language (widgetID, new language).
    var onChangeTranslationLanguage: (UUID, String) -> Void = { _, _ in }
    /// Whether the translation language is changeable (a live card) or fixed (a
    /// read-only History detail — no dead chevron there).
    var canChangeLanguage: Bool = true
    /// Coloured (tinted background + border) vs minimal (transparent, title only).
    var colored: Bool = true
    /// Interface language, for the little bits of chrome this card writes itself
    /// (e.g. the "nothing to correct" line, which is ours, not the model's).
    var appLanguage: String = "English"

    /// The language a saved vocab word should file under — the SAME priority-biased
    /// detection as the "French word" correction label, so a word valid in several
    /// languages (e.g. "nuance") lands in the user's language, not a naive guess.
    private var vocabLanguage: String {
        let word = sourceText.trimmingCharacters(in: .whitespacesAndNewlines)
        if let forced = forcedLanguage { return forced }
        // SAME priority-biased detection the correction uses (valid OR close typo, in
        // priority order) — so a word the card reads as French (e.g. "Antonym" → French)
        // is spoken with a FRENCH voice and filed under French, not English.
        return CombinedPromptBuilder.sourceLanguageUpfront(forWord: word, priority: pickerLanguages) ?? "English"
    }

    @State private var showLangPicker = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                if group.task == .pronounce, SpeechService.canSpeak(languageName: vocabLanguage) {
                    // The Pronunciation header IS the play control: click the icon or
                    // title to hear the word (in the word's own language's voice).
                    Button {
                        SpeechService.shared.speak(sourceText, languageName: vocabLanguage)
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: group.task.systemImage)
                            Text(group.title).font(fonts.sectionTitle)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Click to hear the pronunciation")
                } else {
                    Image(systemName: group.task.systemImage)
                    Text(group.title).font(fonts.sectionTitle)
                }
                if let sub = correctionSubtitle {
                    Button { showLangPicker.toggle() } label: {
                        HStack(spacing: 3) {
                            Text("· \(sub)")
                            if !pickerLanguages.isEmpty {
                                Image(systemName: "chevron.down")
                                    .font(.system(size: 8, weight: .semibold))
                            }
                        }
                        // Semibold + brighter than `.secondary`: at 11pt on dark
                        // glass the regular-weight hairlines melt into the blur —
                        // weight is what makes "· English sentence" legible, not
                        // size, so the header keeps its quiet hierarchy.
                        .font(fonts.caption.weight(.semibold))
                        .foregroundStyle(Color.primary.opacity(0.72))
                    }
                    .buttonStyle(.plain)
                    .help("Wrong language? Pick the correct one")
                }
                Spacer()
            }
            .foregroundStyle(group.color)

            if group.task == .correct, showLangPicker, !pickerLanguages.isEmpty {
                languagePicker
            }

            if group.task == .translate {
                ForEach(group.items) { item in
                    translationRow(item)
                }
            } else {
                singleBody(group.items[0])
            }
        }
        .padding(colored ? 10 : 2)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(colored ? group.color.opacity(0.10) : .clear,
                    in: RoundedRectangle(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(colored ? group.color.opacity(0.18) : .clear)
        )
    }

    // One non-translation result (Correction / Rules / Synonyms / Antonyms).
    // Every word is a one-click copy chip; there is no separate copy button.
    @ViewBuilder
    private func singleBody(_ item: ResultGroup.Item) -> some View {
        let state = stateFor(item.widgetID)

        if !hasResult(state) {
            resultText(state)               // loading / error / placeholder
        } else {
            switch group.task {
            case .correct:
                correctionBody(state)
            case .rules, .styleCheck:
                // Style check reuses the Rules renderer: same WRONG/FIX/TYPE/WHY
                // blocks (diff highlight, type badge, explanation).
                RulesView(text: state.output, fonts: fonts)
            case .rephrase:
                rephraseBody(state)
            case .conjugate:
                ConjugationView(text: state.output, language: group.items.first?.label,
                                fonts: fonts, color: group.color, onCopy: onCopy)
            case .synonyms, .antonyms:
                WordChips(tokens: commaTokens(state.output), color: group.color,
                          fonts: fonts, onCopy: onCopy)
            case .tone, .custom:
                if group.copyable {
                    // A rewritten text: one copyable block + the ⇄ replace button.
                    HStack(alignment: .top, spacing: 6) {
                        valueChips(state.output, color: group.color)
                        Spacer(minLength: 4)
                        replaceButton(state.output)
                    }
                } else {
                    // Plain read-only text (e.g. a custom "explain" prompt).
                    Text(state.output)
                        .font(fonts.body)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            case .define:
                DefineView(text: state.output, fonts: fonts, color: group.color,
                           onCopy: onCopy)
            case .pronounce:
                PronunciationView(text: state.output, fonts: fonts,
                                  color: group.color, onCopy: onCopy)
            case .wordFamily:
                WordChips(tokens: commaTokens(state.output), color: group.color,
                          fonts: fonts, onCopy: onCopy)
            case .falseFriends, .etymology, .explain:
                Text(state.output)
                    .font(fonts.body)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            default:
                WordChips(tokens: wordTokens(state.output), color: group.color,
                          fonts: fonts, onCopy: onCopy)
            }
        }
    }

    // Correction. A single word uses the compact "wrong → corrected" arrow form.
    // A whole sentence is shown as one copy button (copies the entire phrase) with
    // the fixes highlighted green inline — the arrow form is unreadable for phrases.
    @ViewBuilder
    private func correctionBody(_ state: ResultViewModel.TaskState) -> some View {
        let changed = WordDiff.hasChanges(from: sourceText, to: state.output)
        // The compact arrow form is only for a single LATIN word. Sentences and
        // space-less scripts (CJK/Thai) use the whole-phrase form instead.
        let isSingleLatinWord = state.output.split(whereSeparator: { $0.isWhitespace }).count <= 1
            && !WordDiff.hasSpacelessScript(state.output)
        let selectionIsWord = sourceText.split(whereSeparator: { $0.isWhitespace }).count <= 1

        if changed && isSingleLatinWord {
            // Single word: wrong (red, struck) → corrected word (green copy chip).
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                WordDiff.originalHighlighted(from: sourceText, to: state.output, font: fonts.body)
                    .font(fonts.bodyEmph)
                    .fixedSize(horizontal: false, vertical: true)
                Image(systemName: "arrow.right")
                    .font(fonts.caption).foregroundStyle(.secondary)
                WordChips(tokens: correctedTokens(state.output), color: group.color,
                          fonts: fonts, onCopy: onCopy)
                Spacer(minLength: 4)
                replaceButton(state.output)
            }
        } else if !changed {
            // NOTHING TO CORRECT. We used to reprint the user's own text in a green
            // block, with a replace button that pasted back an identical string: it
            // looked like work had been done, and it spent the most-looked-at spot on
            // the card saying nothing. A section with nothing to report should shrink,
            // not perform — so it collapses to the SAME quiet green line that Rules
            // and Style check already use for their clean state. One visual language
            // for "all good", wherever it happens on the card.
            if selectionIsWord {
                // A single word IS the subject of the card, so it has to stay on
                // screen — dropping it left a lookup card with no idea what it was
                // about, and an exported card with no title. The word keeps its
                // copyable chip, exactly as it does when it IS corrected, and the
                // confirmation sits beside it as an annotation, one size down: the
                // word leads, the verdict follows.
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    valueChips(state.output, color: group.color)
                    Label(UIText.t("Correctly spelled.", in: appLanguage),
                          systemImage: "checkmark.seal.fill")
                        .font(fonts.bodySmall)
                        .foregroundStyle(.green)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
            } else {
                // A sentence is a different matter: reprinting it is exactly the
                // noise we just removed, and the sentence is right there in the
                // Rephrasing and Translation sections anyway.
                Label(UIText.t("Nothing to correct.", in: appLanguage),
                      systemImage: "checkmark.seal.fill")
                    .font(fonts.body)
                    .foregroundStyle(.green)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } else {
            // Sentence → one wrapping copy block (fixes highlighted green inline).
            HStack(alignment: .top, spacing: 6) {
                valueChips(state.output, color: group.color,
                           display: WordDiff.correctedHighlighted(from: sourceText, to: state.output))
                Spacer(minLength: 4)
                replaceButton(state.output)
            }
        }
    }

    /// A copyable value: a compact chip for a single word, a wrapping phrase block
    /// for multiple words (so short results never stretch to full width).
    /// `display` is an optional rich rendering (e.g. green fixes) used for phrases.
    @ViewBuilder
    private func valueChips(_ text: String, color: Color, display: Text? = nil) -> some View {
        // A phrase (multiple words) OR a space-less script (CJK/Thai) → one wrapping
        // block (which can show rich highlighting). A single word → a compact chip.
        if text.split(whereSeparator: { $0.isWhitespace }).count > 1
            || WordDiff.hasSpacelessScript(text) {
            PhraseChip(text: text, display: display, color: color, fonts: fonts, onCopy: onCopy)
        } else {
            WordChips(tokens: [ChipToken(text: text)], color: color, fonts: fonts, onCopy: onCopy)
        }
    }

    // Rephrasing: the suggested phrasing (copyable, with ⇄) + a short "why".
    @ViewBuilder
    private func rephraseBody(_ state: ResultViewModel.TaskState) -> some View {
        let parsed = parseRephrase(state.output)
        VStack(alignment: .leading, spacing: 6) {
            if !parsed.better.isEmpty {
                HStack(alignment: .top, spacing: 6) {
                    valueChips(parsed.better, color: group.color)
                    Spacer(minLength: 4)
                    replaceButton(parsed.better)
                }
            }
            if !parsed.why.isEmpty {
                Text(parsed.why)
                    .font(fonts.bodySmall)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.leading, 10)
                    .overlay(alignment: .leading) {
                        RoundedRectangle(cornerRadius: 1.5)
                            .fill(group.color.opacity(0.55))
                            .frame(width: 3)
                    }
            }
            if !parsed.memory.isEmpty, sourceAddressesInformally() { memoryNote(parsed.memory) }
        }
    }

    /// True when the SELECTED text addresses someone with the informal « tu »
    /// (tu/te/toi/ton/ta/tes/t'…). A register note (vouvoiement) only makes sense
    /// then — a 3rd-person sentence ("la plupart des étudiants…") has nothing to
    /// convert, so any "vouvoiement applied" note the model emits is spurious and
    /// must be hidden.
    private func sourceAddressesInformally() -> Bool {
        let markers: Set<String> = ["tu", "te", "toi", "ton", "ta", "tes", "toi-même", "toi-meme"]
        let words = sourceText.lowercased()
            .split { !($0.isLetter || $0 == "'" || $0 == "’") }
            .map(String.init)
        return words.contains { markers.contains($0) || $0.hasPrefix("t'") || $0.hasPrefix("t’") }
    }

    /// A discreet BLUE line under a section, shown when a USER MEMORY preference
    /// visibly shaped that section's output (e.g. vouvoiement). Makes the memory
    /// tangible without a second request. The note text comes from the model.
    @ViewBuilder
    private func memoryNote(_ text: String) -> some View {
        Label(text, systemImage: "brain")
            .font(fonts.caption)
            .foregroundStyle(.blue)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Splits an optional trailing "MEMORY: …" line off a section's output so the
    /// body renders clean and the note renders separately (blue). Returns the body
    /// and the note (nil when absent).
    private func splitMemoryLine(_ text: String) -> (body: String, note: String?) {
        var body: [String] = []
        var note: String?
        for raw in text.components(separatedBy: .newlines) {
            let trimmed = raw.trimmingCharacters(in: .whitespaces).uppercased()
            if trimmed.hasPrefix("MEMORY:") || trimmed.hasPrefix("MEMORY :") {
                let after = raw.drop(while: { $0 != ":" }).dropFirst()
                note = String(after).trimmingCharacters(in: .whitespaces)
            } else {
                body.append(raw)
            }
        }
        return (body.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines), note)
    }

    /// Parses the rephrase output (BETTER: … / WHY: … / optional MEMORY: …),
    /// tolerant of unlabeled text.
    private func parseRephrase(_ text: String) -> (better: String, why: String, memory: String) {
        func value(_ line: String, _ key: String) -> String? {
            let upper = line.uppercased()
            for prefix in ["\(key):", "\(key) :"] where upper.hasPrefix(prefix) {
                return String(line.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
            }
            return nil
        }
        var better = "", why = "", memory = "", lastKey: String?
        for raw in text.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }
            if let v = value(line, "BETTER") { better = v; lastKey = "BETTER" }
            else if let v = value(line, "WHY") { why = v; lastKey = "WHY" }
            else if let v = value(line, "MEMORY") { memory = v; lastKey = "MEMORY" }
            else if lastKey == "MEMORY" { memory += " " + line }
            else if lastKey == "WHY" { why += " " + line }
            else if lastKey == "BETTER" { better += " " + line }
            else if better.isEmpty { better = line; lastKey = "BETTER" }
        }
        return (better, why, memory)
    }

    // One language line inside the Translation section.
    @ViewBuilder
    private func translationRow(_ item: ResultGroup.Item) -> some View {
        let state = stateFor(item.widgetID)
        let current = item.label ?? ""
        VStack(alignment: .leading, spacing: 3) {
            if canChangeLanguage {
                // The language label is a menu: pick another to re-translate this row.
                Menu {
                    ForEach(WidgetSpec.commonLanguages, id: \.self) { lang in
                        Button {
                            onChangeTranslationLanguage(item.widgetID, lang)
                        } label: {
                            if lang == current {
                                Label(lang, systemImage: "checkmark")
                            } else {
                                Text(lang)
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 5) {
                        LanguageFlags.view(for: current, size: 13 * fonts.scale)
                        Text(current).foregroundStyle(.secondary)
                    }
                    .font(fonts.label)
                    .contentShape(Rectangle())
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("Click the language to translate this line into another one")
            } else {
                HStack(spacing: 5) {
                    LanguageFlags.view(for: current, size: 13 * fonts.scale)
                    Text(current).foregroundStyle(.secondary)
                }
                .font(fonts.label)
            }

            if hasResult(state) {
                // Split off an optional "MEMORY:" line so the translated text stays
                // clean (and copy/replace/conversation use the text ONLY), and show
                // the note as a discreet blue line below.
                let split = splitMemoryLine(state.output)
                VStack(alignment: .leading, spacing: 3) {
                    // Conversation on the LEFT, then the ⇄ replace button on the far
                    // right — so every ⇄ lines up with Correction/Rephrasing.
                    HStack(alignment: .center, spacing: 6) {
                        valueChips(split.body, color: group.color)
                        Spacer(minLength: 4)
                        conversationButton(item.label ?? "")
                            .padding(.trailing, 10)   // breathing room before the ⇄ column
                        replaceButton(split.body)
                    }
                    // Belt-and-suspenders: a vouvoiement note is meaningless for a
                    // language whose « you » is neutral — never show it there even
                    // if the model wrongly emitted one.
                    let neutralYou: Set<String> = ["English", "Chinese", "Japanese",
                                                   "Korean", "Thai", "Vietnamese"]
                    if let note = split.note, !note.isEmpty,
                       !neutralYou.contains(item.label ?? ""),
                       sourceAddressesInformally() {
                        memoryNote(note)
                    }
                }
            } else {
                resultText(state)
            }
        }
    }

    /// The ⇄ "replace selection" button (shared by Correction and Translation).
    private func replaceButton(_ text: String) -> some View {
        Button { onReplace(text) } label: {
            Image(systemName: "arrow.left.arrow.right")
        }
        .buttonStyle(.plain).foregroundStyle(.secondary)
        .help("Replace selection")
    }

    /// The 💬 button on each translation row: opens the bilingual conversation
    /// overlay for that language (live chats with someone who speaks it).
    private func conversationButton(_ language: String) -> some View {
        Button { onConversation(language) } label: {
            Image(systemName: "bubble.left.and.bubble.right")
        }
        .buttonStyle(.plain).foregroundStyle(.secondary)
        .help("Open a conversation in \(language) — translate their messages and your replies live")
    }

    // MARK: Tokenisation for the word chips

    /// Comma-separated items → chips (keeps multi-word items like "put forward").
    private func commaTokens(_ s: String) -> [ChipToken] {
        s.components(separatedBy: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .map { ChipToken(text: $0) }
    }

    /// Whitespace-separated words → chips.
    private func wordTokens(_ s: String) -> [ChipToken] {
        s.split(whereSeparator: { $0.isWhitespace }).map { ChipToken(text: String($0)) }
    }

    /// Corrected words → chips, emphasising the ones that were actually fixed.
    private func correctedTokens(_ s: String) -> [ChipToken] {
        WordDiff.correctedWords(from: sourceText, to: s)
            .map { ChipToken(text: $0.word, emphasized: $0.changed) }
    }

    private func hasResult(_ state: ResultViewModel.TaskState) -> Bool {
        !state.output.isEmpty && state.error == nil
    }

    /// Discreet inline language pills shown when the user taps the language label.
    private var languagePicker: some View {
        HStack(spacing: 6) {
            Text("Correct as:").font(fonts.caption).foregroundStyle(.secondary)
            ForEach(pickerLanguages, id: \.self) { lang in
                Button {
                    onForceLanguage(lang)
                    showLangPicker = false
                } label: {
                    Text(lang)
                        .font(fonts.caption)
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(group.color.opacity(0.18), in: Capsule())
                        .foregroundStyle(group.color)
                }
                .buttonStyle(.plain)
            }
            Spacer()
        }
    }

    /// For the Correction header: the language + kind the app recognised, e.g.
    /// "French word" / "English sentence" — detected from the corrected output
    /// (falls back to the source), so you can verify it picked the right language.
    private var correctionSubtitle: String? {
        guard group.task == .correct, let item = group.items.first else { return nil }
        let state = stateFor(item.widgetID)
        let text = state.output.isEmpty ? sourceText : state.output
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        // Whitespace = a sentence. CJK/Thai write without spaces, so also treat a
        // non-Latin string of a few characters as a sentence rather than a "word".
        let src = sourceText.trimmingCharacters(in: .whitespacesAndNewlines)
        let isSentence = src.contains(where: \.isWhitespace)
            || (CombinedPromptBuilder.isNonLatinScript(src) && src.count > 3)
        let kind = isSentence ? "sentence" : "word"

        // 1) Manual override wins.
        if let forced = forcedLanguage { return "\(forced) \(kind)" }
        // 2) For a single word, prefer the highest-priority language it's valid in
        //    (keeps the label consistent with the priority-driven correction).
        if !isSentence, !pickerLanguages.isEmpty,
           let lang = pickerLanguages.first(where: { CombinedPromptBuilder.isValidSpelling(trimmed, languageName: $0) }) {
            return "\(lang) \(kind)"
        }
        // 3) Fall back to detection (biased toward the user's configured languages).
        guard let lang = CombinedPromptBuilder.detectLanguageName(text, priority: pickerLanguages)
            ?? CombinedPromptBuilder.detectLanguageName(sourceText, priority: pickerLanguages) else { return nil }
        return "\(lang) \(kind)"
    }

    @ViewBuilder
    private func resultText(_ state: ResultViewModel.TaskState) -> some View {
        if let error = state.error {
            Label(error, systemImage: "exclamationmark.triangle")
                .font(fonts.caption).foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
        } else if state.output.isEmpty && state.isLoading {
            HStack(spacing: 6) {
                CardSpinner()
                Text("Generating…").font(fonts.caption).foregroundStyle(.secondary)
            }
        } else {
            Text(state.output.isEmpty ? "—" : state.output)
                .font(fonts.body)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: - On-demand chips row ("more" sections, generated on click)

/// The row of not-yet-generated sections: one tappable capsule per widget, in
/// its section colour. Clicking generates JUST that section.
struct OnDemandChipsRow: View {
    let widgets: [WidgetSpec]
    var fonts: CardFonts = CardFonts()
    var colored: Bool = true
    let onTap: (UUID) -> Void

    var body: some View {
        FlowLayout(spacing: colored ? 6 : 14, lineSpacing: 6) {
            ForEach(Array(widgets.enumerated()), id: \.element.id) { index, widget in
                // Minimal: a thin vertical bar between each button.
                if !colored, index > 0 {
                    Rectangle()
                        .fill(Color.secondary.opacity(0.35))
                        .frame(width: 1, height: 11 * fonts.scale)
                }
                chip(widget)
            }
        }
    }

    private func chip(_ widget: WidgetSpec) -> some View {
        let color = CardColors.resolve(hex: widget.colorHex, task: widget.task)
        return Button { onTap(widget.id) } label: {
            HStack(spacing: 5) {
                Image(systemName: widget.task.systemImage)
                    .font(.system(size: 10 * fonts.scale, weight: .semibold))
                Text(widget.chipTitle)
                    .font(fonts.caption.weight(.medium))
            }
            .foregroundStyle(color)   // the action's accent, in both modes
            .padding(.horizontal, colored ? 9 : 0).padding(.vertical, colored ? 4 : 0)
            .background(colored ? AnyShapeStyle(color.opacity(0.12)) : AnyShapeStyle(Color.clear),
                        in: Capsule())
            .overlay(Capsule().strokeBorder(colored ? color.opacity(0.25) : .clear))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(chipHelp(widget))
    }

    /// Tooltip: the section name, plus its configuration when it has one (e.g.
    /// the selected tenses for Conjugation) — detail on hover, zero visual cost.
    private func chipHelp(_ widget: WidgetSpec) -> String {
        if widget.task == .conjugate, let tenses = widget.tenses, !tenses.isEmpty {
            return "Generate \(widget.title) — \(tenses.joined(separator: ", "))"
        }
        return "Generate \(widget.title)"
    }
}


// MARK: - Define section (universal dictionary entry)

/// Renders the Define output: labelled rows (MEANING / REGISTER / EXAMPLES /
/// COLLOCATIONS / NUANCE). Examples and collocations become copy chips.
struct DefineView: View {
    let text: String
    var fonts: CardFonts = CardFonts()
    var color: Color = .cyan
    var onCopy: (String) -> Void = { _ in }

    private struct Row: Identifiable {
        let id = UUID()
        let label: String
        let value: String
        let isList: Bool   // examples / collocations render as chips
    }

    var body: some View {
        let rows = parse(text)
        VStack(alignment: .leading, spacing: 7) {
            if rows.isEmpty {
                Text(text.isEmpty ? "—" : text)
                    .font(fonts.body)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                ForEach(rows) { row in rowView(row) }
            }
        }
    }

    @ViewBuilder
    private func rowView(_ row: Row) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(row.label)
                .font(fonts.label).foregroundStyle(color)
            if row.isList {
                WordChips(tokens: listTokens(row.value), color: color,
                          fonts: fonts, onCopy: onCopy)
            } else {
                Text(row.value)
                    .font(fonts.body)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// Examples split on " | ", collocations on commas.
    private func listTokens(_ s: String) -> [ChipToken] {
        let parts = s.contains("|")
            ? s.components(separatedBy: "|")
            : s.components(separatedBy: ",")
        return parts
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .map { ChipToken(text: $0) }
    }

    private func parse(_ text: String) -> [Row] {
        // Every field the model might emit; only those present are shown, in the
        // order they appear in the output.
        let fields: [(key: String, label: String, isList: Bool)] = [
            ("MEANING", "Meaning", false),
            ("PRONUNCIATION", "Pronunciation", false),
            ("GRAMMAR", "Grammar", false),
            ("FORMALITY", "Formality", false),
            ("REGISTER", "Formality", false),   // legacy label from older outputs
            ("ORIGIN", "Origin", false),
            ("SYNONYMS", "Synonyms", true),
            ("ANTONYMS", "Antonyms", true),
            ("EXAMPLES", "Examples", true),
            ("COLLOCATIONS", "Collocations", true),
            ("NUANCE", "Nuance", false)
        ]
        var rows: [Row] = []
        var lastIndex: Int?
        for raw in text.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }
            var matched = false
            for f in fields {
                for prefix in ["\(f.key):", "\(f.key) :"] where line.uppercased().hasPrefix(prefix) {
                    let value = String(line.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
                    rows.append(Row(label: f.label, value: value, isList: f.isList))
                    lastIndex = rows.count - 1
                    matched = true
                    break
                }
                if matched { break }
            }
            // Continuation line → append to the previous field.
            if !matched, let i = lastIndex {
                rows[i] = Row(label: rows[i].label,
                              value: rows[i].value + " " + line,
                              isList: rows[i].isList)
            }
        }
        return rows
    }
}

// MARK: - Word / phrase chips (clickable copy)

/// One clickable token in a `WordChips` flow.
struct ChipToken: Identifiable {
    let id = UUID()
    let text: String
    var emphasized: Bool = false   // e.g. a corrected word → keep the accent colour
}

/// Renders text as a wrapping row of small, tappable "chips" — one per word (or
/// per comma-separated item). Clicking a chip copies just that word.
struct WordChips: View {
    let tokens: [ChipToken]
    var color: Color = .secondary
    var fonts: CardFonts = CardFonts()
    let onCopy: (String) -> Void

    @State private var copiedID: UUID?

    var body: some View {
        FlowLayout(spacing: 5, lineSpacing: 5) {
            ForEach(tokens) { token in
                chip(token)
            }
        }
    }

    @ViewBuilder
    private func chip(_ token: ChipToken) -> some View {
        let isCopied = copiedID == token.id
        Button {
            onCopy(token.text)
            copiedID = token.id
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                if copiedID == token.id { copiedID = nil }
            }
        } label: {
            Text(token.text)
                .font(fonts.body)
                .foregroundStyle(token.emphasized ? color : Color.primary)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(
                    color.opacity(token.emphasized ? 0.22 : 0.10),
                    in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                )
                .overlay { CopiedBadge(color: color, show: isCopied) }
                .contentShape(RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain)
        .help("Click to copy")
    }
}

/// A single tappable "chip" holding a whole phrase (e.g. a translation). Clicking
/// copies the entire text. Wraps onto multiple lines if long.
struct PhraseChip: View {
    let text: String                 // what gets copied
    var display: Text? = nil         // optional rich rendering (e.g. green fixes)
    var color: Color = .secondary
    var fonts: CardFonts = CardFonts()
    let onCopy: (String) -> Void

    @State private var copied = false

    var body: some View {
        Button {
            onCopy(text)
            copied = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { copied = false }
        } label: {
            (display ?? Text(text))
                .font(fonts.body)
                .foregroundStyle(Color.primary)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .background(
                    color.opacity(0.12),
                    in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                )
                .overlay { CopiedBadge(color: color, show: copied) }
                .contentShape(RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain)
        .help("Click to copy")
    }
}

/// A brief "copied" confirmation that covers a chip with the section colour and a
/// white checkmark — readable on any section (no colour-on-colour clash), and
/// quick. Rendered as an overlay so it never shifts layout.
private struct CopiedBadge: View {
    let color: Color
    let show: Bool

    var body: some View {
        RoundedRectangle(cornerRadius: 6, style: .continuous)
            .fill(color)
            .overlay(
                Image(systemName: "checkmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.white)
            )
            .opacity(show ? 1 : 0)
            .animation(.easeOut(duration: 0.05), value: show)
            .allowsHitTesting(false)
    }
}

/// A simple flow (wrapping) layout: lays subviews left-to-right, wrapping to the
/// next line when they don't fit the available width.
struct FlowLayout: Layout {
    var spacing: CGFloat = 6
    var lineSpacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .greatestFiniteMagnitude
        var rowWidth: CGFloat = 0
        var rowHeight: CGFloat = 0
        var totalHeight: CGFloat = 0
        var totalWidth: CGFloat = 0

        for sv in subviews {
            let size = sv.sizeThatFits(.unspecified)
            if rowWidth > 0, rowWidth + size.width > maxWidth {
                totalHeight += rowHeight + lineSpacing
                totalWidth = max(totalWidth, rowWidth - spacing)
                rowWidth = 0
                rowHeight = 0
            }
            rowWidth += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
        totalHeight += rowHeight
        totalWidth = max(totalWidth, rowWidth - spacing)
        // Report the width actually used (≤ the proposal), so the layout doesn't
        // greedily claim the whole line and squeeze trailing siblings (e.g. ⇄).
        let used = max(0, totalWidth)
        return CGSize(width: min(used, maxWidth), height: totalHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var rowHeight: CGFloat = 0

        for sv in subviews {
            let size = sv.sizeThatFits(.unspecified)
            // Small tolerance so sub-pixel rounding during a live zoom doesn't
            // bump a trailing chip onto a new line for a frame.
            if x > bounds.minX, x + size.width > bounds.maxX + 1 {
                x = bounds.minX
                y += rowHeight + lineSpacing
                rowHeight = 0
            }
            sv.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

// MARK: - Conjugation table

private struct ConjWidthKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

/// Renders the conjugation output: one block per tense. Blocks flow into several
/// equal columns when the card is wide enough, so a tall single column becomes a
/// compact grid (e.g. two tenses side by side). Each conjugated form is a
/// one-click copy chip — no pronouns, no language header — and a tense the
/// language doesn't have is shown as a plain note instead of a chip.
struct ConjugationView: View {
    let text: String
    var language: String?
    var fonts: CardFonts = CardFonts()
    var color: Color = .indigo
    var onCopy: (String) -> Void = { _ in }

    @State private var availableWidth: CGFloat = 0

    private struct Line: Identifiable {
        let id = UUID()
        let form: String       // the conjugated form (a copy chip)
        let isNote: Bool       // a note like "(not used in French)" → plain text
    }
    private struct Block: Identifiable {
        let id = UUID()
        let tense: String
        let lines: [Line]
    }

    var body: some View {
        let blocks = parse(text)
        VStack(alignment: .leading, spacing: 10) {
            if blocks.isEmpty {
                Text(text.isEmpty ? "—" : text)
                    .font(fonts.body).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                grid(blocks)
            }
        }
        .background(
            GeometryReader { proxy in
                Color.clear.preference(key: ConjWidthKey.self, value: proxy.size.width)
            }
        )
        .onPreferenceChange(ConjWidthKey.self) { availableWidth = $0 }
    }

    /// Lay the tense blocks out in as many equal columns as the width allows.
    @ViewBuilder
    private func grid(_ blocks: [Block]) -> some View {
        let minCol = 190 * fonts.scale
        let fit = availableWidth > 1 ? Int(availableWidth / minCol) : 1
        let columns = max(1, min(min(fit, 3), blocks.count))
        let rows = stride(from: 0, to: blocks.count, by: columns).map {
            Array(blocks[$0 ..< min($0 + columns, blocks.count)])
        }
        VStack(alignment: .leading, spacing: 14) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                HStack(alignment: .top, spacing: 18) {
                    ForEach(row) { block in
                        blockView(block).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    if row.count < columns {   // keep columns aligned on a short last row
                        ForEach(0 ..< (columns - row.count), id: \.self) { _ in
                            Color.clear.frame(maxWidth: .infinity)
                        }
                    }
                }
            }
        }
    }

    private func blockView(_ block: Block) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(block.tense).font(fonts.label).foregroundStyle(color)
            ForEach(block.lines) { line in
                if line.isNote {
                    Text(line.form)
                        .font(fonts.bodySmall).italic()
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    PhraseChip(text: line.form, color: color, fonts: fonts, onCopy: onCopy)
                }
            }
        }
    }

    // MARK: Parsing

    private func parse(_ text: String) -> [Block] {
        var blocks: [Block] = []
        var tense: String?
        var lines: [Line] = []
        func flush() {
            if let t = tense { blocks.append(Block(tense: t, lines: lines)) }
            tense = nil; lines = []
        }
        for raw in text.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }
            if line.uppercased().hasPrefix("TENSE:") || line.uppercased().hasPrefix("TENSE :") {
                flush()
                tense = String(line.drop(while: { $0 != ":" }).dropFirst()).trimmingCharacters(in: .whitespaces)
            } else if tense != nil {
                lines.append(makeLine(line))
            }
        }
        flush()
        return blocks
    }

    /// Turns a raw line into a form chip — or a plain note when the model reports a
    /// tense the language doesn't have ("(not used in …)"). Defensively strips a
    /// stray "pronoun: " prefix in case the model adds one despite the prompt.
    private func makeLine(_ line: String) -> Line {
        if line.hasPrefix("(") { return Line(form: line, isNote: true) }
        var form = line
        if let r = form.range(of: ":") {
            let head = String(form[..<r.lowerBound]).trimmingCharacters(in: .whitespaces)
            let tail = String(form[r.upperBound...]).trimmingCharacters(in: .whitespaces)
            // Only strip when the head looks like a bare pronoun (short, no spaces),
            // so a sentence that happens to contain a colon isn't truncated.
            if !head.isEmpty, !tail.isEmpty, head.count <= 14,
               !head.contains(where: { $0.isWhitespace }) {
                form = tail
            }
        }
        return Line(form: form, isNote: false)
    }
}

/// Moves the window when you drag the card's background.
///
/// The panel used to get this free from `isMovableByWindowBackground`, but that
/// also let AppKit hijack the resize grip's drag and throw the card across the
/// screen. Doing it ourselves costs one view and gives back exact control: only a
/// real drag moves the window, and only where nothing else handled the click.
private struct WindowDragSurface: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { DragNSView() }
    func updateNSView(_ nsView: NSView, context: Context) {}

    /// ON SUIT LA SOURIS NOUS-MÊMES (2026-09-12).
    ///
    /// `performDrag(with:)` confie le geste à AppKit, et AppKit garde le droit
    /// de refuser : sur un panneau `borderless` + `nonactivatingPanel`, il ne
    /// bouge rien si `isMovable` est retombé à `false`, si le panneau n'est pas
    /// vraiment key, ou si un verrou de position traîne encore. Trois portes
    /// fermées, aucune trace, et de l'extérieur une carte simplement collée.
    ///
    /// La poignée de redimensionnement, elle, n'a jamais eu ce problème : elle
    /// lit `NSEvent.mouseLocation` et pose la frame elle-même. On fait pareil.
    /// Le déplacement ne dépend plus d'aucune permission implicite, et chaque
    /// geste laisse UNE ligne dans le journal : où le clic a été reçu, l'état de
    /// la fenêtre, et de combien elle a réellement bougé.
    final class DragNSView: NSView {
        private var mouseStart = NSPoint.zero
        private var originStart = NSPoint.zero
        private var moved = false

        override var mouseDownCanMoveWindow: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func mouseDown(with event: NSEvent) {
            guard let window else { return }
            // Un verrou de position encore posé rendrait tout déplacement
            // silencieusement inopérant : `setFrameOrigin` est réécrit tant
            // qu'il est là. Un mouseDown ne peut pas arriver pendant un vrai
            // drag de poignée, donc s'il est là, il est orphelin.
            let panel = window as? FloatingPanel
            let hadLock = panel?.lockedTopLeft != nil
            if hadLock { panel?.lockedTopLeft = nil }
            if !window.isMovable { window.isMovable = true }

            mouseStart = NSEvent.mouseLocation
            originStart = window.frame.origin
            moved = false
            GrammatixLog.log("drag", String(
                format: "fond de carte — clic reçu @top-left(%.0f,%.0f)%@",
                window.frame.origin.x, window.frame.maxY,
                hadLock ? " · verrou orphelin libéré" : ""))
        }

        override func mouseDragged(with event: NSEvent) {
            guard let window else { return }
            let now = NSEvent.mouseLocation
            let dx = now.x - mouseStart.x
            let dy = now.y - mouseStart.y
            // Un seuil de deux points : un clic qui tremble reste un clic.
            if !moved, abs(dx) < 2, abs(dy) < 2 { return }
            moved = true
            window.setFrameOrigin(NSPoint(x: originStart.x + dx, y: originStart.y + dy))
        }

        override func mouseUp(with event: NSEvent) {
            guard let window else { return }
            guard moved else { return }
            GrammatixLog.log("drag", String(
                format: "fenêtre déplacée de (%+.0f,%+.0f) → top-left(%.0f,%.0f)",
                window.frame.origin.x - originStart.x,
                window.frame.origin.y - originStart.y,
                window.frame.origin.x, window.frame.maxY))
            moved = false
        }
    }
}

enum ResizePhase { case began, changed, ended, reset }

/// The bottom-right resize grip: an AppKit surface that resizes the WINDOW itself
/// (it never moves the window, unlike the card background). It reports the
/// cumulative drag in screen points — right/down positive — so the controller can
/// set the panel frame directly, which is smooth. Double-click resets to auto.
private struct WindowResizeSurface: NSViewRepresentable {
    var onResize: (ResizePhase, CGSize) -> Void

    func makeNSView(context: Context) -> HandleNSView {
        let v = HandleNSView(); v.onResize = onResize; return v
    }
    func updateNSView(_ nsView: HandleNSView, context: Context) { nsView.onResize = onResize }

    final class HandleNSView: NSView {
        var onResize: ((ResizePhase, CGSize) -> Void)?
        private var start = NSPoint.zero

        override var mouseDownCanMoveWindow: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        // Keep the normal arrow cursor (no crosshair) over the grip.

        override func mouseDown(with event: NSEvent) {
            if event.clickCount >= 2 { onResize?(.reset, .zero); return }
            start = NSEvent.mouseLocation
            onResize?(.began, .zero)
        }
        override func mouseDragged(with event: NSEvent) {
            let now = NSEvent.mouseLocation
            onResize?(.changed, CGSize(width: now.x - start.x, height: start.y - now.y))
        }
        override func mouseUp(with event: NSEvent) {
            let now = NSEvent.mouseLocation
            onResize?(.ended, CGSize(width: now.x - start.x, height: start.y - now.y))
        }
    }
}

// MARK: - Indicateur d'attente

/// L'INDICATEUR D'ATTENTE EST DESSINÉ, PAS EMPRUNTÉ À APPKIT (2026-09-11).
///
/// `ProgressView` enveloppe un `NSProgressIndicator`. Sur macOS 26, chaque
/// image de son animation republie une taille intrinsèque fractionnaire
/// (16,94 pt puis 16,99 puis 16,00…) et AppKit écrit alors une ligne
/// « has an maximum length … min <= max » sur la sortie d'erreur. Avec sept
/// sections qui chargent ensemble, cela fait des milliers de lignes par
/// seconde : le thread principal n'a plus le temps de suivre la souris, et la
/// fenêtre paraît collée. Un cadre fixe ne suffit pas, les contraintes
/// viennent de la vue AppKit elle-même.
///
/// On dessine donc le nôtre. Un arc de cercle qui tourne, en SwiftUI pur :
/// aucune vue AppKit, aucune contrainte, aucun avertissement, et une allure
/// plus calme que le rouet système.
struct CardSpinner: View {
    var size: CGFloat = 14
    var lineWidth: CGFloat = 1.6
    @State private var spinning = false

    var body: some View {
        Circle()
            .trim(from: 0, to: 0.72)
            .stroke(
                Color.secondary.opacity(0.55),
                style: StrokeStyle(lineWidth: lineWidth, lineCap: .round)
            )
            .rotationEffect(.degrees(spinning ? 360 : 0))
            .animation(
                .linear(duration: 0.9).repeatForever(autoreverses: false),
                value: spinning
            )
            .frame(width: size, height: size)
            .onAppear { spinning = true }
            .accessibilityHidden(true)
    }
}


/// Lit la `NSWindow` qui porte la carte. Cette vue ne reçoit aucun clic et n'en
/// a pas besoin : elle ne sert qu'à donner au geste SwiftUI la fenêtre à bouger.
private struct WindowReader: NSViewRepresentable {
    var onWindow: (NSWindow?) -> Void

    func makeNSView(context: Context) -> ReaderView { ReaderView(onWindow: onWindow) }
    func updateNSView(_ nsView: ReaderView, context: Context) { nsView.onWindow = onWindow }

    final class ReaderView: NSView {
        var onWindow: (NSWindow?) -> Void
        init(onWindow: @escaping (NSWindow?) -> Void) {
            self.onWindow = onWindow
            super.init(frame: .zero)
        }
        required init?(coder: NSCoder) { fatalError("init(coder:) non utilisé") }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            let w = window
            DispatchQueue.main.async { [onWindow] in onWindow(w) }
        }
    }
}
