//
//  FloatingPanel.swift
//  Grammatix
//
//  A borderless, translucent NSPanel that floats above other apps without
//  activating Grammatix or stealing focus from the user's current app.
//

import AppKit

final class FloatingPanel: NSPanel {

    init(contentRect: NSRect) {
        // Fully borderless (no titled / fullSizeContentView) so there's no dark
        // window-frame line around the rounded card.
        super.init(
            contentRect: contentRect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )

        isFloatingPanel = true
        level = .floating
        becomesKeyOnlyIfNeeded = true
        hidesOnDeactivate = false
        // NEVER let AppKit drag this window on its own.
        //
        // With this on, AppKit starts its own window-drag as soon as the mouse moves
        // with a button down — including when that button went down on the resize
        // grip. It moves the window BELOW the public API, so neither clearing the
        // flag inside `mouseDown` (too late, tracking has begun) nor overriding
        // `setFrame`/`setFrameOrigin` (never called) could stop it. The 2026-08-02
        // log shows the window thrown from x=430 to x=1890 while the grip was
        // clamped and changing nothing.
        //
        // Dragging the card by its background still works: `WindowDragSurface`
        // (ResultView) calls `performDrag(with:)` explicitly, which is the same
        // gesture under our control instead of AppKit's.
        isMovableByWindowBackground = false

        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        standardWindowButton(.closeButton)?.isHidden = true
        standardWindowButton(.miniaturizeButton)?.isHidden = true
        standardWindowButton(.zoomButton)?.isHidden = true

        isOpaque = false
        backgroundColor = .clear
        // No system window shadow: on light backgrounds it renders as a hard dark
        // ring around the rounded translucent card. The card draws its own soft
        // shadow on the backdrop layer instead (see GlassBackdropView).
        hasShadow = false

        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
    }

    // MARK: Pinning (used while the resize grip is being dragged)

    /// While this is set, the window's TOP-LEFT corner is held exactly here and
    /// nothing can move it.
    ///
    /// WHY IT EXISTS. Historique : quand le panneau était encore
    /// `isMovableByWindowBackground` (il ne l'est plus, voir l'init), AppKit
    /// lançait son propre window-drag dès que la souris bougeait bouton enfoncé,
    /// y compris depuis la poignée de redimensionnement. Effacer le drapeau dans
    /// le `mouseDown` de la poignée arrivait trop tard : la session de tracking
    /// avait déjà commencé. Résultat, tout droit du log du 2026-08-02, une carte
    /// qui tremblait : AppKit déplaçait la fenêtre de quelques dizaines de
    /// points, notre frame suivante la remettait, et ainsi de suite au rythme
    /// des événements souris. Le verrou reste : il neutralise TOUT second
    /// écrivain de frame pendant un drag de poignée, quel qu'il soit.
    ///
    ///     frame #59 [grip] 792×624 → 792×624 (Δw +0, Δh +0)
    ///                      top-left (1512,1238) → (1447,1263) Δ69.6
    ///
    /// A frame where the SIZE does not change at all and only the position is being
    /// corrected is the signature of a second writer. Correcting it after the fact
    /// can never win, because the two writers alternate. So we refuse the move at
    /// the source instead: every `setFrame`/`setFrameOrigin` is rewritten to keep
    /// the pinned corner, whoever the caller is.
    var lockedTopLeft: NSPoint?

    private func pinned(_ rect: NSRect) -> NSRect {
        guard let pin = lockedTopLeft else { return rect }
        return NSRect(x: pin.x, y: pin.y - rect.height,
                      width: rect.width, height: rect.height)
    }

    override func setFrame(_ frameRect: NSRect, display flag: Bool) {
        super.setFrame(pinned(frameRect), display: flag)
    }

    override func setFrame(_ frameRect: NSRect, display flag: Bool, animate: Bool) {
        super.setFrame(pinned(frameRect), display: flag, animate: animate)
    }

