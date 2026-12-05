//
//  TextCaptureService.swift
//  Grammatix
//
//  Reads the currently selected text from the frontmost app, and can replace
//  the selection. Strategy:
//    1. Accessibility (kAXSelectedTextAttribute) — preferred, no clipboard touch.
//    2. Synthesized Cmd+C via CGEvent — universal fallback. The user's clipboard
//       is saved and restored so we don't pollute their pasteboard history.
//

import AppKit
import ApplicationServices

@MainActor
final class TextCaptureService {

    /// The focused text element captured on the last read (used to write the
    /// replacement back via Accessibility, without touching focus or clipboard).
    private var lastFocusedElement: AXUIElement?
    /// The app that was frontmost when we captured (used for the paste fallback).
    private var lastSourceApp: NSRunningApplication?
    /// True when the source app is Chromium/Electron (it accepted the
    /// AXManualAccessibility switch). Such apps report AX text writes as `.success`
    /// but DON'T actually change the field, so we must replace by pasting instead.
    private var lastSourceIsChromium = false

    /// Point the next `replaceSelection` at whatever app is frontmost RIGHT NOW.
    /// Used by a card reopened from History (which never captured a selection, so
    /// it has no source app / focused element): the user selects text in another
    /// app, then hits ⇄. We fetch THAT app's focused text element (not the
    /// system-wide one, which may be our own panel) so the replacement can go
    /// through Accessibility — no ⌘V, no macOS beep — with paste as the fallback.
    func prepareExternalReplaceTarget() {
        lastFocusedElement = nil
        guard let front = NSWorkspace.shared.frontmostApplication,
              front.bundleIdentifier != Bundle.main.bundleIdentifier else { return }
        lastSourceApp = front
        lastSourceIsChromium = enableManualAccessibility(for: front)

        let appElement = AXUIElementCreateApplication(front.processIdentifier)
        var focused: AnyObject?
        if AXUIElementCopyAttributeValue(appElement, kAXFocusedUIElementAttribute as CFString, &focused) == .success,
           let element = focused,
           CFGetTypeID(element as CFTypeRef) == AXUIElementGetTypeID() {
            // Type vérifié avant le cast : une app tierce qui renvoie un autre
            // type CF pour kAXFocusedUIElement faisait crasher Grammatix.
            lastFocusedElement = (element as! AXUIElement)
        }
    }

    // MARK: Capture

    /// Garde de réentrance : `waitForPasteboardChange` fait tourner la RunLoop
    /// (jusqu'à ~1,1 s), pendant laquelle un second déclencheur peut arriver et
    /// réentrer la capture en plein milieu de la première (état
    /// `lastFocusedElement` / presse-papiers sauvegardé écrasés).
    private var captureInFlight = false

    /// `targetPid` (conversation mode): the app whose selection we want, so the
    /// synthesized ⌘C is posted straight to it even while our panel is key.
    func captureSelectedText(targetPid: pid_t? = nil) -> String? {
        guard !captureInFlight else {
            GrammatixLog.trigger("capture — ignored, a capture is already in flight")
            return nil
        }
        captureInFlight = true
        defer { captureInFlight = false }
        lastFocusedElement = nil
        lastSourceApp = NSWorkspace.shared.frontmostApplication
        // Ask Chromium/Electron apps (Claude, VS Code, Slack, Discord…) to expose
        // their accessibility tree so AX CAPTURE can work. Accepting the switch also
        // tells us it's Electron → we must PASTE (not AX-write) to replace.
        lastSourceIsChromium = enableManualAccessibility(for: lastSourceApp)

        if let viaAX = selectedTextViaAccessibility(), !viaAX.isEmpty {
            GrammatixLog.trigger("capture — via Accessibility (\(viaAX.count) chars)")
            return viaAX
        }
        return selectedTextViaCopy(targetPid: targetPid)
    }

    private func selectedTextViaAccessibility() -> String? {
        let system = AXUIElementCreateSystemWide()
        var focused: AnyObject?
        let fResult = AXUIElementCopyAttributeValue(system, kAXFocusedUIElementAttribute as CFString, &focused)
        guard fResult == .success, let element = focused,
              CFGetTypeID(element as CFTypeRef) == AXUIElementGetTypeID() else {
            GrammatixLog.trigger("capture — AX: no focused element (err \(fResult.rawValue)) → trying ⌘C")
            return nil
        }

        let axElement = element as! AXUIElement
        var value: AnyObject?
        let result = AXUIElementCopyAttributeValue(axElement,
                                                   kAXSelectedTextAttribute as CFString,
                                                   &value)
        guard result == .success, let text = value as? String else {
            GrammatixLog.trigger("capture — AX: element exposes no selected text (err \(result.rawValue)) → trying ⌘C")
            return nil
        }
        // Remember the element so we can write the replacement straight back.
        lastFocusedElement = axElement
        return text
    }

