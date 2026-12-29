//
//  NotEnoughYet.swift
//  Gramatix
//
//  CE QU'ON MONTRE QUAND UN GRAPHIQUE N'A RIEN À MONTRER.
//
//  Le 29 décembre, en regardant enfin l'application page par page, deux écrans
//  présentaient le même défaut, et c'était le plus visible de tous : un cadre
//  de 120 à 150 points de haut, un axe horizontal, et dedans, le vide. Sur le
//  Profil, une seule barre écrasée contre le bord droit. Sur l'API, un grand
//  « 0 » suivi de trois cents points de rien.
//
//  LE GRAPHIQUE N'ÉTAIT PAS FAUX. Il dessinait honnêtement ce qu'on lui
//  donnait. C'est le cas « presque aucune donnée » qui n'avait jamais été
//  dessiné, et c'est pourtant celui que rencontre TOUT NOUVEL ARRIVANT, donc
//  celui qui forme sa première impression. Un système de coordonnées vide ne
//  dit pas « tu commences », il dit « quelque chose ne marche pas ».
//
//  LA RÈGLE, SIMPLE : un graphique ne se dessine que s'il a de quoi tracer une
//  forme. En dessous, on rend la place et on dit où en est la personne, en une
//  phrase, dans le même cadre et à la même largeur, pour que l'oeil ne voie pas
//  un trou mais une étape.
//
//  ET ON NE MENT PAS PAR OMISSION : le chiffre réel reste affiché. « 3 jours
//  sur 30 » n'est pas un échec, c'est une mesure, et c'est plus utile qu'un
//  graphique illisible qui prétend en être une.
//

import SwiftUI

struct NotEnoughYet: View {

    let symbol: String
    let title: String
    let detail: String

    /// La même hauteur qu'une ligne de carte, pas celle d'un graphique : rendre
    /// la place est la moitié du travail.
    private let height: CGFloat = 76

    var body: some View {
        HStack(spacing: 13) {
            Image(systemName: symbol)
                .font(.system(size: 17, weight: .regular))
                .foregroundStyle(BoardStyle.faint)
                .frame(width: 26)

            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 13, weight: .medium))
                Text(detail)
                    .font(.system(size: 11.5))
                    .foregroundStyle(BoardStyle.dim)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, minHeight: height, alignment: .leading)
        .background(.quaternary.opacity(0.35),
                    in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
            .strokeBorder(.quaternary, lineWidth: 0.5))
    }
}
