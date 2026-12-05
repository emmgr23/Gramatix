//
//  GlobalHotKeyMonitor.swift
//  Grammatix
//
//  Keyboard trigger based on HOLDING a shortcut (or a single modifier key) for a
//  configurable duration — instead of a single press. This preserves the user's
//  text selection (unlike a mouse click). Works two ways:
//    • Combo:        hold e.g. ⌥Space for N seconds.
//    • Single key:   hold e.g. the Right Option key for N seconds.
//  Uses NSEvent global+local monitors (requires Accessibility, already granted).
//

import AppKit

// (`TriggerMode` a été retiré le 2026-08-07 : la préférence qui le portait
//  n'était plus lue par personne — souris et clavier sont toujours armés
//  ensemble, voir ServiceContainer.applyTriggerSettings.)

@MainActor
final class GlobalHotKeyMonitor {

    /// Called when the shortcut/key has been held past `holdThreshold`.
    var onTrigger: (() -> Void)?

    var holdThreshold: TimeInterval = 0.5
    /// Virtual key code to watch (-1 = none). For a single-key trigger this is
    /// the physical modifier key (e.g. 61 = Right Option).
    var keyCode: Int = -1
    var modifiers: NSEvent.ModifierFlags = []
    /// True when the trigger is a held modifier with no regular key.
    var isModifierOnly: Bool = false

    private var monitors: [Any] = []
    private var timer: Timer?

    private var requiredMods: NSEvent.ModifierFlags {
        modifiers.intersection([.command, .option, .control, .shift])
    }

    func update(keyCode: Int, modifiers: NSEvent.ModifierFlags,
                isModifierOnly: Bool, holdThreshold: TimeInterval) {
        self.keyCode = keyCode
        self.modifiers = modifiers
        self.isModifierOnly = isModifierOnly
        self.holdThreshold = holdThreshold
    }

    func start() {
        stop()
        guard keyCode >= 0 else { return }
        let mask: NSEvent.EventTypeMask = [.keyDown, .keyUp, .flagsChanged]
        if let g = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] e in
            self?.handle(e)
        }) { monitors.append(g) }
        if let l = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { [weak self] e in
            self?.handle(e); return e
        }) { monitors.append(l) }
    }

    func stop() {
        cancelHold()
        monitors.forEach { NSEvent.removeMonitor($0) }
        monitors.removeAll()
    }

    // MARK: Private

    private func handle(_ event: NSEvent) {
        let mods = event.modifierFlags.intersection([.command, .option, .control, .shift])
        switch event.type {
        case .flagsChanged:
            if isModifierOnly {
                guard Int(event.keyCode) == keyCode else { return }
                // flagsChanged fires on both press and release of this physical key.
                if !requiredMods.isEmpty && mods.contains(requiredMods) {
                    beginHold()
                } else {
                    cancelHold()
                }
            } else {
                // Combo: releasing a required modifier cancels the pending trigger.
                if !mods.contains(requiredMods) { cancelHold() }
            }

        case .keyDown:
            if isModifierOnly {
                cancelHold()   // pressing a real key cancels a modifier-only hold
            } else if Int(event.keyCode) == keyCode, mods == requiredMods, !event.isARepeat {
                beginHold()
            }

        case .keyUp:
            if !isModifierOnly, Int(event.keyCode) == keyCode { cancelHold() }

        default:
            break
        }
    }

    private func beginHold() {
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: holdThreshold, repeats: false) { [weak self] _ in
            guard let self else { return }
            Task { @MainActor in
                self.timer = nil
                self.onTrigger?()
            }
        }
    }

    private func cancelHold() {
        timer?.invalidate()
        timer = nil
    }
}