    /// Durée des redimensionnements passant par `setFrame(display:animate:)`.
    ///
    /// PROPORTIONNELLE AU TRAJET (2026-08-08) : une durée fixe de 0,16 s rendait
    /// les grands pas cassants — la première pose du contenu (90 → ~480 pt)
    /// claquait d'un coup, exactement la « cassure » reprochée à l'ouverture.
    /// Un petit recalage reste vif (~0,14 s), un grand déploiement prend le
    /// temps de se lire (jusqu'à ~0,32 s), et la croissance de la carte pendant
    /// le streaming devient un mouvement continu.
    override func animationResizeTime(_ newFrame: NSRect) -> TimeInterval {
        let travel = max(abs(newFrame.height - frame.height),
                         abs(newFrame.width - frame.width))
        return min(0.32, 0.12 + travel / 1400)
    }

    override func setFrameOrigin(_ point: NSPoint) {
        guard let pin = lockedTopLeft else { return super.setFrameOrigin(point) }
        super.setFrameOrigin(NSPoint(x: pin.x, y: pin.y - frame.height))
    }

    // Allow buttons / key handling even though we don't activate the app.
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    // LE PANNEAU NE RÉSIGNE PAS SON APPARENCE KEY — SAUF VRAIE DÉSACTIVATION
    // (2026-08-08, affiné deux fois le jour même).
    //
    // Pourquoi avaler resignKey : le matériau Liquid Glass suit l'état key de
    // la fenêtre (sonde [glass] : chaque givrage coïncidait avec un
    // didResignKey, et aucun levier SwiftUI ne l'empêche). Garder l'apparence
    // key garde le verre vif.
    //
    // Pourquoi l'exception : avaler resignKey PENDANT UNE DÉSACTIVATION de
    // l'app laissait NSApp.isActive coincé à vrai — et le déclencheur mort
    // (« ignored — Grammatix is the active app » en boucle, log du 8 août
    // 09:15). AppKit a besoin que ce resignKey-là se déroule.
    //
    // Pourquoi l'exception s'est AFFINÉE : « NSApp.isActive » attrapait aussi
    // la simple bascule de key vers une AUTRE fenêtre de Grammatix (fenêtre
    // principale ouverte, clic dans les réglages) — et la carte givrait en
    // blanc à chaque clic dans la fenêtre principale (retour du 8 août,
    // 10:20). Or au moment du resignKey on ne sait pas encore qui prend le
    // statut key. On avale donc TOUJOURS sur l'instant, et on tranche 120 ms
    // plus tard avec la vérité système : si Grammatix n'est plus l'app de
    // devant (NSWorkspace), c'était une vraie désactivation et on rejoue le
    // resignKey complet ; si Grammatix est toujours devant, c'était une
    // bascule interne et la carte reste vive.
    override func resignKey() {
        if forceResignOnce {
            super.resignKey()
            return
        }
        guard NSApp.isActive else {
            // App inactive : volontairement pas de super — l'apparence key
            // reste, le verre ne givre pas quand on clique ailleurs.
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in
            guard let self else { return }
            let frontmost = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
            guard frontmost != Bundle.main.bundleIdentifier else {
                GrammatixLog.trigger("resignKey deferred — internal key switch (app still front), card appearance kept")
                return
            }
            GrammatixLog.trigger("resignKey deferred — app really deactivated, completing the swallowed resignKey")
            self.forceResignOnce = true
            self.resignKey()
            self.forceResignOnce = false
        }
    }

    // REPRENDRE LE STATUT KEY MÊME QUAND LE DRAPEAU MENT (2026-08-08).
    //
    // L'avalement de resignKey ci-dessus a un effet secondaire : quand le
    // statut key réel part ailleurs (menu contextuel d'une autre app, clic
    // dans une autre fenêtre) pendant que l'app est inactive, super.resignKey
    // ne tourne pas et le drapeau `isKeyWindow` peut rester à VRAI. Un
    // `makeKey()` ordinaire se croit alors déjà key et ne réclame rien au
    // window server : c'est pour ça que le menu contextuel de l'app d'en face
    // restait ouvert jusqu'au relâchement du clic droit à l'injection en
    // conversation (log du 8 août, 10:10), alors qu'une CARTE — panneau tout
    // neuf, jamais key — le refermait à 0,3 s via son vrai makeKey.
    //
    // Ce chemin force le cycle complet : on laisse enfin UN resignKey
    // s'exécuter (une image, l'apparence est reprise juste après), puis on
    // redevient key pour de vrai. Le menu d'en face se referme aussitôt.
    private var forceResignOnce = false

