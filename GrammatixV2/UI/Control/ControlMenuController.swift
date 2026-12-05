//
//  ControlMenuController.swift
//  GrammatixV2
//
//  [CONTROL BETA] — L'INVOCATION DU MENU CIRCULAIRE.
//
//  Surveille les touches de modification (flagsChanged, global + local) et
//  montre/cache l'anneau selon le mode choisi :
//
//    MAINTIEN — le menu apparaît sous le curseur dès que la combinaison est
//    tenue, et disparaît au relâchement. Si un bouton est SURVOLÉ au moment
//    du relâchement, il se déclenche (le geste BetterTouchTool : tenir,
//    glisser, lâcher). Un clic pendant le maintien déclenche aussi.
//
//    BASCULE — une pression sur la combinaison montre le menu, la suivante
//    le cache. Échap ou un clic dans une autre app le cachent aussi.
//
//  Le panneau est non-activant : l'app de devant garde le focus et sa
//  sélection, condition pour que la capture de texte fonctionne à l'exécution
//  de l'action.
//

import AppKit
import SwiftUI

@MainActor
final class ControlMenuController {

    private let store: ControlMenuStore
    private let appLanguage: () -> String

    /// ON CAPTURE À L'OUVERTURE DE L'ANNEAU, PAS AU RELÂCHEMENT (2026-08-09).
    ///
    /// La capture coûtait entre vingt millisecondes et UNE SECONDE ET DEMIE, et
    /// elle était payée après le geste, donc en pleine attente. Le chemin
    /// d'accessibilité est instantané, mais quand l'application de devant
    /// n'expose pas sa sélection on retombe sur ⌘C : une demi-seconde d'attente
    /// du presse-papiers, plus une seconde de seconde tentative. Le journal du
    /// 9 août en compte cinq occurrences.
    ///
    /// Or entre l'apparition de l'anneau et le choix d'un bouton, l'utilisateur
    /// passe une à deux secondes à viser. C'est du temps déjà perdu : la capture
    /// s'y glisse entièrement et devient gratuite. Le geste ne raccourcit pas,
    /// il cesse simplement d'attendre après lui-même.
    ///
    /// Bénéfice secondaire, aussi utile que le premier : on sait AVANT d'ouvrir
    /// l'anneau qu'il n'y a rien à traiter. Plutôt que de laisser choisir un
    /// bouton pour ne rien faire, on l'annonce tout de suite.
    var onCapture: (() -> String?)?

    /// Branché par ServiceContainer : exécute l'action sur le texte capturé.
    var onAction: ((ControlAction, String) -> Void)?

    /// Le texte saisi à l'ouverture de l'anneau, en attente de son action.
    private var capturedText: String?

    private var panel: NSPanel?
    private var hoveredIndex: Int?
    private var wasMatched = false
    private var flagMonitors: [Any] = []
    private var outsideClickMonitor: Any?

    /// Les modificateurs qu'on sait comparer proprement.
    private static let relevant = ControlShortcut.relevantModifiers

    init(store: ControlMenuStore, appLanguage: @escaping () -> String) {
        self.store = store
        self.appLanguage = appLanguage
    }

