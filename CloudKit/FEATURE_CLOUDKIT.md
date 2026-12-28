# Feature et Signaler : mise en place CloudKit pour Gramatix

Écrit le 5 décembre 2026. Les deux onglets viennent de KVM et de NabuKey
(`KVMGo/Feature/FeatureRequests.swift`, `KVMGo/Feature/ProblemReports.swift`), portés sur
macOS. Gramatix a son propre conteneur, **`iCloud.com.emm.Gramatix`**, pour que les
demandes des trois applications ne se mélangent pas.

Le nom du conteneur ne porte pas le « V2 » du chantier, volontairement : l'identifiant du
paquet peut encore changer, les données partagées des gens ne doivent pas changer avec lui.

## 0. Ce que macOS change par rapport à iOS

Gramatix n'est **pas** en bac à sable : elle lit le texte sélectionné dans les autres
applications par l'API d'Accessibilité, ce que le bac à sable interdit. CloudKit n'exige pas
le bac à sable sur macOS : il suffit d'une signature Developer ID, du runtime durci et des
droits iCloud, qui sont dans `Gramatix/Gramatix.entitlements`.

Pas de notification poussée : l'entitlement `aps-environment` demanderait un profil de plus.
L'onglet relit le tableau à chaque ouverture, et c'est assez pour une application de bureau.

## 1. Créer le conteneur

Xcode, cible Gramatix, Signing & Capabilities. Le droit iCloud est déjà dans le fichier
d'entitlements : Xcode propose de créer `iCloud.com.emm.Gramatix` au premier build signé. Si
la case n'apparaît pas, créer le conteneur à la main sur
developer.apple.com → Certificates, Identifiers & Profiles → Identifiers → iCloud Containers.

## 2. Importer le schéma (Development)

`CloudKit/gramatix-feature.ckdb` contient les sept types des deux onglets, avec leurs index
et le rôle Admin : Demande, Voix, Suite, Commentaire, Signalement, Rapport, Users.

Dans le Terminal, depuis le dossier du projet :

```
xcrun cktool import-schema --team-id 4YP5DUU8MU --container-id iCloud.com.emm.Gramatix \
  --environment development --file CloudKit/gramatix-feature.ckdb
```

Si cktool réclame un jeton : `xcrun cktool save-token --type management`, à lancer soi même.

## 3. Déployer en Production AVANT le premier essai

`Gramatix.entitlements` porte `com.apple.developer.icloud-container-environment =
Production`. Une application lancée depuis Xcode lit donc la **vraie** base, pas celle de
Development. C'est voulu : c'est la leçon du 20 novembre sur KVM, où « tous les
signalements » restait vide parce que les clients écrivaient en Production et Xcode lisait
Development.

Console CloudKit → Schema → **Deploy Schema Changes**. À refaire à chaque nouveau champ ou
type, avant de s'en servir depuis Xcode.

## 4. Se donner le rôle Admin

1. Ouvrir l'onglet Feature dans l'application. Le journal écrit le nom du compte dans ce
   conteneur : `[feature] ce compte iCloud est _xxxxxxxx`. Il est différent de celui de KVM
   et de celui de NabuKey.
2. Console CloudKit, conteneur `iCloud.com.emm.Gramatix`, Records, base **Public**, type
   **Users**, chercher cet identifiant, section Security Roles, ajouter **Admin**.
3. Coller cet identifiant dans `BoardAdmin.accounts`, dans
   `Gramatix/Feature/FeatureCommon.swift`. Tant qu'il n'y est pas, une build Release ne
   montre aucune commande d'admin.

En Debug (lancement depuis Xcode), les commandes d'admin sont toujours visibles. Les montrer
n'accorde rien : c'est la console qui décide si l'écriture passe.

## 5. Les droits, et pourquoi ils sont ce qu'ils sont

| Type | Qui lit | Qui écrit |
|---|---|---|
| Demande, Voix, Suite, Commentaire | tout le monde, même sans compte iCloud | son auteur, et l'Admin |
| Signalement | l'Admin seul | tout compte connecté peut en créer un |
| Rapport | son auteur et l'Admin, personne d'autre | son auteur et l'Admin |

Un rapport porte le journal de la journée : des textes corrigés, des noms de modèles, des
adresses d'API. Il ne doit jamais être public, contrairement à une demande de fonctionnalité.
C'est toute la raison d'avoir deux onglets au lieu d'un.

La discussion d'un rapport vit **dans** la fiche (champ `fil`, en JSON) et pas dans un second
type : avec un second type, une réponse d'Emm aurait Emm pour créateur, et l'auteur du
rapport ne pourrait pas la lire, le droit `_creator` ne valant que pour ce qu'on a créé
soi même. Ici les deux écrivent la même fiche, que les deux peuvent lire.

## 6. Ce qui n'est pas porté de KVM

- **Problèmes connus** (types `Connu` et `MoiAussi`) : un problème public écrit par Emm, avec
  un « moi aussi » par compte. Utile le jour où un même bug arrive à dix personnes.
- **Notifications d'admin** (`CKQuerySubscription`) : demande l'entitlement de notification
  poussée.
- **La photo d'écran** jointe à un rapport : demande l'autorisation d'enregistrement de
  l'écran sur macOS.

Les trois s'ajoutent sans toucher à ce qui existe : un type de plus dans le `.ckdb`, un
import, un déploiement.

## 7. État du conteneur officiel

`iCloud.com.emm.Gramatix` est déployé en Production depuis le 28 décembre 2026 : les sept
types y existent, avec leurs index et leurs rôles. Les étapes ci dessus ne servent donc qu'à
celui qui crée son propre conteneur.

Un détail qui fait perdre une heure si on l'ignore : **le schéma ne se modifie qu'en
Développement.** En Production, Import Schema et Deploy Schema Changes sont grisés. L'ordre
est toujours le même : importer le `.ckdb` dans Développement, puis Deploy Schema Changes
vers Production. Tant que rien n'a été déployé, l'environnement Production n'existe pas
vraiment et l'application reçoit `CKError 10, Invalid bundle ID for container`, un message
qui accuse le mauvais coupable : l'identifiant de l'application est correct, c'est
l'environnement qui est vide.

Pour vérifier que tout tient, lancer l'application et lire la console. Trois lignes
suffisent, et aucune erreur CloudKit ne doit apparaître :

```
[Gramatix][feature] ce compte iCloud est _xxxxxxxxxxxxxxxx
[Gramatix][feature] 0 demande(s), 0 vote(s), … vus par l'admin
[Gramatix][signaler] admin : 0 signalement(s) en tout
```

La première ligne donne l'identifiant à coller dans `BoardAdmin.accounts`. Si elle est suivie
de « ce compte n'est pas dans BoardAdmin.accounts », c'est qu'il reste à le faire.
