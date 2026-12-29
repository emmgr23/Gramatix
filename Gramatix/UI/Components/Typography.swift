//
//  Typography.swift
//  Gramatix
//
//  L'ÉCHELLE, PARCE QU'IL N'Y EN AVAIT PAS.
//
//  Le 29 décembre, en comptant ce que les pages de réglages employaient pour
//  une seule et même chose, la petite phrase d'explication sous un réglage :
//
//      .caption  ·  .caption2  ·  10  ·  11  ·  11.5  ·  12  ·  12.5  ·  13
//
//  Huit tailles pour un seul rôle. Aucune n'est fautive prise à part ; ce sont
//  des décisions saines prises une par une, des mois durant, sans que personne
//  ne les compare. Le résultat est ce qui fait qu'une interface paraît
//  négligée sans qu'on sache dire pourquoi : l'oeil sent que les choses de
//  même nature ne se ressemblent pas, et il cesse de faire confiance à la
//  hiérarchie qu'on lui montre.
//
//  QUATRE RÔLES, QUATRE TAILLES, ET RIEN D'AUTRE.
//
//    titre de section  15 demi-gras   ce que contient le bloc
//    libellé de ligne  13 normal      le nom d'un réglage
//    explication       11.5 second.   pourquoi ce réglage existe
//    mention           10.5 effacé    une date, un compte, une légende
//
//  L'ÉCART ENTRE DEUX RANGS EST VOULU. Entre le libellé et l'explication il y
//  a 1,5 point ET un changement de couleur : c'est le minimum pour que l'oeil
//  sépare les deux sans les lire. Les anciens 12,5 contre 13 ne séparaient
//  rien du tout, ils donnaient juste l'impression d'un réglage mal aligné.
//
//  CE FICHIER NE DÉCIDE PAS DE LA COULEUR DU TEXTE PRINCIPAL. Il ne touche
//  qu'au second plan, là où le désordre s'était installé.
//

import SwiftUI

extension View {

    /// Le nom d'un réglage, d'une ligne, d'une carte.
    func rowLabel() -> some View {
        font(.system(size: 13))
    }

    /// La phrase qui dit pourquoi un réglage existe. Toujours sous son libellé,
    /// jamais à côté : une explication se lit après la chose qu'elle explique.
    func rowHint() -> some View {
        font(.system(size: 11.5))
            .foregroundStyle(BoardStyle.dim)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// Une date, un compte, une unité. Le rang le plus bas : présent pour qui
    /// le cherche, absent pour qui parcourt.
    func rowMeta() -> some View {
        font(.system(size: 10.5))
            .foregroundStyle(BoardStyle.faint)
    }
}
