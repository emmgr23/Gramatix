//
//  UpdateGlow.swift
//  Gramatix
//
//  L'ICÔNE DE LA BARRE QUAND UNE VERSION ATTEND.
//
//  Portée de `Vigyl/Noyau/LueurDeMiseAJour.swift`, à la demande d'emm le 28/12 :
//  « s'il y en a une disponible, il faudrait que le bouton clignote violet et
//  rose, doucement. Pas rapidement, mais doucement ».
//
//  DOUCEMENT, ET C'EST UNE DURÉE, PAS UNE INTENTION. Chaque couleur est tenue
//  1,8 s, puis quatre teintes de passage de 0,18 s glissent vers l'autre : un
//  cycle complet dure un peu plus de cinq secondes. Assez lent pour qu'on le
//  remarque sans le subir, assez visible pour qu'on finisse par cliquer.
//
//  TROIS ÉCONOMIES, ET CHACUNE A SA RAISON.
//
//    1. LES IMAGES SONT DESSINÉES UNE FOIS, pas à chaque battement : dix
//       images pour tout le cycle, gardées en mémoire. Redessiner une icône de
//       barre vingt fois par seconde réveillerait le processeur pour rien.
//
//    2. ÉCRAN ÉTEINT, RIEN NE SE DESSINE. La boucle vérifie l'état de
//       l'affichage avant chaque image : une animation que personne ne voit
//       est de la batterie jetée.
//
//    3. « RÉDUIRE LES ANIMATIONS » EST RESPECTÉ. Quand le réglage
//       d'accessibilité est actif, l'icône prend la première couleur et ne
//       bouge plus. Une icône qui pulse est exactement ce que ce réglage
//       existe pour éteindre.
//

import AppKit
import SwiftUI

@MainActor
enum UpdateGlow {

    /// 1,8 s par couleur, puis quatre teintes de passage de 0,18 s.
    private static let hold = 1.8
    private static let fade = 0.18
    private static let steps = 4

    /// Le rose et le violet, posés ici et nulle part ailleurs.
    private static let colours: [Color] = [
        Color(red: 0.98, green: 0.36, blue: 0.68),
        Color(red: 0.58, green: 0.36, blue: 0.98),
    ]

    private static var cached: [Bool: [NSImage]] = [:]

    /// Le réglage d'accessibilité « réduire les animations ».
    static var still: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    /// Où en est le cycle à cet instant, et quand vient la teinte suivante.
    /// Dix rangs : une couleur, quatre passages, l'autre couleur, quatre
    /// passages. Le temps est lu à l'horloge plutôt que compté, pour que rien
    /// ne dérive après une mise en veille.
    static func rank(_ date: Date) -> (rank: Int, next: Date) {
        if still { return (0, date.addingTimeInterval(60)) }
        let half = hold + Double(steps) * fade
        let seconds = date.timeIntervalSinceReferenceDate
        let turns = (seconds / half).rounded(.down)
        let inside = seconds - turns * half
        let step = inside < hold ? 0 : min(steps, 1 + Int((inside - hold) / fade))
        // Un millième de plus : sans lui, un réveil pile sur la limite relirait
        // le même rang et la boucle tournerait à vide.
        return (Int(turns.truncatingRemainder(dividingBy: 2)) * (steps + 1) + step,
                date.addingTimeInterval(hold + Double(step) * fade - inside + 0.001))
    }

    static func tint(_ rank: Int) -> Color {
        let (which, step) = rank.quotientAndRemainder(dividingBy: steps + 1)
        return colours[which].mix(with: colours[1 - which], by: Double(step) / Double(steps + 1))
    }

    /// Les images du cycle, dessinées une fois par apparence de la barre.
    static func images(dark: Bool) -> [NSImage] {
        if let kept = cached[dark] { return kept }
        let made = (0..<2 * (steps + 1)).compactMap { rank -> NSImage? in
            // 15 points dans 18 : la taille et la place de l'icône ordinaire,
            // pour que la barre ne bouge pas quand la lueur commence.
            let view = Image(systemName: "pencil.line")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(tint(rank))
                .frame(width: 18, height: 18)
            let renderer = ImageRenderer(content: view)
            renderer.scale = 2
            guard let cg = renderer.cgImage else { return nil }
            let image = NSImage(cgImage: cg, size: NSSize(width: 18, height: 18))
            // PAS UN GABARIT : un gabarit serait repeint en noir ou en blanc
            // par la barre, et la couleur, qui est tout l'intérêt, disparaîtrait.
            image.isTemplate = false
            return image
        }
        cached[dark] = made
        return made
    }

    /// Déroule le cycle jusqu'à l'annulation.
    static func run(dark: Bool, show: @escaping (NSImage) -> Void) async {
        let frames = images(dark: dark)
        guard !frames.isEmpty else { return }
        while !Task.isCancelled {
            if CGDisplayIsAsleep(CGMainDisplayID()) != 0 {
                do { try await Task.sleep(for: .seconds(5)) } catch { return }
                continue
            }
            let (rank, next) = rank(.now)
            show(frames[min(rank, frames.count - 1)])
            do {
                try await Task.sleep(for: .seconds(max(0.02, next.timeIntervalSinceNow)))
            } catch { return }
        }
    }
}
