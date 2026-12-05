//
//  GrammatixV2App.swift
//  GrammatixV2
//
//  Le point d'entrée ne montre aucune scène SwiftUI.
//
//  Tout est piloté par `AppDelegate` : les services d'arrière-plan (surveillance
//  du clic droit, panneau flottant), l'icône de la barre de menus et la fenêtre
//  principale, tous gérés côté AppKit pour que l'icône puisse distinguer le clic
//  gauche (ouvrir la fenêtre) du clic droit (afficher le menu). La scène
//  `Settings` vide ne sert qu'à satisfaire le protocole `App`, qui exige au moins
//  une scène.
//

import SwiftUI

@main
struct GrammatixV2App: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        Settings { EmptyView() }
    }
}
