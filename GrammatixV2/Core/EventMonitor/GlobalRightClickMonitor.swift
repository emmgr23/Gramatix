//
//  GlobalRightClickMonitor.swift
//  Grammatix
//
//  Detects a "long click" (right mouse button held past a threshold) anywhere
//  in the OS. A short click is ignored so normal behaviour still works.
//
//  (L'option « bouton gauche » et le moniteur local ont été retirés le
//  2026-08-07 : le gauche ne peut pas marcher — il ferait tomber la sélection —
//  et rien ne les utilisait plus. Voir la NOTE dans `start()` pour le local.)
//

import AppKit

@MainActor
final class GlobalRightClickMonitor {

    /// Called when the button has been held longer than `holdThreshold`.
    /// Provides the mouse location (screen coordinates, bottom-left origin) and
    /// the modifier keys held at that moment (⇧⌃⌥⌘) — used to open a specific
    /// card bound to that combination.
    var onLongRightClick: ((NSPoint, NSEvent.ModifierFlags) -> Void)?

    /// Hold duration before the panel is triggered.
    var holdThreshold: TimeInterval = 1.0

    private var globalDownMonitor: Any?
    private var globalUpMonitor: Any?
    private var dragGlobalMonitor: Any?
    private var holdTimer: Timer?
    private var holdStart: NSPoint = .zero
    /// Quand le maintien a commencé. Sert uniquement au journal : il permet de
    /// distinguer un clic droit ordinaire, qu'on ne veut PAS voir écrit à chaque
    /// fois, d'un maintien sincère qui a échoué de peu et qu'on veut voir.
    private var holdBegan: Date?
    /// Numéro de génération du maintien en cours. Le tir passe par un `Task`
    /// planifié APRÈS l'expiration du timer : un mouseUp traité entre les deux
    /// appelait `cancelHold()` sur un timer déjà consommé, et le panneau
    /// s'ouvrait quand même après le relâchement. Le Task vérifie que SA
    /// génération est encore la génération courante avant de tirer.
    private var holdGeneration = 0
    private var isRunning = false

    /// If the cursor moves more than this (points) during the hold, it's a drag
    /// (e.g. selecting text) and the trigger is cancelled.
    private let moveThreshold: CGFloat = 6

    func start() {
        guard !isRunning else { return }
        isRunning = true

        globalDownMonitor = NSEvent.addGlobalMonitorForEvents(matching: .rightMouseDown) { [weak self] _ in
            self?.beginHold()
        }
        globalUpMonitor = NSEvent.addGlobalMonitorForEvents(matching: .rightMouseUp) { [weak self] _ in
            self?.releaseHold()
        }
        // If the cursor is dragged while held (e.g. selecting text), cancel.
        dragGlobalMonitor = NSEvent.addGlobalMonitorForEvents(matching: .rightMouseDragged) { [weak self] _ in
            self?.handleDrag()
        }

        // `addGlobalMonitorForEvents` renvoie nil quand le système refuse
        // l'écoute globale. C'est un échec parfaitement silencieux : aucune
        // exception, aucun message, juste un déclencheur mort. On le dit.
        let ok = "down=\(globalDownMonitor != nil) up=\(globalUpMonitor != nil) drag=\(dragGlobalMonitor != nil)"
        GrammatixLog.trigger("mouse monitors installed — \(ok) threshold=\(holdThreshold)s")
        // NOTE: we intentionally do NOT install a *local* monitor. A local monitor
        // only receives events targeted at Grammatix's own windows (settings, the
        // floating panel). Triggering there is never wanted — and the resulting
        // empty Cmd+C capture makes macOS emit a system beep. The global monitors
        // above already cover every other app, which is where text is selected.
    }

    func stop() {
        isRunning = false
        cancelHold()
        [globalDownMonitor, globalUpMonitor, dragGlobalMonitor].forEach { token in
            if let token { NSEvent.removeMonitor(token) }
        }
        globalDownMonitor = nil
        globalUpMonitor = nil
        dragGlobalMonitor = nil
    }

    // MARK: Private

    private func beginHold() {
        cancelHold()
        holdStart = NSEvent.mouseLocation
        holdBegan = Date()
        let generation = holdGeneration
        holdTimer = Timer.scheduledTimer(withTimeInterval: holdThreshold, repeats: false) { [weak self] _ in
            guard let self else { return }
            Task { @MainActor in
                // Un mouseUp/drag a pu annuler le maintien entre l'expiration du
                // timer et l'exécution de ce Task : ne tirer que si le maintien
                // est toujours le maintien courant.
                guard self.holdGeneration == generation else { return }
                self.holdTimer = nil
                GrammatixLog.trigger("hold complete — firing")
                // The modifiers held RIGHT NOW (at fire time): holding ⇧ during
                // the long-press routes the trigger to the card bound to ⇧.
                self.onLongRightClick?(NSEvent.mouseLocation, NSEvent.modifierFlags)
            }
        }
    }

    /// Bouton relâché. Si le compte à rebours tournait encore, c'est un clic
    /// court : il ne déclenche rien, et on le dit pour que le journal distingue
    /// « relâché trop tôt » de « jamais reçu ».
    private func releaseHold() {
        logNearMiss("released")
        cancelHold()
    }

    /// N'écrit dans le journal que les maintiens qui ont dépassé la moitié du
    /// seuil. En dessous, c'est un clic droit normal : le noter remplirait le
    /// journal de bruit et noierait ce qu'on cherche vraiment.
    private func logNearMiss(_ what: String) {
        guard holdTimer != nil, let began = holdBegan else { return }
        let elapsed = Date().timeIntervalSince(began)
        guard elapsed > holdThreshold / 2 else { return }
        GrammatixLog.trigger(String(format: "%@ after %.2fs — threshold is %.2fs", what, elapsed, holdThreshold))
    }

    /// Cancels the pending trigger if the cursor has moved past the threshold —
    /// i.e. the user is dragging to select text, not holding in place.
    private func handleDrag() {
        guard holdTimer != nil else { return }
        let now = NSEvent.mouseLocation
        let dx = now.x - holdStart.x
        let dy = now.y - holdStart.y
        if (dx * dx + dy * dy) > (moveThreshold * moveThreshold) {
            logNearMiss("cursor moved")
            cancelHold()
        }
    }

    private func cancelHold() {
        holdGeneration &+= 1
        holdTimer?.invalidate()
        holdTimer = nil
    }
}
