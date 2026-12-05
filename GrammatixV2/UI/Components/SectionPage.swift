//
//  SectionPage.swift
//  GrammatixV2
//
//  UNE SEULE STRUCTURE POUR TOUTES LES SECTIONS.
//
//  Avant ce fichier, chaque page des réglages inventait sa propre mise en page :
//  28 points de marge pour le Profil, 22 pour la Mémoire, 20 pour l'API, un
//  `Form` pour Général, rien du tout pour l'Historique. Résultat, le contenu ne
//  commençait pas à la même hauteur d'une section à l'autre, et la Mémoire
//  passait carrément sous la barre de titre.
//
//  macOS attend deux choses d'une fenêtre à barre latérale, et les Réglages
//  Système d'Apple les appliquent toutes les deux :
//
//    1. LE NOM DE LA PAGE EST DANS LA BARRE D'OUTILS, pas dessiné dans le
//       contenu. C'est ce qui donne à la barre de titre une hauteur constante,
//       et donc aux trois pastilles une position qui ne bouge jamais.
//
//    2. LE CONTENU DÉFILE SOUS CETTE BARRE, avec les mêmes marges partout.
//
//  `SectionPage` fait exactement ça. Toute section qui l'adopte hérite des mêmes
//  marges, du même défilement et du même rythme vertical, sans avoir à y penser.
//
//  RÈGLE : aucune section ne redessine son titre en gros dans le contenu. Il est
//  déjà dans la barre d'outils. Le sous-titre, lui, reste dans la page : c'est
//  une phrase d'explication, pas un titre.
//

import SwiftUI

struct SectionPage<Content: View>: View {

    /// COMMENT LA PAGE OCCUPE LA HAUTEUR. Ce choix n'est pas cosmétique.
    ///
    /// Une `List`, un `HSplitView` ou un journal défilant apportent DÉJÀ leur
    /// propre défilement. Les enfermer dans un `ScrollView` demande à macOS de
    /// mesurer une hauteur infinie dans une hauteur infinie : la fenêtre se fige,
    /// sans erreur ni plantage, juste bloquée. C'est exactement ce qui est arrivé
    /// le 6 août en mettant l'écran Mémoire, qui contient une `List`, dans un
    /// `SectionPage` défilant.
    ///
    /// La règle est simple et sans exception : si le contenu défile tout seul,
    /// c'est `.filling`. Sinon c'est `.scrolling`.
    enum Fill {
        /// Le gabarit fournit le défilement. Pour du contenu qui s'empile.
        case scrolling
        /// Le contenu gère son propre défilement et occupe toute la hauteur.
        case filling
    }

    var fill: Fill = .scrolling

    /// Phrase d'explication sous le titre. Une ligne, au présent, qui dit à quoi
    /// sert la page. Facultative : une page évidente n'en a pas besoin.
    var subtitle: String? = nil

    /// Contenu qui défile, aligné à gauche.
    @ViewBuilder var content: () -> Content

    /// Les marges de TOUTES les pages. Un seul endroit à changer.
    static var horizontalInset: CGFloat { 28 }
    static var topInset: CGFloat { 20 }
    static var bottomInset: CGFloat { 32 }
    /// Espace entre les blocs d'une page. Assez large pour que deux groupes ne se
    /// lisent jamais comme un seul.
    static var blockSpacing: CGFloat { 24 }
    /// LARGEUR MAXIMALE DE LA COLONNE DE LECTURE, ET ELLE EST CENTRÉE.
    ///
    /// Depuis que la barre latérale a disparu, une page occupe toute la fenêtre.
    /// Laisser un formulaire s'étirer sur 1 200 points sépare l'intitulé de son
    /// réglage par un désert : l'œil perd la ligne. On plafonne, on centre, et
    /// la fenêtre peut grandir sans que la lecture se dégrade.
    static var contentMaxWidth: CGFloat { 1040 }

    var body: some View {
        switch fill {
        case .scrolling:
            ScrollView { stack.padding(.bottom, Self.bottomInset) }
        case .filling:
            stack.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
    }

    /// Le corps commun aux deux modes : mêmes marges, même rythme, même
    /// sous-titre. C'est lui qui garantit que deux sections se ressemblent.
    private var stack: some View {
        VStack(alignment: .leading, spacing: Self.blockSpacing) {
            if let subtitle {
                Text(subtitle)
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            content()
        }
        .padding(.horizontal, Self.horizontalInset)
        .padding(.top, Self.topInset)
        // Deux cadres, et l'ordre compte : le premier borne la colonne, le
        // second la centre dans la fenêtre.
        .frame(maxWidth: Self.contentMaxWidth, alignment: .leading)
        .frame(maxWidth: .infinity, alignment: .center)
    }
}

/// Un titre de groupe à l'intérieur d'une page. Toujours le même corps, toujours
/// le même poids : c'est ce qui fait qu'on reconnaît un groupe d'un coup d'œil
/// sans avoir à le lire.
struct SectionHeading: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text)
            .font(.system(size: 15, weight: .semibold))
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}
