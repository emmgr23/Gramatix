//
//  ControlMenuView.swift
//  GrammatixV2
//
//  [CONTROL BETA] — L'ANNEAU DE BOUTONS, EN VRAI LIQUID GLASS.
//
//  Une seule vue pour les deux usages : l'overlay plein écran invoqué par les
//  modificateurs, et l'aperçu en direct de l'onglet Control (mode preview :
//  les emplacements vides se montrent en pointillés et se cliquent pour
//  choisir une action).
//
//  Chaque bouton est un cercle au matériau système `glassEffect` — le même
//  que la carte flottante, teinte et opacité réglables — avec l'icône posée
//  dessus, NON vitrifiée. Le titre de l'action survolée s'écrit au centre de
//  l'anneau, sur deux lignes au maximum.
//
//  LE PLACEMENT N'EST PAS DEVINÉ : `ControlMenuLayout` résout le rayon et la
//  taille tenable pour la zone disponible, ce qui rend impossible qu'un bouton
//  touche son voisin ou empiète sur le titre. Voir ce type pour les calculs.
//

import SwiftUI

struct ControlMenuView: View {

    /// Un emplacement par bouton ; nil = vide.
    let slots: [ControlAction?]
    let appLanguage: String
    /// L'apparence demandée (taille, écartement normalisé, verre).
    var style: ControlMenuStyle = ControlMenuStyle(
        buttonSize: 62, spread: 0.3, glassShade: 0.12, glassOpacity: 0.25)
    /// Mode aperçu (onglet Control) : les vides sont visibles et cliquables.
    var isPreview: Bool = false
    /// Mode aperçu : l'emplacement dont l'inspecteur de gauche montre les
    /// réglages. Il porte un anneau d'accent — le lien entre les deux colonnes
    /// doit se voir, sinon on règle un bouton sans savoir lequel.
    var selectedIndex: Int? = nil
    /// L'index survolé change (nil = plus rien) — l'overlay s'en sert pour
    /// déclencher le bouton survolé au relâchement des modificateurs.
    var onHoverChange: (Int?) -> Void = { _ in }
    /// Clic sur un bouton rempli.
    var onActivate: (Int) -> Void = { _ in }
    /// Clic sur un emplacement (mode aperçu seulement) pour choisir l'action.
    var onSlotTap: ((Int) -> Void)? = nil

    @State private var hovered: Int?

    var body: some View {
        GeometryReader { geo in
            let side = min(geo.size.width, geo.size.height)
            // La géométrie EFFECTIVE : elle peut réduire la taille demandée si
            // la zone ne peut pas la contenir sans chevauchement.
            let layout = ControlMenuLayout.resolve(
                side: side, count: slots.count,
                requestedSize: style.buttonSize, spread: Double(style.spread))
            let center = CGPoint(x: geo.size.width / 2, y: geo.size.height / 2)

            ZStack {
                ForEach(slots.indices, id: \.self) { index in
                    let fraction = Double(index) / Double(max(1, slots.count))
                    let angle = fraction * 2 * .pi - .pi / 2   // départ en haut, sens horaire
                    slotView(index, size: layout.buttonSize)
                        .position(x: center.x + layout.radius * cos(angle),
                                  y: center.y + layout.radius * sin(angle))
                }

                // LE TITRE AU CENTRE, DESSINÉ EN DERNIER — donc au-dessus.
                //
                // La géométrie garantit déjà qu'aucun bouton ne l'atteint ;
                // l'ordre est une ceinture de plus (une zone anormalement
                // petite ne doit jamais rendre le titre illisible). Deux
                // lignes au maximum, dans une boîte de largeur FIXE : c'est
                // cette même boîte que `ControlMenuLayout` réserve, donc ce
                // qui est calculé est exactement ce qui est dessiné.
                if let hovered, slots.indices.contains(hovered), let action = slots[hovered] {
                    Text(action.title(in: appLanguage))
                        .font(.system(size: 13, weight: .semibold))
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                        .minimumScaleFactor(0.85)
                        .fixedSize(horizontal: false, vertical: true)
                        .foregroundStyle(.primary)
                        .frame(width: ControlMenuLayout.titleBox.width)
                        .position(center)
                        .allowsHitTesting(false)
                        .transition(.opacity)
                }
            }
            .animation(.easeOut(duration: 0.12), value: hovered)
        }
    }

