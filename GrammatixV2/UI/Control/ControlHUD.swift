//
//  ControlHUD.swift
//  GrammatixV2
//
//  [CONTROL BETA] — LA PASTILLE QUI DIT QUAND RIEN NE SE PASSE.
//
//  TROIS ÉCHECS ÉTAIENT PARFAITEMENT SILENCIEUX (2026-08-09), et le journal du
//  jour en compte cinq occurrences en vingt minutes :
//
//    · aucun texte sélectionné (l'accessibilité ne rend rien, ⌘C non plus) ;
//    · aucune connexion configurée ;
//    · toutes les connexions ont échoué.
//
//  Dans les trois cas, l'anneau se referme et il ne se passe RIEN. Pas un mot,
//  pas un signe. L'utilisateur ne peut pas distinguer « je n'avais pas de
//  sélection » de « l'application est cassée », et sa seule réaction possible
//  est de recommencer — ce que le journal montre, trois fois d'affilée.
//
//  C'est le défaut le plus coûteux d'une fonction qui n'ouvre aucune fenêtre :
//  quand tout se passe bien, l'absence d'interface est une qualité ; quand rien
//  ne se passe, elle devient un mur. Cette pastille est la contrepartie
//  minimale — un mot, sous le curseur, une seconde et demie, puis plus rien.
//
//  Elle ne prend jamais le focus (`nonactivatingPanel`) et ne se clique pas :
//  la sélection de l'utilisateur dans l'app de devant doit survivre à son
//  apparition, sans quoi elle casserait précisément ce qu'elle vient signaler.
//

import AppKit
import SwiftUI

@MainActor
enum ControlHUD {

    /// Le ton du message, qui décide de l'icône et de la couleur. Trois niveaux
    /// suffisent : ce qui a marché, ce qui manque, ce qui a cassé.
    enum Kind {
        case info
        case warning
        case failure

        var symbol: String {
            switch self {
            case .info:    return "info.circle.fill"
            case .warning: return "exclamationmark.circle.fill"
            case .failure: return "xmark.octagon.fill"
            }
        }

        var tint: Color {
            switch self {
            case .info:    return .accentColor
            case .warning: return .orange
            case .failure: return .red
            }
        }
    }

    private static var panel: NSPanel?
    private static var dismissTask: Task<Void, Never>?

    /// Montre un message sous le curseur. Un second appel remplace le premier :
    /// deux pastilles empilées seraient illisibles, et la dernière est toujours
    /// celle qui compte.
    static func show(_ message: String, kind: Kind = .warning,
                     seconds: TimeInterval = 1.8) {
        hide()

        let view = ControlHUDView(message: message, kind: kind)
        let hosting = NSHostingView(rootView: view)
        hosting.layout()
        let size = hosting.fittingSize

        let panel = HUDPanel(contentRect: NSRect(origin: .zero, size: size))
        panel.contentView = hosting

        // SOUS LE CURSEUR, PAS DESSUS : le pointeur vient de relâcher un bouton
        // de l'anneau, et une pastille posée exactement là serait masquée par
        // la main. On la décale vers le bas, puis on la ramène dans l'écran.
        let mouse = NSEvent.mouseLocation
        var origin = NSPoint(x: mouse.x - size.width / 2, y: mouse.y - size.height - 22)
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) ?? NSScreen.main {
            let visible = screen.visibleFrame
            origin.x = min(max(origin.x, visible.minX + 8), visible.maxX - size.width - 8)
            origin.y = min(max(origin.y, visible.minY + 8), visible.maxY - size.height - 8)
        }
        panel.setFrameOrigin(origin)
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.12
            panel.animator().alphaValue = 1
        }
        self.panel = panel

        dismissTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            guard !Task.isCancelled else { return }
            fadeOut()
        }
    }

    static func hide() {
        dismissTask?.cancel()
        dismissTask = nil
        panel?.orderOut(nil)
        panel = nil
    }

    private static func fadeOut() {
        guard let panel else { return }
        self.panel = nil
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.22
            panel.animator().alphaValue = 0
        } completionHandler: {
            panel.orderOut(nil)
        }
    }
}

// MARK: - Le panneau

/// Non activant, sans ombre, transparent aux clics. Il ne doit RIEN prendre :
/// ni le focus, ni un clic, ni la sélection de l'app de devant.
private final class HUDPanel: NSPanel {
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
        ignoresMouseEvents = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

// MARK: - Le contenu

private struct ControlHUDView: View {
    let message: String
    let kind: ControlHUD.Kind

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: kind.symbol)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(kind.tint)
            Text(message)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.primary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(maxWidth: 320)
        // LE MÊME VERRE QUE L'ANNEAU ET QUE LA CARTE. La pastille appartient au
        // même geste : lui donner une autre matière la ferait lire comme une
        // alerte du système plutôt que comme une réponse de l'application.
        .background(.clear)
        .glassEffect(.clear.tint(Color(white: 0.12).opacity(0.28)),
                     in: Capsule())
        .fixedSize()
    }
}