    private func selectedTextViaCopy(targetPid: pid_t? = nil) -> String? {
        let pasteboard = NSPasteboard.general
        let saved = savePasteboard(pasteboard)
        let previousChangeCount = pasteboard.changeCount

        // First ⌘C. If the pasteboard doesn't change, try ONCE more with a longer
        // window — a slow app, or a transient hiccup that used to require an app
        // restart, can miss the first attempt. The retry recovers it silently.
        sendCommandC(toPid: targetPid)
        var changed = waitForPasteboardChange(pasteboard, from: previousChangeCount, timeout: 0.5)
        if !changed {
            GrammatixLog.trigger("capture — ⌘C: no pasteboard change in 0.5s, retrying once")
            sendCommandC(toPid: targetPid)
            changed = waitForPasteboardChange(pasteboard, from: previousChangeCount, timeout: 0.6)
        }

        // Pasteboard never changed after two tries — nothing was copied, meaning
        // there was genuinely no selection (or the app never honored the copy).
        // Rien à restaurer : le presse-papiers est intact, et le réécrire à
        // l'identique incrémenterait changeCount deux fois pour rien (doublon
        // dans les gestionnaires de presse-papiers).
        guard changed else {
            GrammatixLog.trigger("capture — ⌘C produced nothing (no selection, or app didn't copy)")
            return nil
        }

        // If a file/folder was copied (e.g. right-clicking a Finder/desktop icon
        // selects it), this is NOT a text selection — don't show the panel.
        let types = pasteboard.types ?? []
        let fileTypes: [NSPasteboard.PasteboardType] = [
            .fileURL,
            NSPasteboard.PasteboardType("NSFilenamesPboardType"),
            NSPasteboard.PasteboardType("public.file-url")
        ]
        if types.contains(where: { fileTypes.contains($0) }) {
            GrammatixLog.trigger("capture — a file/folder was selected, not text")
            restorePasteboard(pasteboard, items: saved)
            return nil
        }

        let copied = pasteboard.string(forType: .string)
        restorePasteboard(pasteboard, items: saved)
        if let copied, !copied.isEmpty {
            GrammatixLog.trigger("capture — via ⌘C (\(copied.count) chars)")
        } else {
            GrammatixLog.trigger("capture — pasteboard changed but held no text")
        }
        return copied
    }

