//
//  FloatingPanelController.swift
//  Grammatix
//
//  Owns the single floating panel instance, positions it at the cursor, hosts
//  the SwiftUI ResultView, and dismisses it on outside-click or Escape.
//

import AppKit
import SwiftUI
import QuartzCore

@MainActor
final class FloatingPanelController {

    private var panel: FloatingPanel?
    private var outsideClickMonitor: Any?
    /// Observateurs du diagnostic [glass] (temporaires) — retirés au dismiss.
    private var glassDebugTokens: [NSObjectProtocol] = []
    private var viewModel: ResultViewModel?
    private var minPanelHeight: CGFloat = 480

    /// Transparent margin around the card (room for the close button to overlap).
    private let cardMargin: CGFloat = 16
    /// Adaptive width: starts at `baseCardWidth`, grows up to `maxCardWidth` when
    /// the content would otherwise make the card too tall.
    private var baseCardWidth: CGFloat = 400
    private var maxCardWidth: CGFloat = 700
    private var currentCardWidth: CGFloat = 400
    /// How narrow the card may be dragged. 300pt still fits a full sentence on two
    /// lines at normal font size; below that the correction starts breaking into
    /// ribbons and the card stops being readable.
    private let minCardWidth: CGFloat = 300
    /// La largeur d'usine. Sert de point de départ à la toute première carte
    /// et de cible au double-clic sur la poignée. Elle existe parce que
    /// `preferences.panelWidth` n'est plus un réglage : c'est la MÉMOIRE de la
    /// dernière carte (voir `rememberCardState`), donc « remettre à zéro » ne
    /// peut plus vouloir dire « revenir à panelWidth ».
    private let defaultCardWidth: CGFloat = 420
    /// La hauteur qu'une carte atteint en général une fois remplie. Sert
    /// UNIQUEMENT à réserver sa place à l'ouverture (voir `positionPanel`) :
    /// aucune carte n'est jamais forcée à cette taille.
    private static let expectedGrownHeight: CGFloat = 560
    /// The TALLEST shape the card is ever allowed to take: height ÷ width ≤ 1.5 —
    /// just past the playing-card proportion the auto-fit aims for (1.40), never a
    /// ribbon. Utilisé par l'ajustement AUTOMATIQUE seulement : la poignée, elle,
    /// va librement de `minCardWidth` à `maxCardWidth`, sans rail invisible.
    private static let maxCardRatio: CGFloat = 1.5
    /// The FLATTEST shape allowed: height ÷ width ≥ 1.0 — never flatter than a
    /// square. Past that point the text has stopped re-wrapping and every extra
    /// point of width is just empty glass to the right of short lines (the 14:06
    /// screenshot).
    private static let minCardRatio: CGFloat = 1.0
    // ── (Supprimé le 7 août.) Ici vivaient `widthRails()` et `zoomGain`.
    //
    // Les rails étaient les deux largeurs où la carte atteignait ses bornes de
    // forme ; passer l'un d'eux faisait basculer le geste du redimensionnement
    // vers le zoom, amplifié de 2,5. Ils se recalculaient à chaque appel depuis
    // le contenu du moment, si bien que la frontière entre les deux phases se
    // déplaçait pendant qu'on tirait dessus. C'est ce qui rendait le geste
    // irreproductible. La poignée ne fait plus qu'une chose, elle n'a plus
    // besoin de frontière.

    /// Set once the user has sized the card with the grip (phase 1 of the drag).
    /// The auto-widen then stands down for THIS card: a width the user chose must
    /// stay chosen, even though changing it moves the content height — which is
    /// exactly the condition the auto-widen reacts to. Reset on every new card.
    private var userChoseWidth = false
    /// Guard against a width ↔ height feedback loop. Reset once the size settles.
    private var autoWidthPasses = 0

    // ── DEUX VUES DANS UN SEUL PANNEAU, DONC DEUX TAILLES.
    //
    // Le panneau montre tantôt la CARTE (des sections empilées, hautes et
    // étroites), tantôt la CONVERSATION (des bulles et un champ de saisie, plus
    // larges et plus plates). Ces deux contenus n'ont pas la même forme, donc
    // pas la même bonne largeur.
    //
    // Jusqu'ici ils partageaient une seule largeur, un seul zoom et un seul
    // drapeau « l'utilisateur a choisi ». Redimensionner en conversation
    // écrasait donc la carte, et le retour arrière la retrouvait avec la
    // largeur de la conversation. Pire : l'ajustement automatique voyait alors
    // un rapport hauteur/largeur aberrant — 0,35 dans le journal du 7 août, là
    // où la forme visée est 1,40 — et rétrécissait la carte pour la ramener
    // dans ses bornes. D'où « elle revient plus petite qu'avant ».
    //
    // Une taille n'est pas une propriété du panneau, c'est une propriété de ce
    // qu'il affiche. Chaque vue garde donc la sienne, et passer de l'une à
    // l'autre la range et restaure celle d'en face, sans jamais la recalculer.
    private struct SizeProfile {
        var width: CGFloat
        var zoom: CGFloat
        var userChose: Bool
    }
    /// La taille laissée sur la carte pendant qu'on est en conversation.
    private var cardSizeProfile: SizeProfile?
    /// La taille laissée sur la conversation pendant qu'on est sur la carte.
    private var conversationSizeProfile: SizeProfile?
    // ── Drag diagnostics. Every frame change during a grip drag is recorded, so a
    // wobble can be read straight from the log instead of guessed at from a video.
    private var dragFrameChanges = 0
    private var dragHeightMin: CGFloat = .greatestFiniteMagnitude
    private var dragHeightMax: CGFloat = 0
    private var dragLastAppliedHeight: CGFloat = 0
    /// Largest single-frame height change applied during the drag. THIS is the
    /// wobble metric: total height travel is expected during a drag (the card
    /// reflows and scales), a big individual step is the bottom edge jumping.
    private var dragMaxHeightStep: CGFloat = 0
    /// ── THE RE-WRAP SHOCK ABSORBER.
    ///
    /// Mid-drag, the content height moves for two reasons. The GEOMETRIC part
    /// (zoom scaling) is smooth and tracked live by `applyPanelSize`'s estimate.
    /// The RE-WRAP part is not: a width change (phase 1) — or even a zoom change,
    /// because fonts and fixed-size elements don't scale perfectly linearly —
    /// re-wraps a line, and the measurement lands as a whole-line STEP, one
    /// runloop late, right under the grip. The 13:41 log shows those steps at
    /// 43…96pt even on a pure zoom drag.
    ///
    /// So a fresh mid-drag measurement is never applied as a jump: the difference
    /// between the old and new baseline (at the current zoom) is banked in this
    /// bias, the frame stays continuous, and the bias decays ~25% per mouse event
    /// — the bottom edge GLIDES to each new line count in ~150ms instead of
    /// teleporting. The release settles to the exact measured height.
    private var dragHeightBias: CGFloat = 0
    /// The shape the card aims for: height ÷ width. 1.40 is the portrait proportion
    /// that reads best for a stack of short sections. Raise it for a narrower,
    /// taller card; lower it for a squarer one. It is a TARGET, not a constraint:
    /// once the card hits `maxCardWidth` it simply grows downward.
    private static let targetAspectRatio: CGFloat = 1.40
    /// The card's NATURAL (unscaled) content height, and the zoom captured when a
    /// resize drag begins. The panel is always sized to natural × zoom.
    private var lastNaturalHeight: CGFloat = 480
    /// La DERNIÈRE mesure relayée par SwiftUI, arrondie. Sert uniquement à
    /// ignorer les remesures identiques (voir `resize(toContentHeight:)`) ;
    /// contrairement à `lastNaturalHeight`, ce n'est pas un plancher.
    private var lastRelayedHeight: CGFloat = -1
    /// The zoom at which `lastNaturalHeight` was measured — lets the panel track a
    /// live zoom drag proportionally (height ≈ linear in zoom) before the real
    /// re-measurement arrives, so there's no lag/clip mid-drag.
    private var lastMeasuredZoom: CGFloat = 1.0
    /// The card width a grip drag started from (the drag is relative to it).
    private var resizeStartWidth: CGFloat = 400
    /// Zoom au début du drag de poignée : le facteur d'étirement s'applique à
    /// partir de LUI, pas du zoom courant (sinon l'échelle s'emballe en cours
    /// de geste, chaque événement composant le précédent).
    private var resizeStartZoom: CGFloat = 1.0
    /// True only while a grip drag is in flight: the panel must then keep its
    /// top-left corner nailed down (see `applyPanelSize`).
    private var isGripDragging = false
    /// Where the card's TOP-LEFT corner was when the grip drag began, in screen
    /// points. Every frame computed during the drag is anchored to this, never to
    /// the panel's current frame — so nothing can make the card drift.
    private var gripAnchorTopLeft = NSPoint.zero
    /// The panel's `isMovableByWindowBackground`, restored when the drag ends.
    private var wasMovableByBackground = true
    /// Zoom bounds for the grip. The grip scales the WHOLE card — text, spacing
    /// and window together — so `maxZoom` is a readability ceiling, not a layout
    /// one; 1.8 gives real headroom for "the text is too small for me". A little
    /// room below 1.0 lets the card be tucked smaller without becoming unreadable.
    private let maxZoom: CGFloat = 1.8
    private let minZoom: CGFloat = 0.85

    /// Set by the container so closed cards are saved to History.
    var history: HistoryStore?
    var progress: ProgressStore?
    var memory: MemoryStore?
    var usage: UsageStore?
    var notices: ConnectionNoticeStore?
    /// Le carnet de notes des connexions (fiabilité, vitesse, incidents) —
    /// alimenté à chaque appel, lu par le Profil pour élire la meilleure API.
    var apiStats: ApiStatsStore?