    func start() {
        stop()
        // ON ÉCOUTE AUSSI LES TOUCHES, PLUS SEULEMENT LES MODIFICATEURS.
        //
        // Le raccourci enregistré peut désormais contenir une touche ordinaire
        // (⌥⌘K), auquel cas c'est son appui qui ouvre l'anneau et son
        // relâchement qui déclenche le bouton survolé. Les combinaisons de
        // modificateurs seuls gardent exactement leur ancien comportement, sur
        // les mêmes événements qu'avant.
        //
        // NOTE : un moniteur global OBSERVE, il n'intercepte pas. Une
        // combinaison contenant une touche ordinaire parvient donc AUSSI à
        // l'application de devant. C'est la raison pour laquelle une
        // combinaison de modificateurs seuls reste le choix le plus propre, et
        // ce que l'onglet suggère.
        let mask: NSEvent.EventTypeMask = [.flagsChanged, .keyDown, .keyUp]
        if let global = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] event in
            let snapshot = EventSnapshot(event)
            Task { @MainActor [weak self] in self?.handle(snapshot) }
        }) { flagMonitors.append(global) }
        let local = NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self] event in
            let snapshot = EventSnapshot(event)
            Task { @MainActor [weak self] in self?.handle(snapshot) }
            return event
        }
        if let local { flagMonitors.append(local) }
        let shortcut = ControlShortcut.describe(
            NSEvent.ModifierFlags(rawValue: store.settings.modifiersRaw),
            key: store.settings.keyCode)
        GrammatixLog.trigger("[control] monitors armed — shortcut \(shortcut.isEmpty ? "none" : shortcut), mode \(store.settings.toggleMode ? "toggle" : "hold"), enabled \(store.settings.enabled)")
    }

    /// CE QU'ON RETIENT D'UN ÉVÉNEMENT, ET RIEN DE PLUS.
    ///
    /// `NSEvent` n'est pas `Sendable` : le passer tel quel dans le `Task` qui
    /// rejoint l'acteur principal serait une promesse qu'on ne peut pas tenir.
    /// On en extrait les trois valeurs utiles à l'instant où l'événement
    /// arrive, sur le fil qui le livre.
    private struct EventSnapshot {
        let type: NSEvent.EventType
        let modifiers: NSEvent.ModifierFlags
        let keyCode: Int
        let isARepeat: Bool

        init(_ event: NSEvent) {
            type = event.type
            modifiers = event.modifierFlags
            keyCode = Int(event.keyCode)
            // `isARepeat` lève une exception sur un événement qui n'est pas une
            // frappe : on ne le lit que là où il existe.
            isARepeat = (event.type == .keyDown || event.type == .keyUp)
                ? event.isARepeat : false
        }
    }

    func stop() {
        flagMonitors.forEach { NSEvent.removeMonitor($0) }
        flagMonitors = []
        hide()
    }

    // MARK: - La logique des modificateurs

    private func handle(_ event: EventSnapshot) {
        let settings = store.settings
        guard settings.enabled else {
            if panel != nil { hide() }
            wasMatched = false
            return
        }
        let required = NSEvent.ModifierFlags(rawValue: settings.modifiersRaw)
            .intersection(Self.relevant)
        let key = settings.keyCode
        // Pas de raccourci enregistré : rien ne peut l'invoquer, et surtout on
        // ne veut pas qu'un raccourci vide « corresponde » à tout.
        guard !(required.isEmpty && key < 0) else { return }
        let current = event.modifiers.intersection(Self.relevant)
        let modifiersMatch = current.isSuperset(of: required)

        if key >= 0 {
            handleKeyShortcut(event, key: key, modifiersMatch: modifiersMatch,
                              toggleMode: settings.toggleMode)
        } else {
            handleModifierShortcut(matched: modifiersMatch,
                                   isFlagsChange: event.type == .flagsChanged,
                                   toggleMode: settings.toggleMode)
        }
    }

    /// Modificateurs SEULS : le comportement d'origine, inchangé. On ne réagit
    /// qu'aux changements de modificateurs — une frappe ordinaire ne doit ni
    /// ouvrir ni fermer l'anneau.
    private func handleModifierShortcut(matched: Bool, isFlagsChange: Bool,
                                        toggleMode: Bool) {
        guard isFlagsChange else { return }
        defer { wasMatched = matched }

        if toggleMode {
            // Front montant seulement : tenir la combinaison ne rebascule pas.
            if matched, !wasMatched {
                panel == nil ? show() : hide()
            }
        } else {
            // Front montant uniquement : si show() a refusé (aucune action
            // configurée), tenir la combinaison ne doit pas retenter — et
            // re-journaliser — à chaque événement de modificateurs.
            if matched, !wasMatched, panel == nil {
                show()
            } else if !matched, panel != nil {
                fireHovered()
            }
        }
    }

    /// Raccourci AVEC une touche ordinaire. L'appui de la touche ouvre, son
    /// relâchement déclenche — et lâcher un modificateur avant la touche
    /// déclenche aussi, parce que c'est ce que fait la main : on relâche tout
    /// ensemble, et l'ordre exact des événements ne doit pas décider du sort du
    /// geste.
    private func handleKeyShortcut(_ event: EventSnapshot, key: Int,
                                   modifiersMatch: Bool, toggleMode: Bool) {
        switch event.type {
        case .keyDown:
            guard event.keyCode == key, modifiersMatch, !event.isARepeat else { return }
            if toggleMode {
                panel == nil ? show() : hide()
            } else if panel == nil {
                show()
            }

        case .keyUp:
            guard !toggleMode, event.keyCode == key, panel != nil else { return }
            fireHovered()

        case .flagsChanged:
            guard !toggleMode, !modifiersMatch, panel != nil else { return }
            fireHovered()

        default:
            break
        }
    }

    /// Fermer l'anneau et exécuter le bouton survolé, s'il y en a un. C'est le
    /// geste BetterTouchTool : tenir, glisser, lâcher.
    private func fireHovered() {
        let chosen = hoveredIndex.flatMap { index -> ControlAction? in
            let slots = store.slots
            return slots.indices.contains(index) ? slots[index] : nil
        }
        hide()
        if let chosen {
            GrammatixLog.trigger("[control] released over \(chosen.id) — running it")
            run(chosen)
        }
    }

    // MARK: - Le panneau

    private func show() {
        hide()
        hoveredIndex = nil

        // LA CAPTURE D'ABORD, ET ELLE PEUT REFUSER L'OUVERTURE. Un anneau qui
        // s'ouvre sur une page sans sélection ne peut rien faire : le montrer
        // quand même, c'est laisser viser un bouton pour rien, puis expliquer
        // après coup. On le dit avant.
        capturedText = onCapture?()
        let hasText = !(capturedText ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        guard hasText else {
            GrammatixLog.trigger("[control] no text selection at summon — ring not shown")
            return
        }
        let style = store.style
        let slots = store.slots
        // LE PANNEAU EST DIMENSIONNÉ PAR LA GÉOMÉTRIE, PAS PAR UNE CONSTANTE.
        //
        // `preferredSide` rend le côté qui contient l'anneau le plus serré
        // VALIDE (boutons non jointifs, titre dégagé) plus une réserve pour la
        // course du curseur d'écartement. Un côté fixe rognait l'anneau dès
        // qu'on montait le nombre ou la taille des boutons — et forçait alors
        // `resolve` à rapetisser les boutons, donnant l'impression que le
        // curseur de taille ne servait à rien.
        let side = min(620, ControlMenuLayout.preferredSide(
            count: slots.count, buttonSize: style.buttonSize))
        guard slots.contains(where: { $0 != nil }) else {
            GrammatixLog.trigger("[control] menu invoked but no action configured — nothing to show")
            return
        }

        let root = ControlMenuView(
            slots: slots,
            appLanguage: appLanguage(),
            style: style,
            isPreview: false,
            onHoverChange: { [weak self] index in
                Task { @MainActor [weak self] in self?.hoveredIndex = index }
            },
            onActivate: { [weak self] index in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    let slots = self.store.slots
                    guard slots.indices.contains(index), let action = slots[index] else { return }
                    self.hide()
                    GrammatixLog.trigger("[control] clicked \(action.id) — running it")
                    self.run(action)
                }
            }
        )

        let panel = ControlOverlayPanel(
            contentRect: NSRect(x: 0, y: 0, width: side, height: side))
        panel.onEscape = { [weak self] in self?.hide() }
        let hosting = NSHostingView(rootView: root)
        hosting.frame = NSRect(x: 0, y: 0, width: side, height: side)
        panel.contentView = hosting

        // Centré sous le curseur, ramené dans l'écran s'il déborde.
        let mouse = NSEvent.mouseLocation
        var origin = NSPoint(x: mouse.x - side / 2, y: mouse.y - side / 2)
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) ?? NSScreen.main {
            let visible = screen.visibleFrame
            origin.x = min(max(origin.x, visible.minX + 4), visible.maxX - side - 4)
            origin.y = min(max(origin.y, visible.minY + 4), visible.maxY - side - 4)
        }
        panel.setFrameOrigin(origin)
        panel.orderFrontRegardless()
        self.panel = panel

        // Un clic dans une AUTRE app referme le menu (mode bascule surtout).
        outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown]
        ) { [weak self] _ in
            Task { @MainActor [weak self] in self?.hide() }
        }
        GrammatixLog.trigger("[control] menu shown at (\(Int(mouse.x)), \(Int(mouse.y))) — \(slots.compactMap { $0 }.count) action(s)")
    }

    /// Exécuter avec le texte saisi à l'ouverture. Le repli n'est pas
    /// décoratif : en mode bascule, l'anneau peut rester ouvert le temps que la
    /// sélection change sous lui, et une capture périmée serait pire qu'une
    /// capture tardive.
    private func run(_ action: ControlAction) {
        let text = capturedText ?? onCapture?()
        guard let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            GrammatixLog.trigger("[control] no text selection — action \(action.id) ignored")
            return
        }
        onAction?(action, text)
    }

    private func hide() {
        if let monitor = outsideClickMonitor {
            NSEvent.removeMonitor(monitor)
            outsideClickMonitor = nil
        }
        hoveredIndex = nil
        capturedText = nil
        panel?.orderOut(nil)
        panel = nil
    }
}

// MARK: - Le panneau non-activant

private final class ControlOverlayPanel: NSPanel {

    var onEscape: (() -> Void)?

    init(contentRect: NSRect) {
        super.init(contentRect: contentRect,
                   styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isFloatingPanel = true
        level = .popUpMenu
        becomesKeyOnlyIfNeeded = true
        hidesOnDeactivate = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isMovableByWindowBackground = false
        acceptsMouseMovedEvents = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func cancelOperation(_ sender: Any?) { onEscape?() }
}
