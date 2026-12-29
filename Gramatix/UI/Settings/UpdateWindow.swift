//
//  UpdateWindow.swift
//  Gramatix
//
//  LA PETITE FENÊTRE DE MISE À JOUR.
//
//  Portée de FenetreDeMiseAJour de Vigyl, à la demande d'emm le 29 décembre,
//  après son premier essai réel : « quand je fais bouton droit sur l'icône et
//  update, il me redirige dans les settings de l'application. Or, j'aimerais
//  qu'il y ait une fenêtre qui apparaisse, une petite fenêtre flottante qui
//  montre la mise à jour et la progression avec une barre ».
//
//  IL AVAIT RAISON, ET LA RAISON EST PLUS PROFONDE QU'UN GOÛT. Renvoyer vers
//  les réglages demande à la personne de retrouver, dans une page de réglages,
//  la chose qu'elle vient justement de demander. Pire, cette page n'existe que
//  dans la fenêtre principale, qui est une fenêtre de barre des menus : on
//  l'ouvre, elle recouvre le travail en cours, et la mise à jour se perd parmi
//  les cases à cocher. Une mise à jour est un moment, pas un réglage.
//
//  TOUS LES CHEMINS Y MÈNENT : le clic droit sur le crayon, et la carte des
//  réglages, qui reste en place pour qui s'y trouve déjà.
//
//  CE QU'ELLE MONTRE, ET RIEN D'AUTRE : ce qui arrive, à quelle version, ce
//  que ça pèse, où en est le travail, et comment l'arrêter. L'avancement est
//  une barre plutôt qu'un pourcentage seul, parce qu'une barre se lit du coin
//  de l'oeil pendant qu'on fait autre chose, ce qui est précisément la
//  situation.
//

import AppKit
import SwiftUI

@MainActor
final class UpdateWindow {

    static let shared = UpdateWindow()
    private var panel: NSPanel?

    func show() {
        let p = panel ?? make()
        panel = p
        if !p.isVisible {
            // Au tiers haut de l'écran où se trouve la souris, là où macOS pose
            // lui-même ses questions. Pas au centre : le centre est l'endroit du
            // travail, et cette fenêtre n'est pas le travail.
            let screen = NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? NSScreen.main
            if let zone = screen?.visibleFrame {
                p.setFrameTopLeftPoint(NSPoint(x: zone.midX - p.frame.width / 2,
                                               y: zone.maxY - zone.height * 0.22))
            }
        }
        NSApp.activate()
        p.makeKeyAndOrderFront(nil)
    }

    func hide() { panel?.orderOut(nil) }

    private func make() -> NSPanel {
        let controller = NSHostingController(rootView: UpdateWindowView(close: { UpdateWindow.shared.hide() }))
        controller.sizingOptions = .preferredContentSize
        // Sans ça macOS réserve la hauteur d'une barre de titre pourtant
        // invisible, et la fenêtre porte un vide en bas.
        controller.safeAreaRegions = []
        let p = NSPanel(contentViewController: controller)
        p.styleMask = [.titled, .fullSizeContentView]
        p.titleVisibility = .hidden
        p.titlebarAppearsTransparent = true
        p.isMovableByWindowBackground = true
        p.level = .floating
        p.hidesOnDeactivate = false
        p.isReleasedWhenClosed = false
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        p.layoutIfNeeded()
        return p
    }
}

// MARK: - Le contenu

private struct UpdateWindowView: View {

    let close: () -> Void
    @ObservedObject private var update = AppUpdate.shared