    /// The translation conversation currently open in the panel, if any. While it
    /// is set, the global trigger feeds the selection into it (as a new incoming
    /// message) instead of opening a fresh card. Cleared on Back / panel close.
    weak var activeConversation: ConversationModel?
    var isConversationActive: Bool { activeConversation != nil }

    /// Range la taille de la vue qu'on quitte et restaure celle qu'on retrouve.
    /// C'est le seul endroit où la bascule a lieu : la conversation s'ouvre et se
    /// ferme par ce chemin, y compris via le bouton « Back ».
    private func conversationDidChange(to model: ConversationModel?) {
        let wasActive = activeConversation != nil
        let isActive = model != nil
        activeConversation = model
        // `onConversationChange` est aussi appelé pour de simples changements de
        // modèle. Seule une VRAIE bascule doit déplacer les tailles.
        guard wasActive != isActive else { return }

        if isActive {
            cardSizeProfile = captureSizeProfile()
            if let saved = conversationSizeProfile {
                applySizeProfile(saved)
            } else {
                // Première conversation de cette carte : on la laisse trouver sa
                // propre forme, au lieu d'hériter d'une largeur pensée pour des
                // sections empilées.
                applySizeProfile(SizeProfile(width: baseCardWidth,
                                             zoom: viewModel?.zoom ?? 1,
                                             userChose: false))
            }
            GrammatixLog.log("resize", "conversation opened — card size parked at \(Int(cardSizeProfile?.width ?? 0))pt")
        } else {
            conversationSizeProfile = captureSizeProfile()
            if let saved = cardSizeProfile { applySizeProfile(saved) }
            GrammatixLog.log("resize", "back to the card — restored \(Int(currentCardWidth))pt, zoom \(String(format: "%.2f", viewModel?.zoom ?? 1))")
        }
    }

    private func captureSizeProfile() -> SizeProfile {
        SizeProfile(width: currentCardWidth,
                    zoom: viewModel?.zoom ?? 1,
                    userChose: userChoseWidth)
    }

    /// Repose une taille telle quelle. Aucun recalcul de forme ici : c'est une
    /// restauration, pas un ajustement. La mesure de hauteur qui suivra fera le
    /// reste, et `autoWidthPasses` repart à zéro pour qu'elle en ait le droit.
    private func applySizeProfile(_ profile: SizeProfile) {
        currentCardWidth = profile.width
        userChoseWidth = profile.userChose
        autoWidthPasses = 0
        // Le plancher de hauteur appartenait à la vue qu'on quitte. La
        // conversation et la carte n'ont ni la même forme ni le même contenu :
        // garder l'un pour l'autre rouvrirait un rectangle à moitié vide.
        lastNaturalHeight = minPanelHeight
        lastRelayedHeight = -1
        viewModel?.cardWidth = profile.width
        viewModel?.zoom = profile.zoom
        guard let panel else { return }
        let screen = (panel.screen ?? NSScreen.main)?.visibleFrame ?? .zero
        // GARDER LA HAUTEUR ACTUELLE DE LA FENÊTRE, surtout ne pas l'estimer.
        //
        // Le plancher vient d'être remis à 90 pt : estimer la hauteur d'ici
        // écrasait la fenêtre en un ruban de 90 pt AVANT que la nouvelle vue
        // ait pu se mesurer. Journal du 8 août, 09:52, à l'ouverture de la
        // conversation : « place [profile-restore] 635×654 → 760×90 » — la
        // carte entière aplatie d'un coup. La vraie hauteur arrive avec la
        // première mesure de contenu, animée, quelques centièmes plus tard.
        applyPanelSize(on: panel, screen: screen, reason: "profile-restore",
                       animated: true, keepHeight: true)
    }

