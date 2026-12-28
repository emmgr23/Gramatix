<p align="center">
  <img src="images/icon.png" width="96" alt="Icône de Gramatix">
</p>

<h1 align="center">Gramatix</h1>

<p align="center">
  Corrige, explique et traduit le texte que tu as sélectionné, partout sur ton Mac.<br>
  Gratuit, open source, sans compte. Tu amènes ta clé d'API, et plusieurs sont gratuites.
</p>

<p align="center">
  <a href="../../releases/latest"><b>Télécharger</b></a> ·
  <a href="#installer">Installer</a> ·
  <a href="#gratuit-et-open-source">Pourquoi c'est gratuit</a> ·
  <a href="#vie-privée">Vie privée</a> ·
  <a href="README.md">English</a>
</p>

## Tout ce que Gramatix fait

Tu sélectionnes du texte dans n'importe quelle application, tu maintiens le clic droit, et une carte apparaît. Ce qu'elle contient, c'est toi qui le décides : chacun de ces éléments est un bloc que tu actives, désactives ou réordonnes.

<table>
  <tr>
    <td width="33%" valign="top"><a href="#correction"><b>Correction</b></a><br>La phrase, corrigée. Un clic la remet à la place de la tienne.</td>
    <td width="33%" valign="top"><a href="#règles-de-grammaire"><b>Règles de grammaire</b></a><br>Pas seulement la faute. Pourquoi, en une phrase qui reste.</td>
    <td width="33%" valign="top"><a href="#reformulation"><b>Reformulation</b></a><br>La même idée, mieux dite, avec ce qui a changé.</td>
  </tr>
  <tr>
    <td width="33%" valign="top"><a href="#traduction"><b>Traduction</b></a><br>Dans plusieurs langues à la fois, sur la même carte.</td>
    <td width="33%" valign="top"><a href="#définition"><b>Définition</b></a><br>Sens, grammaire, registre, exemples, cooccurrences.</td>
    <td width="33%" valign="top"><a href="#synonymes-et-antonymes"><b>Synonymes, antonymes</b></a><br>Avec la nuance entre eux, pas une liste plate.</td>
  </tr>
  <tr>
    <td width="33%" valign="top"><a href="#conjugaison"><b>Conjugaison</b></a><br>N'importe quel verbe, aux temps que tu as choisis.</td>
    <td width="33%" valign="top"><a href="#ton"><b>Ton</b></a><br>Le même message, formel, plus chaleureux, plus court, plus ferme.</td>
    <td width="33%" valign="top"><a href="#vérification-du-style"><b>Style</b></a><br>Répétitions, remplissage, passif, phrases trop longues.</td>
  </tr>
  <tr>
    <td width="33%" valign="top"><a href="#expliquer"><b>Expliquer</b></a><br>Ce mot ou cette référence que tu n'as pas saisis, en clair.</td>
    <td width="33%" valign="top"><a href="#prononciation"><b>Prononciation</b></a><br>L'API phonétique et le mot lu à voix haute. Hors ligne et gratuit.</td>
    <td width="33%" valign="top"><a href="#famille-de-mots-faux-amis-étymologie"><b>Famille de mots</b></a><br>La forme de base et tout ce qui en découle.</td>
  </tr>
  <tr>
    <td width="33%" valign="top"><a href="#famille-de-mots-faux-amis-étymologie"><b>Faux amis</b></a><br>Les pièges qui ressemblent à ta langue sans en être.</td>
    <td width="33%" valign="top"><a href="#famille-de-mots-faux-amis-étymologie"><b>Étymologie</b></a><br>D'où vient le mot, et à quel point il est courant.</td>
    <td width="33%" valign="top"><a href="#ton-action-à-toi"><b>Ton action à toi</b></a><br>Écris ta propre instruction. Elle devient un bloc comme les autres.</td>
  </tr>
  <tr>
    <td width="33%" valign="top"><a href="#plusieurs-cartes"><b>Plusieurs cartes</b></a><br>Une par usage, chacune sur sa touche. Travail, études, une langue.</td>
    <td width="33%" valign="top"><a href="#conversation"><b>Conversation</b></a><br>Discute dans une langue que tu ne parles pas, dans les deux sens.</td>
    <td width="33%" valign="top"><a href="#mémoire"><b>Mémoire</b></a><br>Dis-lui une fois comment tu écris. Il s'en souvient, par langue.</td>
  </tr>
  <tr>
    <td width="33%" valign="top"><a href="#historique"><b>Historique</b></a><br>Tout ce que tu as corrigé, cherchable, sur ton disque.</td>
    <td width="33%" valign="top"><a href="#progression"><b>Progression</b></a><br>Tes fautes sur trente jours. La seule courbe qui doit descendre.</td>
    <td width="33%" valign="top"><a href="#connexions"><b>Connexions</b></a><br>Huit fournisseurs. Si l'un cale, le suivant répond.</td>
  </tr>
