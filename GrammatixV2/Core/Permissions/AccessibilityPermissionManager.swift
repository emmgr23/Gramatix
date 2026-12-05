//
//  AccessibilityPermissionManager.swift
//  Grammatix
//
//  Detects and requests the Accessibility permission required for global event
//  monitoring and reading the selected text. Polls while untrusted so the UI
//  updates automatically the moment the user grants access in System Settings.
//

import AppKit
import ApplicationServices
import Combine

@MainActor
final class AccessibilityPermissionManager: ObservableObject {

    @Published private(set) var isTrusted: Bool = false

    private var pollTimer: Timer?

    init() {
        isTrusted = AXIsProcessTrusted()
        // Re-check whenever the app comes back to the foreground.
        NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
    }

    func refresh() {
        let trusted = AXIsProcessTrusted()
        if trusted != isTrusted { isTrusted = trusted }
        if trusted { stopPolling() }
    }

    /// Begin polling for the trust state (used while permission is missing).
    func beginPolling() {
        refresh()
        guard !isTrusted, pollTimer == nil else { return }
        pollTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
    }

    private func stopPolling() {
        pollTimer?.invalidate()
        pollTimer = nil
    }

    /// Returns the current trust state, optionally showing the system prompt.
    @discardableResult
    func promptIfNeeded() -> Bool {
        // `takeUnretainedValue` : cette constante globale n'est pas retenue par
        // l'appelant, `takeRetainedValue` la sur-libérait (sans crash parce
        // qu'une CFString constante est immortelle, mais c'était incorrect).
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true]
        let trusted = AXIsProcessTrustedWithOptions(options as CFDictionary)
        // Comparer avant d'écrire : sinon chaque `promptIfNeeded` publiait un
        // `objectWillChange` superflu même sans changement d'état.
        if trusted != isTrusted { isTrusted = trusted }
        if !trusted { beginPolling() }
        return trusted
    }

    /// Opens System Settings directly on the Accessibility pane.
    func openSystemSettings() {
        let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!
        NSWorkspace.shared.open(url)
        beginPolling()
    }
}