    func reclaimKey() {
        if isKeyWindow {
            GrammatixLog.trigger("reclaimKey — key flag still true (resignKey swallowed earlier): forced resign + makeKey")
            forceResignOnce = true
            resignKey()
            forceResignOnce = false
        } else {
            GrammatixLog.trigger("reclaimKey — key flag false: plain makeKey")
        }
        makeKey()
        GrammatixLog.trigger("reclaimKey — done, isKeyWindow=\(isKeyWindow)")
    }

    /// Appelé quand un NOUVEAU clic arrive alors que `lockedTopLeft` est encore
    /// posé : le mouseUp du drag de poignée précédent s'est perdu (clic dans une
    /// autre app en plein geste, désactivation…), et sans lui le contrôleur ne
    /// déverrouillait jamais — verrou de position + `isMovable = false` à vie,
    /// la carte devenait indéplaçable jusqu'à sa fermeture. Le contrôleur y
    /// branche son nettoyage de fin de drag.
    var onStaleDragLock: (() -> Void)?

    // RECLIQUER SUR LA CARTE LA RÉVEILLE.
    //
    // Le panneau est non-activant et `becomesKeyOnlyIfNeeded` : après un clic
    // dans une autre fenêtre il perd le statut key, et AppKit ne le lui rend
    // tout seul que pour un champ de texte. Résultat observé le 7 août : au
    // retour sur la carte, le déplacement par le fond ne répondait plus.
    // Re-faire le panneau key AVANT de distribuer le clic restaure tout.
    // ─────────────────────────────────────────────────────────────────────
    //  DÉPLACEMENT PAR LE BORD — EN APPKIT PUR, HORS DE PORTÉE DE SWIFTUI
    //  (2026-09-12)
    //
    //  Trois tentatives ont échoué avant celle-ci, et le journal les a toutes
    //  réfutées de la même façon : `DragNSView.mouseDown` n'était JAMAIS
    //  appelé. `performDrag(with:)`, puis un suivi manuel de la souris, puis le
    //  retrait de `.interactive()` sur le verre — aucune n'a rien changé, parce
    //  que toutes supposaient que le clic finissait par atteindre une vue
    //  AppKit posée derrière la carte. Il ne l'atteint pas. `NSHostingView`
    //  absorbe le clic et décide seul de ce qu'il en fait ; une vue de fond
    //  déclarée dans `.background(...)` n'est pas un endroit où l'on peut
    //  compter recevoir un `mouseDown`.
    //
    //  On arrête donc de le demander. `sendEvent` voit TOUS les événements du
    //  panneau avant quiconque, SwiftUI compris. Si le clic tombe dans la
    //  marge transparente qui entoure la carte, la fenêtre se déplace, et
    //  l'événement n'est pas transmis. Aucune couche au-dessus ne peut s'y
    //  opposer, parce qu'aucune couche n'est au-dessus.
    //
    //  Pourquoi la marge, et pas toute la carte : c'est la seule bande dont on
    //  sait avec certitude qu'elle ne contient rien. Attraper une fenêtre par
    //  son bord est aussi le geste le plus naturel qui soit. Les deux coins
    //  occupés sont exclus : la pastille de fermeture et la poignée de
    //  redimensionnement gardent la priorité.
    // ─────────────────────────────────────────────────────────────────────

    /// Largeur de la marge transparente autour de la carte, posée par le
    /// contrôleur. Tant qu'elle vaut zéro, aucun déplacement par le bord.
    var grabMargin: CGFloat = 0

