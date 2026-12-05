//
//  BundleRename.swift
//  Gramatix
//
//  LE RENOMMAGE DU 05/12, ET CE QU'IL AURAIT COÛTÉ SANS CE FICHIER.
//
//  L'application s'appelait Grammatix, avec deux M, et son identifiant de
//  paquet portait en plus le nom du chantier : `com.emm.GrammatixV2`. Elle
//  s'appelle Gramatix, et son identifiant est `com.emm.Gramatix`.
//
//  CHANGER L'IDENTIFIANT DE PAQUET VIDE LES RÉGLAGES, ET CE N'EST PAS UNE
//  OPTION. Le domaine de `UserDefaults.standard` EST l'identifiant du paquet.
//  Au premier lancement sous le nouveau nom, l'application a donc regardé dans
//  un domaine vide : plus de connexions, plus de cartes, plus d'historique,
//  plus de mémoire, plus de statistiques. Tout était encore sur le disque, dans
//  `~/Library/Preferences/com.emm.GrammatixV2.plist`, simplement plus personne
//  n'allait le lire.
//
//  Ce fichier fait le déménagement, une fois, à la première ouverture : il lit
//  le domaine de l'ancien identifiant et recopie chaque clé qui n'existe pas
//  déjà dans le nouveau. `persistentDomain(forName:)` rend EXACTEMENT les clés
//  de ce domaine, pas la liste de recherche complète : sans lui, un
//  `dictionaryRepresentation()` aurait recopié par-dessus des centaines de
//  réglages système.
//
//  CE QUE LE DÉMÉNAGEMENT NE PEUT PAS FAIRE, ET IL FAUT LE DIRE :
//
//    • L'AUTORISATION D'ACCESSIBILITÉ. macOS l'attache à l'identifiant du
//      paquet et à la signature. Un nouvel identifiant est une nouvelle
//      application aux yeux du système : il faut la cocher à nouveau dans
//      Réglages Système, Confidentialité et sécurité, Accessibilité. Rien,
//      côté code, ne peut contourner ça, et c'est tant mieux.
//
//    • Les clés d'API n'ont pas besoin de lui : elles sont dans le trousseau,
//      sous le service `emm.SyntaX.apikey`, que le renommage laisse exprès
//      intact. Voir le commentaire de `KeychainService`.
//
//  À RETIRER UN JOUR, mais pas avant d'être sûr que toutes les machines qui
//  avaient la version « Grammatix » ont ouvert une version « Gramatix » au
//  moins une fois. Tant que ce fichier est là, il ne coûte qu'une lecture de
//  booléen par lancement.
//

import Foundation

enum BundleRename {

    /// Posée dès l'entrée, avant même de savoir s'il y a quelque chose à
    /// reprendre : un déménagement raté ne doit pas être retenté à chaque
    /// lancement, et un domaine vide n'a rien à donner de plus la fois
    /// suivante.
    private static let doneKey = "gramatix.migratedFrom.GrammatixV2"
    private static let oldDomain = "com.emm.GrammatixV2"

    /// APPELÉ DEPUIS L'INITIALISATION DE `Preferences.defaults`, ET L'ORDRE EST
    /// LA RAISON. Les propriétés stockées d'un type s'initialisent dans l'ordre
    /// de leur déclaration, et `defaults` est déclaré avant toutes celles qui
    /// le lisent. `Preferences` est lui-même le premier magasin que
    /// `ServiceContainer` construit. Le déménagement est donc fini avant que
    /// quoi que ce soit dans l'application ait lu une seule clé.
    static func migrateIfNeeded() {
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: doneKey) else { return }
        defaults.set(true, forKey: doneKey)

        guard let old = defaults.persistentDomain(forName: oldDomain), !old.isEmpty else {
            // Installation neuve : il n'y a jamais eu de « Grammatix » ici.
            return
        }

        var moved = 0
        for (key, value) in old where defaults.object(forKey: key) == nil {
            defaults.set(value, forKey: key)
            moved += 1
        }

        // Le journal, et pas une alerte : ça s'est passé avant que la fenêtre
        // existe, et la personne n'a rien à décider.
        GramatixLog.info("renommage — \(moved) réglage(s) reprise(s) de \(oldDomain) "
                         + "sur \(old.count) trouvée(s) ; l'Accessibilité reste à autoriser à nouveau")
    }
}