    @ViewBuilder
    private func slotView(_ index: Int, size: CGFloat) -> some View {
        if let action = slots[index] {
            filledButton(index, action, size: size)
        } else if isPreview {
            emptySlot(index, size: size)
        }
        // Overlay réel : un emplacement vide n'existe simplement pas.
    }

    private func filledButton(_ index: Int, _ action: ControlAction,
                              size: CGFloat) -> some View {
        // Les icônes suivent la taille du bouton, proportionnellement.
        let iconScale = size / 62

        return ZStack {
            // Le RANG en Liquid Glass — le MÊME verre que la carte flottante
            // (teinte + opacité réglables), l'icône par-dessus, hors du verre.
            Circle()
                .fill(Color.clear)
                .frame(width: size, height: size)
                .glassEffect(.clear.tint(Color(white: style.glassShade).opacity(style.glassOpacity)).interactive(),
                             in: Circle())

            if let language = action.flagLanguage {
                LanguageFlags.view(for: language, size: 26 * iconScale)
            } else {
                // LA COULEUR DE LA TÂCHE, LA MÊME QUE SUR UNE CARTE ET DANS LA
                // LISTE DES RÉGLAGES. Un anneau se lit au dessin, pas au texte
                // — le titre central ne paraît qu'au survol, donc l'icône doit
                // suffire à reconnaître le bouton visé, et une rangée de
                // symboles blancs identiques ne le permet pas.
                Image(systemName: action.systemImage)
                    .font(.system(size: 22 * iconScale, weight: .medium))
                    .symbolRenderingMode(.monochrome)
                    .foregroundStyle(action.tint)
            }
        }
        .frame(width: size, height: size)
        .contentShape(Circle())
        // L'anneau de sélection est POSÉ ICI, avant l'agrandissement, pour
        // qu'il grossisse avec le bouton au survol au lieu de flotter à côté.
        .overlay(selectionRing(index, size: size))
        // L'agrandissement vient de `ControlMenuLayout` : c'est la même valeur
        // qui sert à réserver la place, donc le bouton survolé ne peut ni
        // toucher son voisin ni empiéter sur le titre. Changer l'un sans
        // l'autre casserait l'invariant.
        .scaleEffect(hovered == index ? ControlMenuLayout.hoverScale : 1.0)
        .onHover { inside in
            let newValue: Int? = inside ? index : (hovered == index ? nil : hovered)
            if hovered != newValue {
                hovered = newValue
                onHoverChange(newValue)
            }
        }
        .onTapGesture {
            if isPreview { onSlotTap?(index) } else { onActivate(index) }
        }
    }

    private func emptySlot(_ index: Int, size: CGFloat) -> some View {
        ZStack {
            Circle()
                .strokeBorder(style: StrokeStyle(lineWidth: 1.5, dash: [4, 4]))
                .foregroundStyle(.secondary.opacity(0.5))
            Image(systemName: "plus")
                .font(.system(size: 16 * (size / 62), weight: .medium))
                .foregroundStyle(.secondary)
        }
        .frame(width: size, height: size)
        .contentShape(Circle())
        .overlay(selectionRing(index, size: size))
        .onTapGesture { onSlotTap?(index) }
    }

    /// L'ANNEAU D'ACCENT DU BOUTON SÉLECTIONNÉ. Il vit hors du bouton, pas
    /// dessus : un liseré posé sur le verre en changerait la teinte, et le
    /// verre est précisément ce que l'aperçu doit montrer fidèlement. Il est
    /// donc dessiné à 5 points à l'extérieur, dans la marge que la géométrie
    /// réserve déjà pour le survol.
    @ViewBuilder
    private func selectionRing(_ index: Int, size: CGFloat) -> some View {
        if isPreview, selectedIndex == index {
            Circle()
                .strokeBorder(Color.accentColor, lineWidth: 2)
                .frame(width: size + 10, height: size + 10)
                .allowsHitTesting(false)
        }
    }
}