    var body: some View {
        HStack(alignment: .top, spacing: 18) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable().interpolation(.high)
                .frame(width: 60, height: 60)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 0) { content }
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 22)
        .padding(.top, 24)
        .padding(.bottom, 20)
        .frame(width: 440)
        // Échap ferme, SAUF pendant le travail : une fenêtre qui disparaît
        // pendant qu'elle remplace l'application laisse croire à un plantage.
        .onExitCommand {
            if case .running = update.state { return }
            close()
        }
    }

    @ViewBuilder private var content: some View {
        if update.checking {
            title(bt(BoardPhrase.updateLooking))
            ProgressView().progressViewStyle(.linear).padding(.top, 16)
            buttons {
                Button(bt(BoardPhrase.cancel)) { close() }.keyboardShortcut(.cancelAction)
            }
        } else {
            switch update.state {
            case .ready(let release): available(release)
            case .running(let step):  running(step)
            case .failed(let why):    stopped(why)
            case .idle:               nothing
            }
        }
    }

    // MARK: Une version attend

    @ViewBuilder private func available(_ release: AppUpdate.Release) -> some View {
        title(bt(BoardPhrase.updateReady).replacingOccurrences(of: "{v}", with: release.version))

        VStack(alignment: .leading, spacing: 3) {
            Text(ByteCountFormatter.string(fromByteCount: Int64(release.bytes), countStyle: .file))
                .font(.system(size: 13, weight: .medium))
            Text(bt(BoardPhrase.updateCurrent).replacingOccurrences(of: "{v}", with: AppUpdate.version))
                .font(.system(size: 12.5))
                .foregroundStyle(BoardStyle.dim)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.top, 8)

        if !release.notes.isEmpty {
            // Le texte de GitHub, tel quel : il vient d'ailleurs, il n'est ni
            // mis en forme ni rendu cliquable.
            ScrollView {
                Text(verbatim: release.notes)
                    .font(.system(size: 12.5))
                    .foregroundStyle(BoardStyle.dim)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
            }
            .frame(height: 120)
            .boardCard(10)
            .padding(.top, 14)
        }

        buttons {
            Link(bt(BoardPhrase.updateNotesPage), destination: release.page)
                .font(.system(size: 12))
            Button(bt(BoardPhrase.cancel)) { close() }.keyboardShortcut(.cancelAction)
            Button(bt(BoardPhrase.updateInstall)) { update.install() }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
        }
    }

    // MARK: Pendant

    @ViewBuilder private func running(_ step: AppUpdate.Step) -> some View {
        HStack(alignment: .firstTextBaseline) {
            title(bt(label(step)))
            Spacer(minLength: 12)
            Text(verbatim: "\(Int(update.progress * 100)) %")
                .font(.system(size: 13, weight: .medium).monospacedDigit())
                .foregroundStyle(BoardStyle.dim)
        }

        Capsule()
            .fill(Color.primary.opacity(0.1))
            .frame(height: 6)
            .overlay(alignment: .leading) {
                GeometryReader { geo in
                    Capsule()
                        .fill(Color.accentColor)
                        .frame(width: max(6, geo.size.width * update.progress))
                }
            }
            .animation(.linear(duration: 0.12), value: update.progress)
            .padding(.top, 14)
            .accessibilityElement()
            .accessibilityLabel(bt(label(step)))
            .accessibilityValue("\(Int(update.progress * 100)) %")

        buttons {
            // Plus d'arrêt possible une fois l'échange commencé : il tient en
            // un instant, et l'interrompre au milieu n'aurait pas de sens.
            Button(bt(BoardPhrase.cancel)) { update.cancel(); close() }
                .keyboardShortcut(.cancelAction)
                .disabled(step == .replacing)
                .opacity(step == .replacing ? 0.4 : 1)
        }
    }

    // MARK: Arrêtée

    @ViewBuilder private func stopped(_ why: String) -> some View {
        title(bt(BoardPhrase.updateStopped))
        // Le point final appartient à la phrase, pas à la raison : plusieurs
        // raisons finissent déjà par un point, et on lisait « remplacer.. ».
        detail(bt(BoardPhrase.updateNothingChanged)
                .replacingOccurrences(of: "{why}",
                                      with: why.hasSuffix(".") ? String(why.dropLast()) : why))
        buttons {
            Button(bt(BoardPhrase.close)) { close() }.keyboardShortcut(.cancelAction)
            Button(bt(BoardPhrase.updateRetry)) { update.install() }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
        }
    }

    // MARK: Rien à proposer

    @ViewBuilder private var nothing: some View {
        title(update.answer ?? bt(BoardPhrase.updateUpToDate))
        detail(bt(BoardPhrase.updateCurrent).replacingOccurrences(of: "{v}", with: AppUpdate.version))
        buttons {
            Button(bt(BoardPhrase.updateCheckNow)) { update.checkNow() }
            Button("OK") { close() }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
        }
    }

    // MARK: Les pièces

    private func label(_ step: AppUpdate.Step) -> BoardText {
        switch step {
        case .downloading: return BoardPhrase.updateDownloading
        case .checking:    return BoardPhrase.updateChecking
        case .replacing:   return BoardPhrase.updateReplacing
        }
    }

    private func title(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 15, weight: .semibold))
            .fixedSize(horizontal: false, vertical: true)
    }

    private func detail(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12.5))
            .foregroundStyle(BoardStyle.dim)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, 8)
    }

    private func buttons<B: View>(@ViewBuilder _ content: () -> B) -> some View {
        HStack(spacing: 10) { Spacer(); content() }.padding(.top, 20)
    }
}