</table>

## Pourquoi pas Grammarly ou Antidote

Ce sont de bons produits. Gramatix repose sur trois choix qu'ils n'ont pas faits.

**Il marche là où tu travailles, pas là où une extension arrive.** Gramatix lit la sélection par l'API d'Accessibilité de macOS, donc il fonctionne dans Mail, Notes, Slack, Xcode, un terminal, un PDF, un formulaire dans n'importe quel navigateur. Rien à installer application par application, aucune extension à maintenir en vie.

**Il fait plus que corriger.** Grammarly et Antidote réparent ta phrase. Gramatix la traduit aussi dans trois langues d'un coup, conjugue un verbe, te donne un article de dictionnaire complet, lit un mot à voix haute, te dit d'où il vient, et te laisse tenir une conversation avec quelqu'un dont tu ne parles pas la langue. Sur la même carte, à partir de la même sélection.

**Il t'appartient.** Le code est là, sous GPL. Pas de compte, pas de connexion, aucun serveur à moi. Ton texte va au modèle que tu as choisi et nulle part ailleurs, et tu peux lire exactement le prompt qui part.

|  | Gramatix | Grammarly | Antidote |
|---|---|---|---|
| Prix | Gratuit. Tu paies ton fournisseur de modèle, ce qui peut faire zéro | [Abonnement payant](https://www.grammarly.com/plans), offre gratuite limitée | [Licence ou abonnement payant](https://www.antidote.info/fr/boutique) |
| Compte | Aucun | Obligatoire | Obligatoire |
| Où ça marche | Toute application, par l'Accessibilité | Extension de navigateur et applications maison | Son application, plus des connecteurs |
| Open source | Oui, GPL-3.0 | Non | Non |
| Ton texte part vers | Le fournisseur que tu as choisi | Les serveurs de Grammarly | Les serveurs de Druide pour les fonctions IA |
| Au-delà de la correction | Traduction, dictionnaire, conjugaison, ton, prononciation, conversation | Réécriture, ton | Dictionnaires, guides, français en profondeur |
| Tu choisis le modèle | Oui, huit fournisseurs | Non | Non |

Là où ils sont meilleurs : l'analyse du français d'Antidote, c'est vingt ans de travail de linguistes, et sur un long texte en français il attrape encore des choses qu'un modèle généraliste rate. L'intégration au navigateur de Grammarly est plus soignée que ce qu'une petite application peut offrir. Si tu écris uniquement en français et que tu veux le correcteur de français le plus profond qui existe, achète Antidote. Gramatix est pour tous les autres, et pour qui veut lire le code.

## Gratuit, et open source

Gramatix ne coûte rien et ne coûtera jamais rien. Il n'a pas de serveur, donc il n'y a rien à payer.

Ce dont il a besoin, c'est d'un modèle pour réfléchir, et c'est ta connexion à toi. Tu ouvres l'onglet API, tu choisis un fournisseur, tu colles une clé, tu choisis un modèle. La clé part directement dans le trousseau de macOS.

**Plusieurs fournisseurs sont gratuits**, sans carte bancaire : Google Gemini, Groq, Cerebras et Mistral ont tous une offre gratuite qui couvre un usage quotidien normal. La correction et la traduction marchent bien sur tous. Si tu paies déjà Claude, ChatGPT, Grok ou n'importe quel point d'accès compatible OpenAI, pointe Gramatix dessus.

Ajoute une seconde connexion si tu peux. Quand la première cale, ce que les passerelles font plus souvent qu'on ne voudrait, Gramatix abandonne au bout de douze secondes et demande à la seconde.

---

# En détail

## Correction

Ta phrase, corrigée, avec ce qui a changé montré mot à mot. La flèche à droite remet la version corrigée à la place de ta sélection, dans l'application d'où tu viens.

Rien n'est réécrit dans ton dos. Tu lis le changement, puis tu le prends.

## Règles de grammaire

C'est ce qui sépare un outil d'un professeur. Pour chaque faute : la forme fautive, la bonne, une étiquette (orthographe, accord, choix du mot) et un court paragraphe qui dit pourquoi. Pas un numéro de règle. Une phrase que tu peux encore répéter demain.

## Reformulation

La même idée, mieux dite, avec une ligne en dessous qui dit ce qui a été amélioré. Quand ta phrase est déjà bonne, il le dit au lieu d'inventer un changement.

## Traduction

Tu choisis tes langues une fois, et chaque carte les porte. Trois langues en même temps te coûtent une requête, pas trois.

## Définition

Sélectionne un seul mot et la carte devient un article de dictionnaire : sens, nature, registre, vraies phrases d'exemple, les mots avec lesquels il voyage d'habitude. Tu choisis lesquels de ces champs tu veux voir.

Sélectionne un passage à la place, et il explique ce que ce passage veut dire dans son contexte.

## Synonymes et antonymes

Une poignée de chaque, avec la nuance qui les sépare. Tu règles le nombre.

## Conjugaison

N'importe quel verbe, aux temps que tu as choisis. Tu fixes la liste une fois, dans l'onglet Cartes, pour ne pas faire défiler douze temps avant de trouver celui que tu emploies.

## Ton

Le même message, réécrit dans le ton qu'il te faut : formel, amical, plus court, plus ferme, plus direct. Un bloc par ton sélectionné, côte à côte, pour comparer avant de choisir.

## Vérification du style

Répétitions, remplissage, passif employé trop souvent, phrases qui s'étirent. Il se tait quand il n'a rien à dire, ce qui est le cas la plupart du temps, et c'est exactement ce qui rend sa parole utile.

## Expliquer

Un mot, un sigle, une référence que tu n'as pas saisie. Sélectionne, et tu obtiens le sens en clair, dans ta langue.

## Prononciation

La transcription phonétique, une version simplifiée à lire, et un bouton haut-parleur qui lit le mot avec les voix déjà présentes dans macOS. **Celui-là est hors ligne et gratuit** : il ne coûte aucune requête.

## Famille de mots, faux amis, étymologie

Pour un mot seul : la forme de base et tout ce qui en découle ; les mots d'autres langues qui lui ressemblent et veulent dire autre chose ; d'où il vient et à quel point il est courant.

## Ton action à toi

Écris ta propre instruction, donne-lui un nom, et elle devient un bloc comme les autres, sur les cartes que tu veux. « Transforme ça en liste à puces. » « Fais que ça ait l'air moins de m'excuser. » Tout ce que tu refais à la main.

## Plusieurs cartes

Une carte est un ensemble de blocs. Tu peux en avoir plusieurs, chacune ouverte par une touche différente maintenue avec le clic droit : une pour le travail avec correction et ton, une pour les études avec le dictionnaire et l'étymologie, une pour la langue que tu apprends.

Chaque bloc porte ses propres réglages : quelles langues, combien de résultats, quels temps, quels champs de dictionnaire, chargement immédiat ou à la demande.

## Conversation

Fait pour une discussion en direct avec quelqu'un dont tu ne parles pas la langue : un service client, un vendeur, un propriétaire à l'étranger. Tu captures son message n'importe où à l'écran et tu le lis dans ta langue à gauche. Tu écris ta réponse dans ta langue, et tu l'obtiens dans la sienne à droite, déjà copiée, prête à coller.

## Mémoire

Des faits durables qui façonnent chaque réponse, gardés par langue. « J'écris pour un public technique. » « Garde mes contractions. » « N'utilise jamais le mot synergie. » Tu les écris une fois, tu les ordonnes, et les premiers accompagnent chaque requête.

Rien n'est déduit sur toi. L'application ne sait que ce que tu as écrit dans cette page.

## Historique

Tout ce que tu as corrigé, avec le résultat, cherchable, gardé sur ton disque et nulle part ailleurs. Tu règles combien d'entrées conserver.

## Progression

Que des faits comptés, mesurés au moment où une carte se ferme : combien de cartes, combien de fautes, la part de textes sans aucune faute, ta série, et trente jours de fautes par carte. La part doit monter et la courbe doit descendre. Puis le détail, langue par langue, avec les fautes que tu fais le plus.

## Connexions

Gemini, Groq, Cerebras, Mistral, Claude, ChatGPT, Grok, ou n'importe quel point d'accès compatible OpenAI. Chaque connexion tient son carnet : à quelle vitesse elle répond, à quelle fréquence elle échoue, ce qu'elle t'a coûté.

## Signaler et Feature, dans l'application

Deux onglets, et ils remplacent un Discord que personne ne lisait.

**Feature** est un tableau partagé. Chacun propose une fonctionnalité, tout le monde vote, chaque idée porte un statut et ma réponse quand il y en a une, avec une discussion dessous. Lire ne demande rien. Proposer et voter passent par ton compte iCloud, en silence : pas d'inscription, pas de mot de passe, et tu publies sous un pseudonyme que l'application invente pour toi.

**Signaler** est privé, un fil par problème, entre toi et moi. Tu décris ce qui s'est passé et tu décides si le journal du jour part avec. C'est lui qui rend un bug réparable, et il contient le texte que tu as corrigé, donc la case est à toi de décocher. Personne d'autre ne peut lire un signalement.

---

## Installer

**Il te faut** macOS 26.5 ou plus récent.

1. Télécharge le DMG depuis la [dernière version](../../releases/latest).
2. Ouvre-le, glisse **Gramatix** dans **Applications**, ouvre-le de là.
3. Autorise l'Accessibilité dans Réglages Système, Confidentialité et sécurité, Accessibilité. Gramatix en a besoin pour lire ta sélection et réécrire la correction. Il n'y a pas de contournement : c'est cette permission qui lui permet de marcher dans toutes les applications au lieu d'aucune.
4. Ouvre l'onglet API et ajoute une connexion.

Gramatix est signé avec un Developer ID et notarisé par Apple. L'interface existe en dix langues.

**Il se met à jour tout seul.** Quand une nouvelle version est publiée ici, Gramatix la propose dans Réglages, Général, Mise à jour. Il demande une fois par jour à GitHub, sans compte et sans rien sur toi, et un interrupteur coupe ça. Il n'installe rien sans ton clic, et rien qui ne soit signé par la même équipe que la copie qui tourne.

**C'est une première version.** Elle est utilisée tous les jours sur le Mac de son auteur. Si quelque chose ne va pas, ou si tu as une idée, passe par les onglets Signaler et Feature dans l'application.

## Vie privée

- **Pas de compte, pas de télémétrie, aucun serveur à moi.** Il n'y a rien à créer et rien où se connecter.
- **Ton texte va au fournisseur que tu as configuré, et nulle part ailleurs.** Aucune copie n'est gardée ailleurs que sur ton disque.
- **Les clés d'API vivent dans le trousseau de macOS**, jamais dans un fichier ni dans une préférence.
- **L'historique, la mémoire et le journal restent sur ton Mac**, sous Application Support. Le journal est élagué au bout de cinq jours.
- **La prononciation ne quitte jamais ton Mac** : elle emploie les voix intégrées à macOS.
- **Les deux onglets communautaires sont la seule autre chose qui sort, et seulement quand tu agis.** Une demande de fonctionnalité est publique, c'est son but. Un signalement est lisible par toi et par moi, par personne d'autre. Ton identité iCloud n'est jamais montrée : CloudKit donne à l'application un identifiant opaque, qui sert à ne compter ton vote qu'une fois. Ce n'est ni un nom ni une adresse.

## Limites

- La qualité de ce que tu lis est celle du modèle que tu as connecté. Un petit modèle gratuit corrige et traduit bien ; il écrit une explication de grammaire plus maladroite qu'un modèle haut de gamme. Tu peux changer d'avis quand tu veux.
- Un modèle peut se tromper, avec aplomb. Lis la correction avant de la prendre. C'est pour ça que la flèche qui remplace ton texte est un bouton et pas un automatisme.
- Gramatix n'est pas un moteur grammatical. Il n'a pas de base de règles à lui, contrairement à Antidote. Il demande à un modèle et présente bien la réponse.
- Il n'est pas en bac à sable et il n'est pas sur le Mac App Store. Lire une sélection dans une autre application réclame l'API d'Accessibilité, que le bac à sable interdit, et le Store exige le bac à sable. C'est une impasse assumée, pas un oubli.

## Le compiler soi-même

Swift, SwiftUI et AppKit, Xcode 26, aucune dépendance. 62 fichiers source, environ 27 000 lignes. Les commentaires du code sont en français et se lisent comme un journal d'ingénierie : la plupart des décisions non évidentes portent la mesure ou la ligne de journal qui les a imposées.

```sh
git clone https://github.com/emmgr23/Gramatix.git
cd Gramatix
open Gramatix.xcodeproj
```

Mets ton propre identifiant d'équipe dans Signing and Capabilities. La cible porte un entitlement, le conteneur CloudKit `iCloud.com.emm.Gramatix`, qui est le mien et dans lequel ta compilation ne peut pas écrire. Soit tu le pointes vers un conteneur à toi et tu importes `CloudKit/gramatix-feature.ckdb` (voir [CloudKit/FEATURE_CLOUDKIT.md](CloudKit/FEATURE_CLOUDKIT.md)), soit tu vides le réglage `CODE_SIGN_ENTITLEMENTS`, ce qui laisse tout fonctionner sauf les onglets Feature et Signaler.

## Licence

[GPL-3.0](LICENSE). Utilise-le, étudie-le, modifie-le, redistribue-le. Si tu distribues une version modifiée, elle reste sous GPL et tu publies tes changements. C'est la seule condition, et c'est la raison pour laquelle cette licence a été choisie plutôt que MIT : le travail reste ouvert pour celui qui viendra après.

Le nom Gramatix et son icône ne sont pas couverts par la licence.

<sub>Les captures montrent la vraie application.</sub>