    /// Vrai tant que l'utilisateur tient la carte. Pendant ce temps, la
    /// croissance du contenu ne doit RIEN animer : une frame animée qui
    /// arrive au milieu d'un geste se superpose au déplacement et donne
    /// exactement les à-coups visibles sur la vidéo du 12 septembre.
    var isUserMoving = false

    private var grabMouseAnchor: NSPoint?
    private var grabOriginAnchor: NSPoint = .zero
    private var grabMoved = false

    /// Le point (en coordonnées fenêtre) est-il dans la bande de préhension ?
    private func isInGrabZone(_ point: NSPoint) -> Bool {
        guard grabMargin > 0 else { return false }
        let w = frame.width, h = frame.height
        let m = grabMargin
        let inRing = point.x < m || point.x > w - m || point.y < m || point.y > h - m
        guard inRing else { return false }
        // Les deux coins réservés : fermeture en haut, redimensionnement en bas.
        // 40 et non 30 : la zone sensible de la pastille de fermeture fait
        // 30 points ET déborde de 10 points hors du coin de la carte. Une
        // exclusion de 30 en laissait deux languettes attrapées par le
        // déplacement, et le bouton ratait un clic sur deux à ces endroits.
        let corner: CGFloat = 40
        let topLeft     = point.x < corner && point.y > h - corner
        let topRight    = point.x > w - corner && point.y > h - corner
        let bottomRight = point.x > w - corner && point.y < corner
        return !(topLeft || topRight || bottomRight)
    }

    override func sendEvent(_ event: NSEvent) {
        switch event.type {
        case .leftMouseDown, .rightMouseDown:
            if !isKeyWindow { makeKey() }
            // Un mouseDown ne peut pas arriver PENDANT un vrai drag de poignée
            // (le bouton est déjà enfoncé) : si le verrou est encore là, c'est
            // qu'il est orphelin. On le libère avant de traiter le clic.
            if event.type == .leftMouseDown, lockedTopLeft != nil {
                onStaleDragLock?()
                lockedTopLeft = nil
            }
            if event.type == .leftMouseDown, isInGrabZone(event.locationInWindow) {
                grabMouseAnchor = NSEvent.mouseLocation
                grabOriginAnchor = frame.origin
                grabMoved = false
                GrammatixLog.log("drag", String(
                    format: "prise par le bord @top-left(%.0f,%.0f)",
                    frame.origin.x, frame.maxY))
                return   // rien d'interactif ici : on garde l'événement
            }

        case .leftMouseDragged:
            if let anchor = grabMouseAnchor {
                let now = NSEvent.mouseLocation
                let dx = now.x - anchor.x
                let dy = now.y - anchor.y
                // Deux points de tolérance : une main qui clique tremble un peu.
                if !grabMoved, abs(dx) < 2, abs(dy) < 2 { return }
                grabMoved = true
                setFrameOrigin(NSPoint(x: grabOriginAnchor.x + dx,
                                       y: grabOriginAnchor.y + dy))
                return
            }

        case .leftMouseUp:
            if grabMouseAnchor != nil {
                if grabMoved {
                    GrammatixLog.log("drag", String(
                        format: "déplacée de (%+.0f,%+.0f) → top-left(%.0f,%.0f)",
                        frame.origin.x - grabOriginAnchor.x,
                        frame.origin.y - grabOriginAnchor.y,
                        frame.origin.x, frame.maxY))
                }
                grabMouseAnchor = nil
                grabMoved = false
                return
            }

        default:
            break
        }
        super.sendEvent(event)
    }

    /// Fermeture demandée par Échap. Le contrôleur y branche son `dismiss()`
    /// complet : l'ancien `orderOut(nil)` direct contournait tout le teardown
    /// (moniteur de clics jamais retiré, stream jamais annulé, historique et
    /// progression jamais enregistrés, panel + view-model retenus en mémoire).
    var onEscape: (() -> Void)?

    // Escape closes the panel.
    override func cancelOperation(_ sender: Any?) {
        if let onEscape {
            onEscape()
        } else {
            orderOut(nil)
        }
    }
}
