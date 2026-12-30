# Publier sans rien faire

Depuis le 30 décembre 2026, chaque poussée sur `main` qui change
`MARKETING_VERSION` publie une version toute seule : GitHub loue un Mac,
compile, signe, fait notariser par Apple, agrafe, fabrique le DMG et crée la
version. La machine d'en face voit ensuite son crayon clignoter.

**Monter la version est le seul geste qui publie.** Dix commits de suite ne
font pas dix versions : le travail s'arrête immédiatement si la version lue
dans le projet existe déjà sur GitHub.

C'est gratuit : GitHub ne facture pas ses exécuteurs standard sur les dépôts
publics, macOS compris.

---

## Les cinq secrets, une seule fois

Ils se collent dans **Settings → Secrets and variables → Actions → New
repository secret**, sur `github.com/emmgr23/Gramatix`.

Personne d'autre que toi ne peut les produire : ce sont tes identifiants.

### 1 et 2. Le certificat `DEVELOPER_ID_P12_BASE64` et son mot de passe

Ouvre **Trousseaux d'accès**, catégorie *Mes certificats*. Trouve
« Developer ID Application: emmanuel grand (4YP5DUU8MU) », clic droit,
**Exporter**. Choisis le format `.p12`, enregistre sur le bureau, et donne-lui
un mot de passe que tu inventes maintenant.

Puis, dans le Terminal :

    base64 -i ~/Desktop/Certificates.p12 | pbcopy

Le contenu est dans ton presse-papiers. Colle-le dans le secret
`DEVELOPER_ID_P12_BASE64`.

Le mot de passe que tu viens d'inventer va dans `DEVELOPER_ID_P12_PASSWORD`.

Supprime le `.p12` du bureau ensuite : il contient ta clé privée.

### 3. Le profil `PROVISIONING_PROFILE_BASE64`

Xcode en a fabriqué un tout seul lors du premier archivage, parce que
l'application réclame le conteneur iCloud. Pour le retrouver et le copier :

    ls -t ~/Library/Developer/Xcode/UserData/Provisioning\ Profiles/*.provisionprofile | head -1

Vérifie que c'est le bon, il doit parler de Gramatix :

    security cms -D -i "$(ls -t ~/Library/Developer/Xcode/UserData/Provisioning\ Profiles/*.provisionprofile | head -1)" | plutil -extract Name raw -o - -

Puis :

    base64 -i "$(ls -t ~/Library/Developer/Xcode/UserData/Provisioning\ Profiles/*.provisionprofile | head -1)" | pbcopy

**Celui-ci expire au bout d'un an.** Le jour où la publication échouera en
disant que le profil n'est plus valable, il suffira de refaire ces trois
lignes. C'est le seul entretien de toute la chaîne.

### 4 et 5. La notarisation

`NOTARY_APPLE_ID` : ton identifiant Apple, celui du compte développeur.

`NOTARY_PASSWORD` : le mot de passe d'application créé le 29 décembre sur
account.apple.com, section *Sign-In and Security*, *App-Specific Passwords*.
C'est celui qui ressemble à `abcd-efgh-ijkl-mnop`. Si tu ne l'as plus, refais-en
un : ça ne casse rien.

L'identifiant d'équipe n'est pas un secret, il est écrit dans le fichier du
workflow. Il est lisible dans n'importe quelle application signée.

---

## Vérifier que ça marche

Onglet **Actions** du dépôt. Monte `MARKETING_VERSION`, pousse, et regarde.
Compte une dizaine de minutes, la notarisation est le long moment.

Si quelque chose casse, l'étape fautive est en rouge et son journal dit quoi.
Rien n'est publié tant que tout n'a pas été vérifié, exactement comme dans le
script local.

## Et le script local alors ?

`Outils/publier.sh` reste là, et reste valable. Il sert quand on veut publier
depuis la machine sans passer par GitHub, ou pour comprendre ce que fait le
workflow : les deux suivent les mêmes étapes dans le même ordre.
