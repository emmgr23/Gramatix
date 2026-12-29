//
//  OnboardingGesture.swift
//  Gramatix
//
//  LA LEÇON DU GESTE.
//
//  Tout le produit tient dans un geste : sélectionner, maintenir le bouton
//  droit, lire la carte. Il était pourtant enseigné en une phrase grise, sur le
//  dernier écran du tutoriel, là où personne ne lit plus. Le 29 décembre emm l'a
//  dit sans détour : « je crois que je l'ai marqué nulle part ». Il avait
//  raison, et c'est un défaut sérieux. Une fonction qui n'ouvre aucune fenêtre
//  tant qu'on ne la déclenche pas doit apprendre son déclenchement mieux que
//  n'importe quelle autre.
//
//  MONTRER PLUTÔT QU'ÉCRIRE. Trois temps bouclés, lents, sous les yeux : le
//  texte se surligne, l'anneau se referme autour du curseur, la carte monte.
//  Les trois lignes de texte à côté s'allument au rythme de la scène, si bien
//  qu'on peut comprendre en regardant, en lisant, ou dans les deux sens.
//
//  LA DURÉE AFFICHÉE EST LA VRAIE. L'ancien texte annonçait « about a second »
//  alors que le réglage d'usine est à 0,3 s : on apprenait au nouvel arrivant à
//  maintenir trois fois trop longtemps, puis à douter. La valeur vient
//  maintenant des réglages, et suit le curseur si on la change.
//
//  « RÉDUIRE LES ANIMATIONS » MONTRE LA FIN. Le réglage d'accessibilité fige la
//  scène sur son troisième temps, celui où la carte est là : c'est l'image qui
//  porte le sens. Une leçon qu'on éteint ne doit pas devenir une leçon vide.
//

import SwiftUI

struct OnboardingGesture: View {

    /// La durée de maintien réellement réglée, en secondes.
    let holdSeconds: Double

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var phase = 0

    /// Le temps d'un temps. 1,3 s se suit à l'oeil sans donner envie de partir.
    private let beat = 1.3

    var body: some View {
        VStack(spacing: 24) {
            stage
            steps
        }
        .frame(maxWidth: .infinity)
        .task {
            guard !reduceMotion else { phase = 2; return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(beat))
                guard !Task.isCancelled else { return }
                withAnimation(.easeInOut(duration: 0.5)) { phase = (phase + 1) % 4 }
            }
        }
    }

    // MARK: La scène

    private var stage: some View {
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color.primary.opacity(0.035))
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08))

            // Les deux lignes de faux texte, dont la première se surligne.
            VStack(alignment: .leading, spacing: 9) {
                ZStack(alignment: .leading) {
                    line(width: 214)
                    Capsule()
                        .fill(Color.accentColor.opacity(0.32))
                        .frame(width: phase >= 1 ? 214 : 0, height: 10)
                }
                line(width: 136)
            }
            .offset(x: 26, y: 28)

            // Le curseur, et l'anneau qui se referme pendant le maintien.
            ZStack {
                Circle()
                    .trim(from: 0, to: phase >= 2 ? 1 : 0)
                    .stroke(Color.accentColor, style: .init(lineWidth: 2.5, lineCap: .round))
                    .frame(width: 30, height: 30)
                    .rotationEffect(.degrees(-90))
                    .opacity(phase >= 1 ? 1 : 0)
                Image(systemName: "cursorarrow.rays")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(.primary.opacity(0.75))
            }
            .offset(x: 196, y: 24)

            // La carte, qui monte quand l'anneau s'est refermé.
            HStack(spacing: 8) {
                Image(systemName: "checkmark.seal.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(.green)
                VStack(alignment: .leading, spacing: 4) {
                    line(width: 112, opacity: 0.22)
                    line(width: 78, opacity: 0.14)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 11)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.07))
            }
            .shadow(color: .black.opacity(0.18), radius: 10, y: 4)
            .offset(x: 150, y: phase >= 3 ? 74 : 92)
            .opacity(phase >= 3 ? 1 : 0)
        }
        .frame(height: 158)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func line(width: CGFloat, opacity: Double = 0.11) -> some View {
        Capsule().fill(Color.primary.opacity(opacity)).frame(width: width, height: 10)
    }

    // MARK: Les trois temps, écrits

    private var steps: some View {
        VStack(alignment: .leading, spacing: 11) {
            step(1, "Select any text, in any app",
                 active: phase == 1)
            step(2, String(format: "Hold the right mouse button for %.1f s", holdSeconds),
                 active: phase == 2)
            step(3, "The card appears right at your cursor",
                 active: phase >= 3)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func step(_ number: Int, _ text: String, active: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 11) {
            Text("\(number)")
                .font(.system(size: 11, weight: .bold, design: .rounded))
                .foregroundStyle(active ? Color.white : .secondary)
                .frame(width: 19, height: 19)
                .background {
                    Circle().fill(active ? Color.accentColor : Color.primary.opacity(0.08))
                }
                .animation(.easeInOut(duration: 0.3), value: active)
            Text(text)
                .font(.system(size: 13))
                .foregroundStyle(active ? .primary : .secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