    /// Poll the pasteboard until its changeCount moves or the timeout elapses.
    /// DEUX MILLISECONDES, PAS VINGT (2026-09-23).
    ///
    /// Cette boucle attend que l'application d'en face ait répondu au ⌘C. Elle
    /// interrogeait le presse-papiers toutes les VINGT millisecondes : une
    /// application qui copie en 5 ms était donc découverte 20 ms plus tard, et
    /// le pas de vingt s'ajoutait à chaque tour. Mesuré sur le journal du
    /// 23 septembre : 382 ms entre le ⌘C et le texte obtenu, pour un
    /// presse-papiers qui avait presque certainement changé en moins de 50.
    ///
    /// `changeCount` se lit directement auprès du serveur de presse-papiers,
    /// sans passer par la boucle d'exécution : on peut donc interroger beaucoup
    /// plus souvent sans rien bloquer de plus. On garde malgré tout un tour de
    /// boucle d'exécution, court, pour que l'application reste vivante pendant
    /// l'attente.
    private func waitForPasteboardChange(_ pb: NSPasteboard, from previous: Int,
                                         timeout: TimeInterval) -> Bool {
        let started = Date()
        let deadline = started.addingTimeInterval(timeout)
        while pb.changeCount == previous && Date() < deadline {
            RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.002))
        }
        let changed = pb.changeCount != previous
        GrammatixLog.trigger(String(
            format: "capture — presse-papiers %@ après %.0f ms",
            changed ? "changé" : "INCHANGÉ", Date().timeIntervalSince(started) * 1000))
        return changed
    }

    // MARK: Replace

    func replaceSelection(with newText: String) {
        // 1. Preferred: write the new text straight into the captured element via
        //    Accessibility. No focus change, no clipboard, no system beep — and it
        //    works even while our panel is the key window. BUT web browsers
        //    (Brave/Chrome/Safari…) and Electron apps return .success from this call
        //    WITHOUT actually changing the field, which would silently swallow the
        //    replace. So we skip Accessibility for browsers and paste instead.
        if !isBrowser(lastSourceApp), !lastSourceIsChromium, let element = lastFocusedElement {
            var settable: DarwinBoolean = false
            AXUIElementIsAttributeSettable(element, kAXSelectedTextAttribute as CFString, &settable)
            if settable.boolValue {
                let status = AXUIElementSetAttributeValue(
                    element, kAXSelectedTextAttribute as CFString, newText as CFString)
                if status == .success {
                    GrammatixLog.trigger("replace — via Accessibility")
                    return
                }
            }
        }

        // 2. Fallback: paste into the source app. A synthesized Cmd+V lands in
        //    whatever app is frontmost, so we must first bring the SOURCE app back
        //    to the front and *wait until it is actually active* before pasting —
        //    otherwise the keystroke goes nowhere (or into our own panel).
        let pasteboard = NSPasteboard.general
        let saved = savePasteboard(pasteboard)
        Clipboard.write(newText, reason: "replace — temporary, restored after the paste")
        // changeCount du contenu QUE NOUS avons écrit : la restauration ne doit
        // avoir lieu que si le presse-papiers le contient encore. Si l'utilisateur
        // (ou une autre app) a copié autre chose entre-temps, restaurer écraserait
        // SA copie.
        let ourChangeCount = pasteboard.changeCount

        let app = lastSourceApp
        app?.activate(options: [.activateAllWindows])

        let deadline = Date().addingTimeInterval(0.6)
        func pasteWhenReady() {
            let ready = (app?.isActive ?? true) || Date() >= deadline
            guard ready else {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) { pasteWhenReady() }
                return
            }
            // Post ⌘V STRAIGHT to the source app's process — not session-wide.
            // Session-wide lands in whatever window is key, which may be our own
            // floating panel (→ no text field → macOS beep, nothing pasted). This
            // is the same fix that stopped the beep for ⌘C in conversation mode.
            let pid = app?.processIdentifier
            self.sendCommandV(toPid: pid)
            GrammatixLog.trigger("replace — via paste to pid \(pid.map(String.init) ?? "?") (app active=\(app?.isActive ?? false))")
            // 0,6 s et non 0,35 : une app lourde (ou une machine chargée) qui
            // met plus longtemps à traiter le ⌘V lisait le presse-papiers déjà
            // restauré et collait l'ANCIEN contenu au lieu du texte corrigé.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                guard pasteboard.changeCount == ourChangeCount else { return }
                self.restorePasteboard(pasteboard, items: saved)
            }
        }
        // Give the activation one runloop tick to start, then poll.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { pasteWhenReady() }
    }

    /// Whether the source app is a web browser (Accessibility text replacement is
    /// unreliable there — we must paste instead).
    private func isBrowser(_ app: NSRunningApplication?) -> Bool {
        guard let id = app?.bundleIdentifier?.lowercased() else { return false }
        let known: Set<String> = [
            "com.brave.browser", "com.google.chrome", "com.google.chrome.canary",
            "com.microsoft.edgemac", "company.thebrowser.browser", "com.apple.safari",
            "com.apple.safaritechnologypreview", "org.mozilla.firefox",
            "com.operasoftware.opera", "com.vivaldi.vivaldi",
            "ru.yandex.desktop.yandex-browser", "com.thebrowser.dia"
        ]
        if known.contains(id) { return true }
        return id.contains("browser") || id.contains("chrome") || id.contains("chromium")
    }

    /// Chromium/Electron apps keep their accessibility tree switched off until an
    /// assistive client explicitly asks for it. Setting `AXManualAccessibility`
    /// (true) on the app element turns it on, so `AXFocusedUIElement` /
    /// `AXSelectedText` start returning real values instead of failing with
    /// -25212. Harmless on native apps that don't recognise the attribute.
    /// Returns true if the app ACCEPTED the switch — i.e. it's Chromium/Electron.
    @discardableResult
    private func enableManualAccessibility(for app: NSRunningApplication?) -> Bool {
        guard let pid = app?.processIdentifier,
              app?.bundleIdentifier != Bundle.main.bundleIdentifier else { return false }
        let appElement = AXUIElementCreateApplication(pid)
        let status = AXUIElementSetAttributeValue(appElement,
                                                  "AXManualAccessibility" as CFString, kCFBooleanTrue)
        return status == .success
    }

    // MARK: Keystroke synthesis

    private func sendCommandC(toPid pid: pid_t? = nil) { postKey(keyCode: 0x08, toPid: pid) } // 'c'
    private func sendCommandV(toPid pid: pid_t? = nil) { postKey(keyCode: 0x09, toPid: pid) } // 'v'

    /// With `toPid`, the key chord is delivered STRAIGHT to that process —
    /// bypassing the key window. Essential while our floating panel is key
    /// (conversation mode): a session-tap ⌘C would land in the panel and beep.
    private func postKey(keyCode: CGKeyCode, toPid pid: pid_t? = nil) {
        guard let source = CGEventSource(stateID: .combinedSessionState) else { return }
        let down = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true)
        down?.flags = .maskCommand
        let up = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: false)
        up?.flags = .maskCommand
        if let pid {
            down?.postToPid(pid)
            up?.postToPid(pid)
        } else {
            down?.post(tap: .cghidEventTap)
            up?.post(tap: .cghidEventTap)
        }
    }

    // MARK: Pasteboard preservation

    private func savePasteboard(_ pb: NSPasteboard) -> [[String: Data]] {
        pb.pasteboardItems?.map { item in
            var dict: [String: Data] = [:]
            for type in item.types {
                if let data = item.data(forType: type) {
                    dict[type.rawValue] = data
                }
            }
            return dict
        } ?? []
    }

    private func restorePasteboard(_ pb: NSPasteboard, items: [[String: Data]]) {
        pb.clearContents()
        let restored: [NSPasteboardItem] = items.map { dict in
            let item = NSPasteboardItem()
            for (type, data) in dict {
                item.setData(data, forType: NSPasteboard.PasteboardType(type))
            }
            return item
        }
        if !restored.isEmpty { pb.writeObjects(restored) }
    }
}