    /// Feed an externally-captured selection into the open conversation.
    func feedConversation(_ text: String) {
        activeConversation?.addIncoming(text)
        guard let panel else { return }
        panel.orderFrontRegardless()   // keep the conversation visible on top
        // LE MENU CONTEXTUEL DE L'AUTRE APP DOIT SE FERMER ICI AUSSI (2026-08-08).
        //
        // Le déclencheur est un clic droit maintenu : dans la plupart des apps,
        // ce clic ouvre AUSSI le menu contextuel du système. À l'ouverture
        // d'une CARTE il se referme à 0,3 s : le panneau tout neuf, présenté à
        // l'instant, obtient le statut key (`makeKey` de present()) et la
        // session de menu d'en face s'interrompt.
        //
        // Pour la CONVERSATION, ce chemin est mort. Preuve au journal du
        // 8 août, 10:16:48 : `isKeyWindow=false` avant, `makeKey()` appelé,
        // toujours false après, aucun didBecomeKey — le window server REFUSE
        // le transfert tant que le menu d'en face tient la souris (bouton
        // droit encore enfoncé) et que le panneau n'est pas une fenêtre
        // fraîchement présentée. On ne peut pas prendre le focus au menu.
        //
        // Alors on ferme le menu LUI-MÊME, comme l'utilisateur le ferait :
        // Échap, envoyé au processus de l'app d'en face par le même canal
        // CGEvent que la capture ⌘C. Menu ouvert → il se referme sur-le-champ,
        // bouton enfoncé ou pas. Pas de menu → un Échap isolé est bénin.
        closeFrontmostContextMenu()
        // Et SEULEMENT ENSUITE, reprendre le statut key pour rendre le champ
        // de saisie de la conversation directement utilisable : une fois la
        // session de menu terminée, le transfert n'est plus bloqué. Le petit
        // délai laisse l'Échap traverser la file d'événements d'en face.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak panel] in
            panel?.reclaimKey()
        }
    }

    /// Referme le menu contextuel ouvert par le clic droit maintenu dans
    /// l'app cible, en lui envoyant Échap (touche virtuelle 53) directement
    /// dans son processus. Voir le commentaire de `feedConversation` : c'est
    /// le seul levier qui marche pendant que le bouton droit est encore
    /// enfoncé, le window server refusant tout transfert de statut key à un
    /// panneau déjà visible tant que la session de menu tient la souris.
    private func closeFrontmostContextMenu() {
        guard let front = NSWorkspace.shared.frontmostApplication,
              front.bundleIdentifier != Bundle.main.bundleIdentifier else {
            GrammatixLog.trigger("menu-close — no target app in front, skipped")
            return
        }
        let pid = front.processIdentifier
        let source = CGEventSource(stateID: .hidSystemState)
        let escDown = CGEvent(keyboardEventSource: source, virtualKey: 53, keyDown: true)
        let escUp = CGEvent(keyboardEventSource: source, virtualKey: 53, keyDown: false)
        escDown?.postToPid(pid)
        escUp?.postToPid(pid)
        GrammatixLog.trigger("menu-close — Escape sent to \(front.localizedName ?? "app") (pid \(pid)) to dismiss its context menu")
    }

    /// The user's priority languages at present-time (used to tag History entries).
    private var currentPriorityLanguages: [String] = []

    /// The last trigger's context, kept so the panel can re-present itself on the
    /// SAME selection when the user switches cards from the card header.
    private var lastSelectedText: String?
    private var lastScreenPoint: NSPoint = .zero
    private var lastRouter: LLMRouter?
    private var lastPreferences: Preferences?
    private var lastOnReplace: ((String) -> Void)?

    /// When re-presenting (card switch), the new panel keeps THIS top-left corner
    /// instead of re-anchoring at the trigger point — the header stays put and
    /// the card resizes downward from it.
    private var pinnedTopLeft: NSPoint?

    /// Switch to another card TEMPORARILY (this panel only) and re-run on the
    /// same selection. The DEFAULT card (preferences.activeCardID, set from the
    /// menu bar / Cards tab) is untouched: the next trigger opens it again.
    private func switchCard(to id: UUID) {
        guard let preferences = lastPreferences, let router = lastRouter,
              let text = lastSelectedText, let onReplace = lastOnReplace,
              let card = preferences.cards.first(where: { $0.id == id }) else { return }
        GrammatixLog.trigger("card switched from the panel → \"\(card.name)\" (temporary, same selection)")
        // Pin the current panel's top-left so the switcher doesn't jump.
        pinnedTopLeft = panel.map { NSPoint(x: $0.frame.minX, y: $0.frame.maxY) }
        present(selectedText: text, at: lastScreenPoint, router: router,
                preferences: preferences, onReplace: onReplace, card: card)
    }

    /// `card` overrides the card shown by THIS panel only (panel-header switch);
    /// nil = the user's default card. A fresh trigger always passes nil.
    /// Reopen-and-regenerate, driven from History. The card is presented with its
    /// saved content first (so it appears instantly and keeps its size), then asked
    /// for a genuinely new answer: the session cache for that selection is dropped
    /// and every section is generated again.
    func refreshShownCard(sectionIndex: Int? = nil) {
        guard let vm = viewModel else { return }
        if let sectionIndex { vm.refreshWidget(at: sectionIndex) } else { vm.refresh() }
    }

    func present(
        selectedText: String,
        at screenPoint: NSPoint,
        router: LLMRouter,
        preferences: Preferences,
        onReplace: @escaping (String) -> Void,
        card: Card? = nil,
        widgetsOverride: [WidgetSpec]? = nil,
        seededOutputs: [UUID: String]? = nil,
        seededConversations: [String: [ConversationMessage]] = [:]
    ) {
        dismiss()

        lastSelectedText = selectedText
        lastScreenPoint = screenPoint
        lastRouter = router
        lastPreferences = preferences
        lastOnReplace = onReplace

        let shownCard = card ?? preferences.activeCard

        // Reopened from History passes ready-made widgets + their cached content;
        // a fresh trigger expands the active card's widgets and runs the LLM.
        let widgets = widgetsOverride ?? shownCard.expandedWidgets(
            sourceText: selectedText, priorityLanguages: preferences.priorityLanguages)

        let vm = ResultViewModel(
            sourceText: selectedText,
            router: router,
            widgets: widgets,
            priorityLanguages: preferences.priorityLanguages,
            appLanguage: preferences.appLanguage,
            immersion: preferences.lessonsInTargetLanguage,
            memoryProvider: { [weak memory] language, tasks in
                memory?.promptBlock(language: language, tasks: tasks) ?? ""
            },
            onUsage: { [weak usage] profileID, tokens in
                usage?.record(profileID: profileID, estimatedTokens: tokens)
            },
            onConnectionFailure: { [weak notices] name, message in
                notices?.record(connection: name, message: message)
            },
            onAllConnectionsFailed: { [weak notices] message in
                notices?.recordAllFailed(message: message)
            },
            onMalformedResponse: { [weak notices] name, sections in
                notices?.recordMalformed(connection: name, sections: sections)
            },
            onApiStats: { [weak apiStats] profileID, event in
                apiStats?.record(profileID: profileID, event: event)
            },
            seededOutputs: seededOutputs
        )
        self.viewModel = vm
        self.currentPriorityLanguages = preferences.priorityLanguages

        // Reopened from History: restore this card's saved conversations, materialised
        // per language the first time each chat is opened (0 API calls).
        vm.seededConversations = seededConversations

        // (Le bouton « Enregistrer ce mot » et toute la chaîne `onSaveVocab`
        //  ont été retirés du code le 2026-08-07 — vestige du deck Practice V1.)

        // Restore the last zoom set with the resize grip, so a resized card stays
        // resized for the next card and across app restarts.
        vm.zoom = min(max(CGFloat(preferences.cardZoom), minZoom), maxZoom)
        lastMeasuredZoom = vm.zoom

        // La largeur de base est la MÉMOIRE de la dernière carte (voir
        // `rememberCardState`) ; le plafond reste calculé depuis l'écran.
        let margin = cardMargin
        let baseWidth = CGFloat(preferences.panelWidth)
        let screenForWidth = (NSScreen.screens.first { $0.frame.contains(screenPoint) } ?? NSScreen.main)?.visibleFrame ?? .zero
        self.baseCardWidth = baseWidth
        // A FIXED ceiling, not one derived from the saved width. Deriving it meant
        // that narrowing the card to 300pt saved 300pt, which made the next
        // session's maximum 510pt, then 380pt… the range collapsed a little more
        // every time the user made the card smaller.
        self.maxCardWidth = max(baseWidth, min(760, screenForWidth.width * 0.55))
        // LA CARTE S'OUVRE DANS L'ÉTAT OÙ LA PRÉCÉDENTE A ÉTÉ LAISSÉE
        // (2026-08-08, demande explicite : « je veux que la carte d'après qui
        // se regénère se regénère exactement dans l'état dans laquelle j'ai
        // laissé la précédente »).
        //
        // `panelWidth` n'est plus un réglage figé : chaque fermeture de carte
        // y range la largeur finale (voir `rememberCardState`, appelé par
        // `dismiss()` — donc aussi bien à la fermeture qu'au moment où une
        // nouvelle carte remplace l'ancienne), et `cardZoom` retient le zoom
        // de la poignée. La nouvelle carte naît donc avec la même largeur et
        // le même zoom que la précédente, et ne grandit plus qu'en hauteur,
        // au fil du contenu. Le « départ compact » essayé le matin même est
        // remplacé par cette mémoire : la largeur d'ouverture EST celle qu'on
        // a laissée, il n'y a plus de croissance horizontale à rejouer.
        self.currentCardWidth = min(max(baseWidth, minCardWidth), maxCardWidth)
        vm.cardWidth = currentCardWidth
        // La largeur mémorisée est traitée comme une largeur CHOISIE :
        // l'ajustement automatique ne la recalcule pas, il la maintient
        // seulement dans les bornes de forme (jamais un ruban, jamais du
        // verre vide à droite — voir le mode « clamp-to-shape » du smart
        // sizing). Sans cela, l'auto-fit ramènerait chaque carte à sa largeur
        // « idéale » de contenu et la mémoire ne servirait à rien.
        self.userChoseWidth = true
        self.autoWidthPasses = 0
        // Une nouvelle carte repart sans mémoire de forme : les profils de la
        // carte précédente décrivaient un autre contenu.
        self.cardSizeProfile = nil
        self.conversationSizeProfile = nil
        // ET SANS CONVERSATION ACTIVE. Le `onDisappear` de l'ancienne
        // ConversationView peut arriver APRÈS ce present() : sans cette remise à
        // zéro, `conversationDidChange(nil)` verrait encore une bascule réelle
        // et capturerait la taille de la NOUVELLE carte dans
        // `conversationSizeProfile` (première conversation ouverte à la
        // mauvaise largeur). Remis à nil, l'appel tardif devient un no-op.
        self.activeConversation = nil
        // ET SANS MÉMOIRE DE HAUTEUR NON PLUS.
        //
        // `lastNaturalHeight` sert de plancher (la carte ne rétrécit pas en
        // cours de route). Le laisser survivre d'une carte à l'autre faisait
        // s'ouvrir la suivante à la hauteur de la précédente : un grand
        // rectangle vide, dont on ne voyait ni le titre ni le bouton de
        // fermeture parce qu'il n'y avait encore rien dedans. C'est la carte
        // « moche » du 7 août à midi. Chaque carte recommence à zéro.
        self.lastNaturalHeight = minPanelHeight
        self.lastRelayedHeight = -1
        self.lastMeasuredZoom = vm.zoom
        // The initial panel starts at the remembered width × zoom (no resize flash):
        // the window is born exactly in the footprint the previous card left.
        let panelWidth = currentCardWidth * vm.zoom + margin * 2
        // The card auto-sizes to its content; this is just a small floor used
        // before the first content-height measurement arrives.
        let minHeight: CGFloat = 90
        self.minPanelHeight = minHeight

        // Look & behaviour are now PER CARD.
        let look = shownCard.appearance
        let dismissOutside = look.dismissOnOutsideClick

        let pickerLanguages = preferences.priorityLanguages.isEmpty
            ? ["English", "French", "Spanish"]
            : preferences.priorityLanguages

        let root = ResultView(
            viewModel: vm,
            cardMargin: margin,
            showClose: !dismissOutside,
            closeOnLeft: look.closeButtonOnLeft,
            onWindowResize: { [weak self] phase, delta in
                self?.handleWindowResize(phase: phase, delta: delta)
            },
            pickerLanguages: pickerLanguages,
            cardName: shownCard.name,
            availableCards: preferences.cards.map { (id: $0.id, name: $0.name) },
            onSwitchCard: { [weak self] in self?.switchCard(to: $0) },
            onPreferredHeight: { [weak self] height in
                // Defer to the next runloop tick: resizing the panel mid-layout
                // (this fires during SwiftUI's layout pass) causes reentrant layout.
                DispatchQueue.main.async { self?.resize(toContentHeight: height) }
            },
            onReplace: onReplace,
            onClose: { [weak self] in self?.dismiss() },
            // Reopened-from-History cards (seeded) always stay open; live cards
            // follow the user's "close after replacing" preference.
            replaceClosesCard: seededOutputs == nil ? look.closeAfterReplace : false,
            myLanguage: preferences.appLanguage,
            // Conversation mode: the app never activates, so the web chat stays
            // frontmost — but our panel IS key (its text field), so the ⌘C must
            // be posted straight to the frontmost app's pid, not session-wide.
            onCaptureSelection: {
                let front = NSWorkspace.shared.frontmostApplication
                return TextCaptureService()
                    .captureSelectedText(targetPid: front?.processIdentifier)
            },
            // Track the open conversation so the global trigger can feed
            // selections into it instead of opening a new card.
            onConversationChange: { [weak self] model in self?.conversationDidChange(to: model) },
            showColors: look.showColors,
            appLanguage: preferences.appLanguage,
            liquidGlass: look.liquidGlass,
            glassTintShade: look.backgroundShade,
            glassTintOpacity: look.backgroundOpacity
        )

        let panel = FloatingPanel(contentRect: NSRect(x: 0, y: 0, width: panelWidth, height: minHeight))
        // Échap passe par le MÊME chemin de fermeture que tout le reste :
        // dismiss() enregistre l'historique, annule le stream, retire le
        // moniteur de clics et libère panel + view-model.
        panel.onEscape = { [weak self] in self?.dismiss() }
        // La marge transparente autour de la carte est la zone de préhension :
        // c'est là, et seulement là, que le panneau se déplace lui-même.
        panel.grabMargin = margin
        // Filet contre le verrou de poignée orphelin : si le mouseUp d'un drag
        // de redimensionnement se perd (clic hors de l'app en plein geste), le
        // prochain clic dans la carte libère le verrou et rend la fenêtre
        // déplaçable — avant, elle restait figée jusqu'à sa fermeture.
        panel.onStaleDragLock = { [weak self] in self?.releaseStaleGripLock() }
        // The card is always one of three dark shades, so keep it in the dark
        // appearance (light text) regardless of the system's light/dark mode.
        panel.appearance = NSAppearance(named: .darkAqua)

        // Glass blur — a system NSVisualEffectView masked to the rounded card
        // shape, so the blur is CLIPPED to the card (no halo around it). The
        // "blur" setting picks the material; "opacity" drives the tint on top.
        let glass = NSVisualEffectView()
        glass.material = Self.material(forBlur: look.backgroundBlur)
        glass.blendingMode = .behindWindow
        glass.state = .active
        glass.maskImage = Self.roundedMaskImage(radius: 18)
        glass.translatesAutoresizingMaskIntoConstraints = false

        // Tint (solidity + shade) — FRÈRE du flou, pas son enfant, pour pouvoir
        // vivre sans lui en mode Liquid Glass (voir ci-dessous).
        let tint = GlassBackdropView()
        tint.cornerRadius = 18
        tint.tintOpacity = CGFloat(look.backgroundOpacity)
        tint.shade = CGFloat(look.backgroundShade)
        tint.translatesAutoresizingMaskIntoConstraints = false

        // MODE « LIQUID GLASS » : le VRAI matériau système, via .glassEffect
        // dans la vue SwiftUI (avec la teinte/opacité de l'utilisateur). Le
        // flou AppKit ET la teinte AppKit sont cachés : le verre système porte
        // les deux. Sa tendance à givrer quand la fenêtre perd le focus est
        // neutralisée à la SOURCE : FloatingPanel avale resignKey(), la fenêtre
        // ne quitte jamais l'apparence key que le matériau observe (mécanisme
        // prouvé par la sonde [glass] du 8 août : chaque givrage coïncidait
        // avec un didResignKey, et rien d'autre).
        if look.liquidGlass {
            glass.isHidden = true
            tint.isHidden = true
        }

        // Hosting sits ON TOP of the glass (sibling) so the close button can
        // overlap the rounded edge without being clipped.
        // THE HOSTING VIEW MUST NOT DECIDE THE WINDOW'S SIZE.
        //
        // Pinned on four sides with Auto Layout, an NSHostingView pushes its SwiftUI
        // intrinsic size up through the content view and into the window frame. So
        // every time the text re-flowed, AppKit quietly resized the panel back to
        // SwiftUI's ideal height — against the size the resize grip had just set.
        // Straight from the 2026-08-02 log, seven milliseconds apart:
        //
        //     #61 … → 706×776 (Δh +152) · measured 776     ← we set 776
        //     #62 707×624 → 707×624                        ← it is 624 again
        //
        // The panel is sized deliberately by `applyPanelSize` from a measured
        // content height; the hosting view's job is to FILL that frame, not to
        // dictate it. Autoresizing does exactly that and takes it out of Auto Layout
        // entirely, so there is no second opinion on the window's height.
        // LA CARTE NE CHANGE JAMAIS D'ÉTAT VISUEL (2026-08-08, demande
        // explicite). Quand l'app se désactive (clic dans une autre fenêtre),
        // SwiftUI passe `controlActiveState` à `.inactive` et le matériau
        // Liquid Glass `.clear` troque sa réfraction vive contre un voile
        // givré : la carte n'était plus la même que sous la main. On épingle
        // l'état ACTIF dans l'environnement du sous-arbre : le verre, les
        // boutons et les teintes gardent leur rendu actif, fenêtre key ou pas.
        let hosting = NSHostingView(rootView: root.environment(\.controlActiveState, .active))
        hosting.translatesAutoresizingMaskIntoConstraints = true
        hosting.autoresizingMask = [.width, .height]

        // ── DIAGNOSTIC VERRE (2026-08-08, temporaire) ────────────────────────
        // La carte change encore d'apparence au clic hors de l'app malgré
        // l'épinglage ci-dessus. Ces observateurs datent chaque événement
        // candidat dans le journal, catégorie [glass] : le premier qui coïncide
        // avec le changement visuel est le coupable.
        let nc = NotificationCenter.default
        glassDebugTokens.forEach { nc.removeObserver($0) }
        glassDebugTokens = [
            nc.addObserver(forName: NSWindow.didBecomeKeyNotification, object: panel, queue: .main) { _ in
                GrammatixLog.log("glass", "panel didBecomeKey")
            },
            nc.addObserver(forName: NSWindow.didResignKeyNotification, object: panel, queue: .main) { _ in
                GrammatixLog.log("glass", "panel didResignKey")
            },
            nc.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: panel, queue: .main) { note in
                let visible = (note.object as? NSWindow)?.occlusionState.contains(.visible) ?? false
                GrammatixLog.log("glass", "panel occlusion changed — visible=\(visible)")
            },
            nc.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in
                GrammatixLog.log("glass", "app didBecomeActive")
            },
            nc.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { _ in
                GrammatixLog.log("glass", "app didResignActive")
            },
        ]

        let container = NSView()
        container.addSubview(glass)
        // La teinte est un FRÈRE du flou (au-dessus de lui, sous le contenu) :
        // en mode Liquid Glass, le flou est caché et la teinte reste — un enfant
        // aurait disparu avec son parent.
        container.addSubview(tint)
        container.addSubview(hosting)
        NSLayoutConstraint.activate([
            // Glass is inset by the margin; the hosting view fills the whole panel
            // so the close button can render in the margin (outside the glass).
            glass.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: margin),
            glass.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -margin),
            glass.topAnchor.constraint(equalTo: container.topAnchor, constant: margin),
            glass.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -margin),
            // Les ancres d'une vue cachée restent valides : la teinte épouse
            // toujours le cadre du verre, visible ou non.
            tint.leadingAnchor.constraint(equalTo: glass.leadingAnchor),
            tint.trailingAnchor.constraint(equalTo: glass.trailingAnchor),
            tint.topAnchor.constraint(equalTo: glass.topAnchor),
            tint.bottomAnchor.constraint(equalTo: glass.bottomAnchor),
        ])
        hosting.frame = container.bounds

        panel.contentView = container
        self.panel = panel

        if let pin = pinnedTopLeft {
            // Card switch: keep the previous panel's TOP-LEFT corner (the header
            // stays under the cursor); the height grows downward from there.
            pinnedTopLeft = nil
            var origin = NSPoint(x: pin.x, y: pin.y - panel.frame.height)
            if let screen = NSScreen.screens.first(where: { $0.frame.contains(pin) }) ?? NSScreen.main {
                let visible = screen.visibleFrame
                origin.x = min(max(origin.x, visible.minX + 8), visible.maxX - panel.frame.width - 8)
                origin.y = min(origin.y, visible.maxY - 8 - panel.frame.height)
            }
            panel.setFrameOrigin(origin)
        } else {
            positionPanel(panel, near: screenPoint)
        }
        panel.orderFrontRegardless()
        panel.makeKey()
        panel.invalidateShadow()

        if dismissOutside { installOutsideClickMonitor() }
        vm.run()
    }

    func dismiss() {
        rememberCardState()
        recordHistory()
        viewModel?.cancel()
        viewModel = nil
        // Défense : si le `onDisappear` de la ConversationView ne se déclenche
        // pas au teardown du NSHostingView, `isConversationActive` resterait
        // vrai et le prochain déclencheur enverrait la sélection dans une
        // conversation invisible (trigger apparemment mort).
        activeConversation = nil
        if let monitor = outsideClickMonitor {
            NSEvent.removeMonitor(monitor)
            outsideClickMonitor = nil
        }
        glassDebugTokens.forEach { NotificationCenter.default.removeObserver($0) }
        glassDebugTokens = []
        panel?.orderOut(nil)
        panel = nil
    }

    /// MÉMOIRE DE FORME ENTRE LES CARTES (2026-08-08).
    ///
    /// Appelé en tête de `dismiss()`, donc sur LES DEUX chemins qui terminent
    /// une carte : la fermeture (Échap, clic extérieur, bouton) ET le
    /// remplacement par une nouvelle carte (`present()` commence par
    /// `dismiss()`). La largeur finale et le zoom sont rangés dans les
    /// préférences, et `present()` en fait l'état d'ouverture de la carte
    /// suivante — y compris après un redémarrage de l'app.
    ///
    /// Si une conversation est ouverte au moment de la fermeture, la taille
    /// courante est LA SIENNE (bulles larges et plates) : on reprend alors le
    /// profil de la carte rangé à la bascule, jamais la taille de la
    /// conversation.
    private func rememberCardState() {
        guard let vm = viewModel, let prefs = lastPreferences else { return }
        let width = isConversationActive
            ? (cardSizeProfile?.width ?? currentCardWidth)
            : currentCardWidth
        let zoom = isConversationActive
            ? (cardSizeProfile?.zoom ?? vm.zoom)
            : vm.zoom
        prefs.panelWidth = Double(min(max(width, minCardWidth), maxCardWidth))
        prefs.cardZoom = Double(min(max(zoom, minZoom), maxZoom))
        GrammatixLog.log("resize", "card state remembered — \(Int(width))pt logical · zoom \(String(format: "%.2f", zoom))× (la prochaine carte s'ouvrira dans cet état)")
    }

    /// Save whatever the (closing) card generated to History.
    private func recordHistory() {
        guard let vm = viewModel, let history else { return }
        var sections: [HistorySection] = []
        for widget in vm.widgets {
            let output = vm.states[widget.id]?.output ?? ""
            if !output.isEmpty {
                sections.append(HistorySection(
                    title: widget.title,
                    content: output,
                    taskRaw: widget.task.rawValue,
                    language: widget.language,
                    colorHex: widget.colorHex
                ))
            }
        }
        // Tag the entry with the detected language (from the CORRECTED word when
        // available — reliable — else the raw selection), for the History filter.
        let correctionOutput = vm.widgets.first { $0.task == .correct }
            .flatMap { vm.states[$0.id]?.output }
        let basis = (correctionOutput?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
            ? correctionOutput! : vm.sourceText
        let trimmed = basis.trimmingCharacters(in: .whitespacesAndNewlines)
        let lang: String?
        if trimmed.isEmpty {
            lang = nil
        } else if trimmed.contains(where: { $0.isWhitespace }) {
            lang = CombinedPromptBuilder.detectLanguageName(basis, priority: currentPriorityLanguages)
        } else {
            lang = CombinedPromptBuilder.sourceLanguageUpfront(forWord: trimmed,
                                                               priority: currentPriorityLanguages)
        }
        history.record(sourceText: vm.sourceText, sections: sections, sourceLanguage: lang,
                       conversations: vm.conversationMessagesForSaving())

        // LA PROGRESSION SE COMPTE ICI, ET NULLE PART AILLEURS.
        //
        // Au moment où la carte se ferme, tout est connu et définitif : les
        // sections ont fini d'arriver, la langue est déterminée, la conversation
        // est close. Compter plus tôt ferait grimper les chiffres pendant que la
        // réponse arrive encore ; compter à plusieurs endroits ferait compter
        // deux fois. Un seul point, une seule fois par carte.
        let chatCount = vm.conversationMessagesForSaving().values.reduce(0) { $0 + $1.count }
        let translationCount = sections.filter { $0.task == .translate }.count
        let rulesSections = sections.filter { $0.task == .rules }
        let mistakeCount = rulesSections.reduce(0) { $0 + ProgressStore.mistakeCount(inRules: $1.content) }
        // Une carte est « vérifiée » quand une section Correction ou Règles a
        // réellement produit un résultat : c'est le dénominateur du « % de
        // textes sans faute » du Profil. Une carte de pure traduction n'y
        // entre pas — elle ne prouve rien sur la qualité du texte de départ.
        let checked = sections.contains { $0.task == .correct || $0.task == .rules }
        // Et le DÉTAIL des fautes : chaque bloc de la section Règles est
        // classé sur le vocabulaire fermé d'`ErrorCategory`, ce qui nourrit le
        // top des fautes récurrentes par langue.
        let categories = rulesSections.flatMap { ProgressStore.errorCategories(inRules: $0.content) }
        progress?.recordCard(language: lang,
                             mistakes: mistakeCount,
                             translations: translationCount,
                             chatMessages: chatCount,
                             checked: checked,
                             errorCategories: categories,
                             words: ProgressStore.wordCount(vm.sourceText))
    }

    // (Le comptage des fautes et l'extraction des catégories vivent désormais
    //  dans `ProgressStore` — mistakeCount(inRules:) / errorCategories(inRules:)
    //  — parce que la reconstruction depuis l'Historique et la tendance du
    //  Profil en ont besoin aussi. Une seule définition, trois usages.)

    // LA V2 N'APPREND PLUS.
    //
    // Ici vivaient l'extraction des fautes, le classement par clé de règle, le
    // rattrapage des noms inventés par le modèle et l'enregistrement dans le
    // cerveau : environ cent trente lignes. La carte s'affiche, s'enregistre dans
    // l'historique, et c'est tout. Ce que la correction produit ne sert plus qu'à
    // être lu, copié ou collé.

    // MARK: Positioning

    /// LA CARTE EST POSÉE À L'ENDROIT OÙ ELLE FINIRA, PAS À CELUI OÙ ELLE NAÎT.
    ///
    /// Le panneau s'ouvre avec une hauteur provisoire de 90 points, puis grandit
    /// vers le bas à mesure que les sections arrivent. Tant qu'il y a de la
    /// place sous le curseur, tout va bien : le haut ne bouge pas.
    ///
    /// Mais quand on déclenche près du bas de l'écran, le bas de la carte finit
    /// par passer sous le bord, et le rattrapage la remonte — un peu à chaque
    /// agrandissement. Journal du 7 août, une seule carte :
    ///
    ///     top-left(912,439) → 488 → 509 → 521 → 529 → 541 → 559
    ///
    /// Six remontées de vingt points. Vue de l'écran, la carte monte par
    /// à-coups pendant qu'elle se remplit. C'est le dernier saut vertical, et
    /// il n'a rien à voir avec la mesure du contenu.
    ///
    /// On réserve donc sa place tout de suite. Si la hauteur ATTENDUE ne tient
    /// pas sous le curseur, le haut est posé d'emblée là où il devra être pour
    /// que la carte entière tienne. Elle grandit ensuite vers le bas sans avoir
    /// jamais à remonter.
    private func positionPanel(_ panel: NSPanel, near point: NSPoint) {
        let size = panel.frame.size
        var origin = NSPoint(x: point.x + 8, y: point.y - size.height - 8)

        if let screen = NSScreen.screens.first(where: { $0.frame.contains(point) }) ?? NSScreen.main {
            let visible = screen.visibleFrame
            origin.x = min(max(origin.x, visible.minX + 8), visible.maxX - size.width - 8)

            // Le haut voulu : juste sous le curseur.
            var topY = point.y - 8
            // La hauteur qu'on s'attend à atteindre. Les cartes mesurées le
            // 7 août font 480 à 570 points ; 560 couvre le cas courant sans
            // écarter la carte du curseur pour rien quand la place est là.
            let expected = max(size.height, Self.expectedGrownHeight)
            if topY - expected < visible.minY + 8 {
                topY = min(visible.maxY - 8, visible.minY + 8 + expected)
            }
            origin.y = topY - size.height
            // Garde-fou final, pour la hauteur PROVISOIRE d'aujourd'hui.
            origin.y = min(max(origin.y, visible.minY + 8), visible.maxY - size.height - 8)
        }
        panel.setFrameOrigin(origin)
    }

    // MARK: Auto-resize to fit content

    /// Grows (or shrinks) the panel to fit its content. When the content would
    /// make the card too tall, it first WIDENS the card (up to a cap) so the
    /// height stays in reasonable proportions — automatically.
    private func resize(toContentHeight measuredHeight: CGFloat) {
        guard let panel else { return }

        // ── LA MESURE QUI NE CHANGE PAS NE DOIT RIEN DÉCLENCHER (2026-09-11).
        //
        // L'indicateur d'attente (`ProgressView`) tourne : à chaque image, il
        // republie une hauteur de contenu qui diffère de la précédente d'un
        // millième de point. SwiftUI relaie chaque variation, `resize` repose
        // une frame, la frame relance une passe de layout, qui remesure, qui
        // republie. Le journal du 11 septembre montre le résultat : des
        // centaines de « hold measured 503 < 503 » à la seconde, la boucle
        // sature le thread principal, et `performDrag` ne suit plus la souris —
        // la fenêtre paraît collée.
        //
        // On coupe la boucle à la source : la mesure est arrondie au demi-point
        // (la résolution utile d'une fenêtre, même en Retina), et si rien n'a
        // bougé, on sort sans travail ET SANS JOURNAL.
        let snapped = (measuredHeight * 2).rounded() / 2
        if !isGripDragging,
           abs(snapped - lastRelayedHeight) < 0.25,
           abs((viewModel?.zoom ?? 1) - lastMeasuredZoom) < 0.001 {
            return
        }
        lastRelayedHeight = snapped

        // PENDANT LA GÉNÉRATION, LA CARTE NE FAIT QUE GRANDIR. JAMAIS L'INVERSE.
        //
        // La mesure de hauteur qui arrive de SwiftUI n'est pas monotone : elle
        // monte et redescend pendant que les sections se remplissent. Journal du
        // 7 août, hauteurs successives d'une seule carte :
        //
        //     481 · 509 · 481 · 479 · 498 · 515 … 605 · 619 · 591 · 593 · 609 ·
        //     637 · 609 · 611 · 593 · 611 · 613 · 627 · 613 · 631 · 643
        //
        // Le même écart revient sans cesse : vingt-huit points, la hauteur d'une
        // ligne qui apparaît puis se replie le temps que le texte remplace son
        // indicateur d'attente. Ces reculs sont TRANSITOIRES — la carte finit
        // toujours plus haute — mais chacun est un mouvement vers le haut bien
        // visible, et c'est ce qui donne l'impression qu'elle tressaute.
        //
        // On ne cherche donc plus à les lisser, on refuse de les suivre : une
        // mesure PLUS PETITE que la précédente est ignorée. La carte descend, et
        // seulement descend, comme un texte qu'on écrit.
        //
        // ET CE PLANCHER NE S'ARRÊTE PAS À LA FIN DU FLUX. Premier essai : il ne
        // valait que « tant qu'une section attend sa réponse ». La dernière
        // section, Rephrasing, arrive quand toutes les autres sont déjà
        // terminées — le flux est donc considéré comme fini au moment précis où
        // le dernier recul se produit, et il passait. La carte sautait encore, à
        // la toute fin, exactement là où on la regardait.
        //
        // Le plancher vaut donc pour toute la vie de la carte. Une carte ne perd
        // jamais de contenu en cours de route : elle n'a aucune raison de
        // rétrécir. Il est remis à zéro à chaque NOUVELLE carte (voir `present`)
        // et à chaque bascule vers la conversation, qui sont les deux seuls
        // moments où le contenu change vraiment de nature.
        var contentHeight = snapped
        if !isGripDragging, contentHeight < lastNaturalHeight {
            #if DEBUG
            // Un recul d'un demi-point n'est pas un recul, c'est du bruit de
            // mesure : on le corrige en silence. Seul un vrai recul, visible à
            // l'écran, mérite une ligne de journal.
            if lastNaturalHeight - contentHeight >= 1 {
                GrammatixLog.log("resize", String(
                    format: "  hold measured %.0f < %.0f — refusé, la carte ne remonte pas",
                    contentHeight, lastNaturalHeight))
            }
            #endif
            contentHeight = lastNaturalHeight
        }
        // The measurement is the FULL outer height (card + margins), already
        // re-laid-out at the current zoom (the view scales the fonts + width). So
        // the panel height is this value directly — no extra × zoom.
        let previousNatural = lastNaturalHeight
        let previousZoom = lastMeasuredZoom
        lastNaturalHeight = contentHeight
        lastMeasuredZoom = viewModel?.zoom ?? 1
        let screen = (panel.screen ?? NSScreen.main)?.visibleFrame ?? .zero

        // ONE WRITER AT A TIME. While the grip is being dragged, the measurement
        // must NOT resize the panel itself — two writers on the same frame, arriving
        // asynchronously, is what made the bottom edge jump between 624 and 776 in
        // the 2026-08-02 log. Instead, the STEP the new baseline would cause (at
        // the current zoom) is banked into `dragHeightBias`, so the height the
        // grip applies on the very next mouse event is CONTINUOUS, and the bias
        // then bleeds off smoothly (see `applyPanelSize`).
        guard !isGripDragging else {
            let z = viewModel?.zoom ?? 1
            let oldEst = max(0, previousNatural - cardMargin * 2) / max(previousZoom, 0.1) * z
            let newEst = max(0, contentHeight - cardMargin * 2) / max(lastMeasuredZoom, 0.1) * z
            dragHeightBias += oldEst - newEst
            // A bias only ever bridges a re-wrap; a runaway value would mean the
            // window drifts from its content (the 13:31 screenshot bug). Clamp it
            // generously — measurements can starve during a fast reflow and then
            // land as one big rebase, and a clamp that truncates it leaks the
            // remainder as a visible step (88–121pt in the 14:01 log).
            dragHeightBias = min(max(dragHeightBias, -400), 400)
            // Aucune comptabilité de rails à tenir ici : ils n'existent plus.
            return
        }

        // ── LA CONVERSATION N'EST PAS UNE CARTE (2026-08-08).
        //
        // La remise en forme ci-dessous vise la proportion 1,40 d'une pile de
        // sections — exactement ce qu'une conversation n'est pas : des bulles
        // larges et plates au-dessus d'un champ de saisie. Le 8 août à 09:52,
        // l'auto-fit a pris la PREMIÈRE mesure de la conversation (727×333,
        // ratio 0,46) et l'a « corrigée » vers 350 pt de large pendant que la
        // fenêtre était encore à 90 pt de haut : un ruban inutilisable, et la
        // remesure attendue n'est jamais revenue poser la hauteur. En
        // conversation, la largeur reste celle du profil (ou de la poignée) ;
        // seule la hauteur suit le contenu.
        if isConversationActive {
            applyPanelSize(on: panel, screen: screen, reason: "content-measure", animated: !panel.isUserMoving)
            return
        }

        // ── SMART SIZING: keep the SHAPE, let the card grow in both directions.
        //
        // The old rule only widened the card once it had already become taller than
        // ~760pt, so almost every card stayed at the base width and simply grew into
        // a ribbon. What we want instead: the more there is to say, the wider AND
        // taller the card, keeping roughly the same portrait proportions throughout.
        //
        // A block of text has a near-constant AREA: double the width and the height
        // halves. So to hold a target ratio r = height / width with area A:
        //
        //         A = w · h   and   h = r · w   ⟹   w = √(A / r)
        //
        // The width must therefore grow as the SQUARE ROOT of the amount of text,
        // not in proportion to it — which is why a card with twice the content only
        // needs to be about 1.4× wider. And A is not a guess: the view already
        // measures its natural height at the current width, so A = width × height.
        //
        // It converges in one or two passes, because A barely changes when the text
        // re-flows. `autoWidthPasses` is only a stop against oscillation.
        let z = viewModel?.zoom ?? 1
        // The measurement is in SCREEN points (taken at the current zoom), so the
        // shape maths runs in screen space too; the chosen width is converted back
        // to the unscaled value the view lays out from. That is what lets the
        // auto-fit keep working at ANY zoom, instead of standing down above 1.0.
        let cardHeight = max(1, contentHeight - cardMargin * 2)
        let screenWidth = max(1, currentCardWidth * z)
        let area = screenWidth * cardHeight
        // Two modes, one mechanism. AUTOMATIC (no user width): aim for the ideal
        // 1.40 card shape. USER-SIZED: respect the chosen width and only CLAMP it
        // into the ratio bounds — wider than this content can fill (flatter than
        // `minCardRatio`, empty glass on the right) or thinner than it can carry
        // (taller than `maxCardRatio`, a ribbon) gets pulled back to the nearest
        // card-shaped width; anything in between is left exactly as chosen.
        let idealScreen = (area / Self.targetAspectRatio).squareRoot()
        let loScreen = (area / Self.maxCardRatio).squareRoot()   // thinnest allowed
        let hiScreen = (area / Self.minCardRatio).squareRoot()   // widest allowed
        let target = userChoseWidth
            ? min(max(currentCardWidth, loScreen / z), hiScreen / z)
            : idealScreen / z
        var wanted = min(max(target.rounded(), minCardWidth), maxCardWidth)

        // PENDANT QUE LE CONTENU ARRIVE, LA CARTE NE FAIT QUE GRANDIR.
        //
        // C'est LA cause des sauts filmés le 7 août. Chaque section qui se pose
        // change la forme mesurée, donc la largeur idéale, et l'ajustement la
        // suivait à la trace. Le journal de 10:35 est sans appel :
        //
        //     332 → 302 → 317 → 330 → 346 → 364
        //
        // Six largeurs en douze secondes, et chacune re-coupe TOUT le texte à un
        // autre endroit. La carte tressaute, et le point rouge de l'angle avec
        // elle, puisqu'il est accroché au bord droit.
        //
        // Le rétrécissement est le pire des deux : une carte qui s'élargit
        // pendant que le texte arrive se lit comme une croissance naturelle,
        // une carte qui rétrécit puis s'élargit se lit comme un défaut. On
        // interdit donc la marche arrière tant que tout n'est pas arrivé.
        let streaming = viewModel?.isStreaming ?? false
        if streaming { wanted = max(wanted, currentCardWidth) }

        // Hysteresis in PERCENT, not points: a 10pt correction matters on a 300pt
        // card and is noise on a 700pt one.
        //
        // ET ELLE EST PLUS FINE PENDANT L'ARRIVÉE, PAS PLUS GROSSE.
        //
        // Premier réflexe le 7 août : monter le seuil à 10 % pour que la carte
        // ne bouge presque plus pendant la génération. C'était traiter le
        // symptôme. Le mouvement n'était pas de trop, il était mal joué — et
        // avec un seuil haut la carte restait figée puis s'élargissait d'un
        // coup à la fin, ce qui est le pire des deux mondes.
        //
        // Maintenant que la fenêtre suit une courbe continue (voir
        // `applyPanelSize`) et que la largeur ne peut plus reculer, la
        // laisser corriger SOUVENT et par petits pas donne exactement ce qu'on
        // veut : une carte qui s'ouvre vers la droite en même temps qu'elle
        // descend, d'un seul geste.
        let threshold = streaming ? 0.02 : 0.04
        let drift = abs(wanted - currentCardWidth) / max(currentCardWidth, 1)
        // Pendant l'arrivée la largeur ne peut que croître : elle ne peut donc
        // pas osciller, et le garde-fou n'a pas lieu de la bloquer au bout de
        // trois pas. Une fois le contenu posé, il reprend son rôle.
        if drift > threshold, streaming || autoWidthPasses < 3 {
            autoWidthPasses += 1
            GrammatixLog.log("resize", "smart size [\(userChoseWidth ? "clamp-to-shape" : "auto")\(streaming ? " · streaming, grow-only" : "")] — content \(Int(screenWidth))×\(Int(cardHeight))pt (ratio \(String(format: "%.2f", cardHeight / screenWidth))) → width \(Int(wanted))pt (pass \(autoWidthPasses), zoom \(String(format: "%.2f", z)))")
            currentCardWidth = wanted
            // Animate the text re-flow in step with the (animated) window resize
            // below, so the card grows as ONE fluid motion, not text-then-window.
            withAnimation(.easeOut(duration: 0.16)) { viewModel?.cardWidth = wanted }
            applyPanelSize(on: panel, screen: screen, reason: "auto-width",
                           animated: true, keepHeight: true)
            return   // a fresh height measurement will arrive for the new width
        }
        autoWidthPasses = 0   // settled
        applyPanelSize(on: panel, screen: screen, reason: "content-measure", animated: !panel.isUserMoving)
    }

    /// Sizes the panel to (currentCardWidth × zoom) wide × (measured height) tall,
    /// plus the transparent margin — keeping the TOP-LEFT corner fixed and staying
    /// on screen. Width comes from the zoom; height from the (already-scaled) card
    /// measurement, so auto-fit and the grip's zoom stay perfectly consistent.
    /// - Parameter keepHeight: garde la hauteur ACTUELLE de la fenêtre au lieu
    ///   de l'estimer. Utilisé quand seule la largeur change : la vraie hauteur
    ///   pour cette nouvelle largeur n'est pas encore connue, et l'estimer produit
    ///   un aller-retour visible. Le journal du 7 août en est plein :
    ///
    ///       place [auto-width]      367×553 → 382×581      (estimation)
    ///       place [content-measure] 382×581 → 382×553      (vraie mesure)
    ///
    ///   Vingt-huit points en trop, puis vingt-huit points en moins, à chaque
    ///   correction de largeur. C'est CE battement qu'on voit sauter.
    private func applyPanelSize(on panel: FloatingPanel, screen: NSRect,
                                reason: String = "?", animated: Bool = false,
                                keepHeight: Bool = false) {
        let z = viewModel?.zoom ?? 1
        // Whole pixels, like the height below. Un-rounded, a fractional width
        // pinned against a rail re-applied every mouse event (AppKit reports the
        // frame back rounded, the 0.5pt guard saw a change, and the 14:01 log
        // filled with hundreds of idle `Δw -1` frames while the cursor sat still).
        let w = (currentCardWidth * z + cardMargin * 2).rounded()
        // Estimate the height at the CURRENT zoom from the last measurement (taken
        // at `lastMeasuredZoom`): the GEOMETRIC, smooth part of a drag. Re-wrap
        // steps — from a phase-1 width change, or from fonts not scaling perfectly
        // linearly — ride on top through `dragHeightBias`: each new measurement
        // lands with zero jump and the bias then decays ~25% per mouse event, so
        // the bottom edge glides to the new line count instead of teleporting.
        let cardPortion = max(0, lastNaturalHeight - cardMargin * 2)
        let estimated = cardPortion / max(lastMeasuredZoom, 0.1) * z + cardMargin * 2
        var h = estimated
        if isGripDragging {
            h += dragHeightBias
            dragHeightBias *= 0.75
            if abs(dragHeightBias) < 0.5 { dragHeightBias = 0 }
        }
        if keepHeight { h = panel.frame.height }
        h = max(minPanelHeight, min(h, screen.height - 32))
        // Sub-2pt shimmer from font-metric rounding is noise — hold the frame.
        if isGripDragging, dragLastAppliedHeight > 0, abs(h - dragLastAppliedHeight) < 2 {
            h = dragLastAppliedHeight
        }
        h = h.rounded()

        var frame = panel.frame
        let topY = frame.maxY
        frame.size.width = w
        frame.size.height = h
        frame.origin.y = topY - h                 // keep the top edge fixed

        if isGripDragging {
            // WHILE DRAGGING THE GRIP, THE WINDOW MUST NOT MOVE.
            //
            // Anchored to where the drag STARTED, not to the panel's current frame.
            // That distinction is the whole fix: the panel has
            // `isMovableByWindowBackground = true`, so AppKit runs its own drag loop
            // and slides the window while the user thinks they are resizing it.
            // Deriving each frame from `panel.frame` inherited that drift and made it
            // permanent, one frame at a time. Deriving it from a fixed anchor makes
            // the card physically unable to wander, whatever moved it.
            //
            // The screen clamps are applied to the SIZE, never to the origin: a card
            // that reaches the screen edge stops growing, it does not slide away.
            frame.origin.x = gripAnchorTopLeft.x
            let widthLimit = max(160, screen.maxX - 8 - frame.origin.x)
            frame.size.width = min(frame.size.width, widthLimit)
            let heightLimit = max(minPanelHeight, gripAnchorTopLeft.y - (screen.minY + 8))
            frame.size.height = min(frame.size.height, heightLimit)
            frame.origin.y = gripAnchorTopLeft.y - frame.size.height
        } else {
            // LA CARTE RESTE DANS L'ÉCRAN, ET CE RATTRAPAGE N'EST PAS NÉGOCIABLE.
            //
            // J'ai essayé de le remplacer, le 7 août, par une limitation de la
            // TAILLE depuis le coin haut-gauche : la carte aurait poussé vers la
            // droite et vers le bas sans jamais se déplacer. L'idée était juste
            // sur le papier et fausse en pratique.
            //
            // Le panneau s'ouvre sous le curseur avec une hauteur provisoire de
            // 90 points. Son haut est donc déjà proche du bas de l'écran quand on
            // sélectionne en bas de la fenêtre. Limiter la hauteur à « ce qui
            // reste sous le haut » écrasait la carte à quelques dizaines de
            // points, collée au bord inférieur — c'est la carte partie en bas à
            // gauche. Une carte doit pouvoir REMONTER pour s'afficher en entier ;
            // c'est même la seule chose à faire quand elle grandit vers le bas
            // depuis un point bas.
            //
            // Le mouvement latéral qu'on cherchait à supprimer ne venait pas
            // d'ici : il venait de la largeur qui se corrigeait par gros paliers
            // pendant la génération. C'est réglé ailleurs (seuil à 2 % et
            // animation redirigeable), et à sa place.
            if frame.maxX > screen.maxX - 8 { frame.origin.x = screen.maxX - 8 - w }
            if frame.minX < screen.minX + 8 { frame.origin.x = screen.minX + 8 }
            if frame.maxY > screen.maxY - 8 { frame.origin.y = screen.maxY - 8 - h }
            if frame.minY < screen.minY + 8 { frame.origin.y = screen.minY + 8 }
        }

        // HORS GLISSER, UNE VARIATION DE MOINS DE 6 POINTS N'EST PAS UN
        // REDIMENSIONNEMENT, C'EST DU BRUIT DE MESURE.
        //
        // Le journal du 7 août montre la carte osciller entre 553, 555, 557,
        // 559, 561 pendant qu'elle se remplit : deux points à la fois, une
        // dizaine de fois par seconde, chacun déclenchant une animation. Mises
        // bout à bout, ces animations sont exactement ce qui se lit comme un
        // tremblement. Un vrai changement de contenu fait bien plus que six
        // points, et il passe.
        let noise: CGFloat = isGripDragging ? 0.5 : 6
        guard abs(frame.width - panel.frame.width) > 0.5
            || abs(frame.height - panel.frame.height) > noise
            || frame.origin.x != panel.frame.origin.x
            || frame.origin.y != panel.frame.origin.y else { return }

        if !isGripDragging {
            // POURQUOI CE JOURNAL EXISTE.
            //
            // Le glisser était instrumenté image par image, mais la croissance
            // AUTONOME de la carte ne l'était pas : on voyait la largeur choisie
            // par l'ajustement, jamais où la fenêtre atterrissait ni contre quel
            // bord d'écran elle se recadrait. Le 7 août, une carte est partie se
            // coller en bas à gauche et il a fallu extraire les images de la
            // vidéo pour le voir. Une ligne par recadrage suffit à le lire.
            let b = panel.frame
            GrammatixLog.log("resize", String(
                format: "  place [%@] %.0f×%.0f @top-left(%.0f,%.0f) → %.0f×%.0f @top-left(%.0f,%.0f) · screen x %.0f…%.0f y %.0f…%.0f",
                reason as NSString,
                b.width, b.height, b.origin.x, b.maxY,
                frame.width, frame.height, frame.origin.x, frame.maxY,
                screen.minX, screen.maxX, screen.minY, screen.maxY))
        }

        if isGripDragging {
            let before = panel.frame
            dragFrameChanges += 1
            dragHeightMin = min(dragHeightMin, frame.height)
            dragHeightMax = max(dragHeightMax, frame.height)
            // The wobble metric measures the height step NET of the geometric
            // part: a fast fling moves width and height together in the card's
            // proportions, which is the window following the cursor, not a
            // tremble. (The 14:12 log flagged a Δw -80 / Δh -90 fling as a 90pt
            // "wobble" — proportionally that step was ~5pt.)
            let geometric = before.width > 0.5
                ? (frame.width - before.width) * (before.height / before.width) : 0
            dragMaxHeightStep = max(dragMaxHeightStep,
                                    abs((frame.height - before.height) - geometric))
            dragLastAppliedHeight = frame.height
            // One line per applied frame: what triggered it, the size before and
            // after, and how far the top-left corner moved. A trembling card shows
            // up here as a run of ±small height deltas with the same reason.
            GrammatixLog.log("resize", String(
                format: "  frame #%d [%@] %.0f×%.0f → %.0f×%.0f (Δw %+.0f, Δh %+.0f) · top-left (%.0f,%.0f) → (%.0f,%.0f) Δ%.1f · measured %.0f",
                dragFrameChanges, reason as NSString,
                before.width, before.height, frame.width, frame.height,
                frame.width - before.width, frame.height - before.height,
                before.origin.x, before.maxY, frame.origin.x, frame.maxY,
                hypot(frame.origin.x - before.origin.x, frame.maxY - before.maxY),
                lastNaturalHeight))
        }
        if animated {
            // `animator()` A ÉTÉ ESSAYÉ LE 7 AOÛT, ET IL DÉPLACE LA FENÊTRE.
            //
            // L'idée était bonne : `setFrame(display:animate:)` est SYNCHRONE,
            // donc deux mesures rapprochées jouent leurs animations à la queue
            // leu leu. `animator()` est asynchrone et redirigeable, il aurait dû
            // les fondre en un seul mouvement.
            //
            // Sauf qu'une animation par `animator()` part de la valeur que
            // CoreAnimation connaît de la propriété — et pour une fenêtre qu'il
            // n'a jamais animée, cette valeur est ZÉRO. Le journal l'a pris sur
            // le fait :
            //
            //     place … → 367×463 @top-left(815,717) · screen y 0…1646
            //     place … 367×463 @top-left(0,-30)     · screen y -1440…-30
            //
            // Entre les deux lignes, personne n'a touché à la fenêtre : elle est
            // partie toute seule en x = 0, donc sur l'écran DU DESSOUS, où le
            // recadrage l'a ensuite plaquée. C'est la carte qui disparaît en bas
            // à gauche, et elle n'a rien à voir avec le recadrage lui-même.
            //
            // On revient donc au chemin synchrone. Le problème des animations
            // qui s'empilent est traité à sa source : on en déclenche beaucoup
            // moins (voir `keepHeight` et le seuil de hauteur ci-dessous).
            panel.setFrame(frame, display: true, animate: true)
        } else {
            // Mid-drag the frame must land THIS mouse event, never a tick later.
            panel.setFrame(frame, display: true, animate: false)
        }
        panel.invalidateShadow()
    }

    // MARK: Resize + zoom (bottom-right grip)

    /// UNE POIGNÉE, UNE SEULE ACTION : ELLE RÈGLE LA LARGEUR DE LA CARTE.
    ///
    /// Ce geste faisait DEUX choses. Dans une plage de largeurs il redimensionnait,
    /// et au-delà d'un « rail » invisible il basculait en zoom, avec un gain de
    /// 2,5 pour que le zoom réponde vite. Les rails n'étaient pas des nombres
    /// fixes : ils se recalculaient à chaque appel à partir de la forme du contenu
    /// du moment.
    ///
    /// Sur le papier c'était continu. À l'usage, c'était imprévisible, et le
    /// journal du 7 août le montre : un tirage part de 553 points au zoom 1,42 et
    /// se termine à 380 points au zoom 0,85 ; le suivant repart de là et arrive à
    /// 504 ; le dernier finit à 493 avec un pas isolé de 82 points. Impossible de
    /// revenir à ce qu'on avait, parce que le même mouvement de souris ne produit
    /// pas le même résultat selon la longueur du texte au moment où on l'a fait.
    ///
    /// Un geste doit faire une chose. La poignée règle la largeur, bornée par
    /// `minCardWidth` et `maxCardWidth`, et rien d'autre : le texte se remet en
    /// forme, la hauteur suit, et deux tirages identiques donnent deux fois le
    /// même résultat. La taille du TEXTE est devenue un réglage à part, dans
    /// l'écran Cartes, où on la choisit une fois pour toutes au lieu de la
    /// découvrir au bout d'un geste.
    ///
    /// Les recalages de hauteur causés par la remise en forme sont absorbés par
    /// `dragHeightBias` — voir sa documentation — pour que le bord inférieur
    /// glisse au lieu de sauter sous le curseur.
    /// Fin de drag forcée quand le mouseUp de la poignée ne nous est jamais
    /// parvenu : mêmes restaurations que la branche `.ended`, sans persistance
    /// de largeur (le geste n'a pas été conclu par l'utilisateur).
    private func releaseStaleGripLock() {
        guard let panel, isGripDragging || panel.lockedTopLeft != nil else { return }
        GrammatixLog.log("resize", "grip lock was STALE (mouseUp never arrived) — released, window movable again")
        isGripDragging = false
        panel.lockedTopLeft = nil
        panel.isMovable = true
        panel.isMovableByWindowBackground = wasMovableByBackground
    }

    private func handleWindowResize(phase: ResizePhase, delta: CGSize) {
        guard let panel, let vm = viewModel else { return }
        let screen = (panel.screen ?? NSScreen.main)?.visibleFrame
            ?? NSRect(x: 0, y: 0, width: 1440, height: 900)

        switch phase {
        case .reset:
            isGripDragging = false
            panel.lockedTopLeft = nil
            panel.isMovable = true
            panel.isMovableByWindowBackground = wasMovableByBackground
            userChoseWidth = false          // hand the width back to the auto-fit
            lastPreferences?.userSizedCard = false   // …for every future card too
            // Retour à la largeur D'USINE, pas à `baseCardWidth` : depuis la
            // mémoire de forme (2026-08-08), `panelWidth` — donc
            // `baseCardWidth` — est la taille laissée par la carte précédente.
            // Un double-clic doit ramener à la taille normale, pas à la
            // dernière taille mémorisée.
            baseCardWidth = defaultCardWidth
            currentCardWidth = defaultCardWidth
            vm.cardWidth = defaultCardWidth
            lastPreferences?.panelWidth = Double(defaultCardWidth)
            // Double-clic = retour COMPLET à la taille normale : largeur rendue
            // à l'ajustement automatique ET zoom remis à 1,0 — c'est le
            // comportement d'origine (« Double-click resets to 1.0 »), redevenu
            // cohérent maintenant que la poignée pilote de nouveau le zoom.
            vm.zoom = 1.0
            lastPreferences?.cardZoom = 1.0
            GrammatixLog.log("resize", "grip double-click — back to \(Int(defaultCardWidth))pt wide (auto width), zoom 1.0")
            applyPanelSize(on: panel, screen: screen, reason: "reset", animated: true)

        case .began:
            isGripDragging = true
            // Point de départ du geste : la LARGEUR À L'ÉCRAN de la carte
            // (largeur logique × zoom). Le facteur d'étirement du drag
            // s'applique au zoom, pas à la largeur logique.
            resizeStartWidth = currentCardWidth * vm.zoom
            resizeStartZoom = vm.zoom
            gripAnchorTopLeft = NSPoint(x: panel.frame.origin.x, y: panel.frame.maxY)
            // Held at the window level: AppKit cannot move it, whatever it tries.
            panel.lockedTopLeft = gripAnchorTopLeft
            // AppKit would otherwise drag the window under the cursor at the same
            // time (isMovableByWindowBackground). Suspended for the drag, restored
            // the moment it ends, so moving the card by its background still works.
            wasMovableByBackground = panel.isMovableByWindowBackground
            panel.isMovableByWindowBackground = false
            panel.isMovable = false
            dragFrameChanges = 0
            dragHeightMin = panel.frame.height
            dragHeightMax = panel.frame.height
            dragLastAppliedHeight = panel.frame.height
            dragMaxHeightStep = 0
            dragHeightBias = 0
            GrammatixLog.log("resize", "grip drag began — card \(Int(currentCardWidth))pt (range \(Int(minCardWidth))…\(Int(maxCardWidth))) · text \(String(format: "%.2f", vm.zoom))× · anchor top-left (\(Int(gripAnchorTopLeft.x)), \(Int(gripAnchorTopLeft.y))) · window drag suspended")

        case .changed, .ended:
            // LA POIGNÉE PILOTE LE ZOOM UNIFORME — police, largeur et hauteur
            // ENSEMBLE (2026-08-08, retour au comportement d'origine).
            //
            // La refonte du 7 août avait réduit le geste à la largeur seule :
            // la police ne grossissait plus, la carte pouvait descendre à
            // 300 pt illisibles, ne bougeait qu'à l'horizontale et laissait de
            // grands vides à droite. Ici, l'étirement du curseur (axe dominant)
            // devient un FACTEUR appliqué au zoom : le texte, la largeur et la
            // hauteur (le contenu remesuré suit) changent proportionnellement,
            // bornés par minZoom/maxZoom — la carte ne peut jamais devenir
            // illisible ni distendue.
            let pull = abs(delta.width) >= abs(delta.height) ? delta.width : delta.height
            let startOnScreen = max(1, resizeStartWidth)
            let factor = (startOnScreen + pull) / startOnScreen
            let newZoom = min(max(resizeStartZoom * factor, minZoom), maxZoom)

            // Aucune animation implicite : la remise en forme et le
            // redimensionnement de la fenêtre doivent atterrir sur la MÊME image,
            // sinon le contenu traîne derrière la fenêtre.
            if abs(newZoom - vm.zoom) > 0.003 {
                var txn = Transaction(); txn.disablesAnimations = true
                withTransaction(txn) { vm.zoom = newZoom }
            }
            applyPanelSize(on: panel, screen: screen, reason: "grip")
            if phase == .ended {
                isGripDragging = false
                panel.lockedTopLeft = nil
                panel.isMovable = true
                panel.isMovableByWindowBackground = wasMovableByBackground
                // CE QU'ON RETIENT VIENT DE LA CARTE, JAMAIS DE LA CONVERSATION.
                // Sinon la taille choisie pour lire des bulles deviendrait la
                // taille d'ouverture de toutes les cartes suivantes.
                if !isConversationActive {
                    lastPreferences?.cardZoom = Double(vm.zoom)   // persist across cards
                }
                applyPanelSize(on: panel, screen: screen, reason: "settle", animated: true)
                let drift = hypot(panel.frame.origin.x - gripAnchorTopLeft.x,
                                  panel.frame.maxY - gripAnchorTopLeft.y)
                // Height travel is EXPECTED (the card reflows and scales); wobble
                // is a big INDIVIDUAL step — the bottom edge jumping under the
                // cursor. Judge the drag on the worst single step.
                let travel = dragHeightMax - dragHeightMin
                GrammatixLog.log("resize", String(
                    format: "  %d frame change(s) · height travelled %.0f…%.0f (%.0fpt) · worst single step %.0fpt %@",
                    dragFrameChanges, dragHeightMin, dragHeightMax, travel, dragMaxHeightStep,
                    (dragMaxHeightStep > 24 ? "⚠️ the card wobbled" : "✓ smooth") as NSString))
                GrammatixLog.log("resize", "grip drag ended — zoom \(String(format: "%.2f", vm.zoom))× (card \(Int(currentCardWidth))pt logical, panel \(Int(panel.frame.width))×\(Int(panel.frame.height))pt) · top-left drift \(String(format: "%.1f", drift))pt \(drift < 0.5 ? "✓" : "⚠️ the card moved, it should not have")")
            }
        }
    }

    // MARK: Dismiss on outside click

    /// LE GESTE QUI OUVRE LA CARTE NE DOIT PAS LA REFERMER.
    ///
    /// La carte se ferme au premier clic à l'extérieur. C'est juste, sauf pendant
    /// la seconde qui suit son ouverture, pour deux raisons enchaînées :
    ///
    ///   1. Le déclencheur EST un clic droit maintenu. Dans la plupart des
    ///      applications, ce clic ouvre aussi le menu contextuel du système.
    ///   2. Pour se débarrasser de ce menu, on clique à côté — et ce clic-là,
    ///      vu du moniteur, est un clic à l'extérieur de la carte.
    ///
    /// La carte s'ouvrait donc bel et bien, puis disparaissait dans la foulée ;
    /// il fallait recommencer, et la seconde fois il n'y avait plus de menu à
    /// fermer, donc plus de clic parasite. C'est exactement le symptôme décrit
    /// le 7 août : « il faut faire clic droit deux fois ».
    ///
    /// Une seconde de grâce suffit à couvrir ce clic-là sans jamais gêner une
    /// fermeture voulue : personne ne consulte une carte pendant moins d'une
    /// seconde avant de vouloir la fermer.
    private func installOutsideClickMonitor() {
        let armedAt = Date()
        outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown]
        ) { [weak self] _ in
            let elapsed = Date().timeIntervalSince(armedAt)
            guard elapsed > Self.outsideClickGrace else {
                GrammatixLog.trigger(String(
                    format: "outside click ignored — %.2fs after the card opened (grace %.2fs)",
                    elapsed, Self.outsideClickGrace))
                return
            }
            GrammatixLog.trigger(String(format: "dismissed — click outside, %.1fs after opening", elapsed))
            self?.dismiss()
        }
    }

    /// Durée pendant laquelle un clic extérieur ne ferme pas la carte qui vient
    /// de s'ouvrir. Voir `installOutsideClickMonitor`.
    private static let outsideClickGrace: TimeInterval = 1.0

    // MARK: Glass helpers

    /// A resizable rounded-rectangle mask so the visual-effect view's blur is
    /// clipped exactly to the card's rounded shape (no halo, no hard edge).
    private static func roundedMaskImage(radius: CGFloat) -> NSImage {
        let d = radius * 2 + 1
        let image = NSImage(size: NSSize(width: d, height: d), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        image.resizingMode = .stretch
        return image
    }

    /// Maps the user's "background blur" setting to a system material (the system
    /// blur isn't continuously adjustable, so stronger settings pick frostier
    /// materials).
    private static func material(forBlur blur: Double) -> NSVisualEffectView.Material {
        switch blur {
        case ..<10:  return .windowBackground
        case ..<25:  return .hudWindow
        case ..<40:  return .underWindowBackground
        default:     return .fullScreenUI
        }
    }

}
