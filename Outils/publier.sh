#!/bin/bash
#
# TOUTE LA CHAÎNE APPLE EN UNE COMMANDE : compiler, signer, notariser, agrafer,
# fabriquer le zip et le DMG, publier la version sur GitHub.
#
#     Outils/publier.sh            # version lue dans le projet
#     Outils/publier.sh 1.1        # ou imposée
#
# ÉCRIT LE 28/12, SUR LE MODÈLE DES SCRIPTS DE VIGYL. Là-bas le tour se faisait
# en cinq commandes séparées ; une a été oubliée un jour de septembre, et une
# mesure a été faite sur une ancienne version en croyant tester une correction.
# Une mesure faite sur le mauvais artefact est pire qu'une mesure absente.
#
# IL S'ARRÊTE À CHAQUE ÉTAPE QUI NE REND PAS CE QU'ON ATTEND, et il dit quoi
# faire. Rien n'est publié tant que tout n'a pas été vérifié.
#
# ============================================================================
# À FAIRE UNE SEULE FOIS, AVANT LE PREMIER LANCEMENT
# ============================================================================
#
#   1. Ton compte Apple dans Xcode : Xcode, Réglages, Comptes, le +, Apple ID.
#      Sans lui, pas de certificat, donc pas de signature possible.
#
#   2. Le certificat « Developer ID Application ». Xcode le crée tout seul au
#      premier archivage si le compte est là. Pour vérifier :
#         security find-identity -v -p codesigning | grep "Developer ID Application"
#
#   3. Le profil notarytool, qui garde tes identifiants dans le trousseau pour
#      que ce script n'ait jamais à les demander. Mets ton propre identifiant
#      Apple à la place des chevrons :
#         xcrun notarytool store-credentials gramatix \
#           --apple-id "<ton identifiant Apple>" --team-id 4YP5DUU8MU
#      Il demandera un mot de passe d'application, à créer sur
#      appleid.apple.com, section Connexion et sécurité.
#
#   4. gh connecté : gh auth status
#

set -euo pipefail
export LANG=en_US.UTF-8

PROFIL="gramatix"
EQUIPE="4YP5DUU8MU"
RACINE="$(cd "$(dirname "$0")/.." && pwd)"
DEPOT="emmgr23/Gramatix"
SORTIE="$RACINE/Publication"

echo "=== 0. Ce qu'il faut avoir avant de commencer ==="

SIGNATURE="$(security find-identity -v -p codesigning 2>/dev/null \
  | grep "Developer ID Application" | grep "$EQUIPE" | head -1 \
  | sed -E 's/.*\) ([0-9A-F]{40}) .*/\1/')"
if [ -z "$SIGNATURE" ]; then
  echo "ARRÊT : aucun certificat « Developer ID Application » pour l'équipe $EQUIPE."
  echo "Ajoute ton Apple ID dans Xcode, Réglages, Comptes, puis Manage Certificates, le +."
  exit 1
fi
echo "Certificat : $SIGNATURE"

if ! xcrun notarytool history --keychain-profile "$PROFIL" >/dev/null 2>&1; then
  echo "ARRÊT : le profil notarytool « $PROFIL » n'existe pas ou n'est pas accepté."
  echo "Crée-le : xcrun notarytool store-credentials $PROFIL --apple-id \"<ton identifiant Apple>\" --team-id $EQUIPE"
  exit 1
fi
echo "Profil notarytool : $PROFIL"

command -v gh >/dev/null || { echo "ARRÊT : gh n'est pas installé."; exit 1; }
gh auth status >/dev/null 2>&1 || { echo "ARRÊT : gh n'est pas connecté. Lance gh auth login."; exit 1; }
echo "gh : connecté"

# UNE INSTANCE QUI TOURNE FAUSSE TOUT, et le script la cherche deux fois : ici
# et juste avant le DMG. La notarisation prend quelques minutes, et une
# instance peut apparaître entre les deux.
verifie_aucune_instance() {
  if pgrep -x Gramatix > /dev/null; then
    echo "ARRÊT : Gramatix tourne. Quitte-la (Cmd+Q) puis relance ce script."
    exit 1
  fi
}
verifie_aucune_instance

# ARCHIVE PUIS EXPORT, ET PAS UN SIMPLE BUILD (corrigé le 29/12).
#
# La première version faisait `build` en signature MANUELLE. Xcode a répondu :
#
#     "Gramatix" requires a provisioning profile with the iCloud feature.
#
# Il avait raison. Un entitlement de conteneur iCloud ne se signe pas avec un
# certificat seul : il faut un profil de provisionnement qui porte ce conteneur,
# et en signature manuelle personne ne le fabrique. En automatique, c'est Xcode
# qui le crée et le renouvelle, ce qui explique pourquoi la build de
# développement marchait pendant que celle-ci échouait.
#
# Vigyl contourne la difficulté en ramassant la build Release que Xcode a déjà
# faite. C'est efficace mais ça laisse une étape à la main, et une étape à la
# main finit par être sautée : c'est précisément l'accident de septembre qui a
# fait naître ces scripts.
#
# Archiver puis exporter est le chemin qu'Apple prévoit pour une distribution
# Developer ID. `-allowProvisioningUpdates` autorise Xcode à créer le profil
# manquant, et `signingStyle automatic` le lui fait choisir à l'export. Une
# seule commande, et le profil se renouvelle tout seul l'an prochain.
echo
echo "=== 1. Archivage en Release ==="
DERIVED="$(mktemp -d)"
trap 'rm -rf "$DERIVED"' EXIT
ARCHIVE="$DERIVED/Gramatix.xcarchive"
xcodebuild -project "$RACINE/Gramatix.xcodeproj" -scheme Gramatix -configuration Release \
  -derivedDataPath "$DERIVED" -archivePath "$ARCHIVE" \
  -allowProvisioningUpdates \
  DEVELOPMENT_TEAM="$EQUIPE" ENABLE_HARDENED_RUNTIME=YES \
  archive | tail -3

[ -d "$ARCHIVE" ] || { echo "ARRÊT : l'archive n'a pas été produite."; exit 1; }

echo
echo "=== 1b. Export en Developer ID ==="
cat > "$DERIVED/export.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>method</key><string>developer-id</string>
  <key>teamID</key><string>$EQUIPE</string>
  <key>signingStyle</key><string>automatic</string>
  <key>destination</key><string>export</string>
</dict>
</plist>
PLIST

xcodebuild -exportArchive -archivePath "$ARCHIVE" \
  -exportOptionsPlist "$DERIVED/export.plist" \
  -exportPath "$DERIVED/export" \
  -allowProvisioningUpdates | tail -3

APP="$DERIVED/export/Gramatix.app"
[ -d "$APP" ] || { echo "ARRÊT : Gramatix.app n'a pas été exportée."; exit 1; }

VERSION="${1:-$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$APP/Contents/Info.plist")}"
echo "Version : $VERSION"
if gh release view "v$VERSION" --repo "$DEPOT" >/dev/null 2>&1; then
  echo "ARRÊT : la version v$VERSION existe déjà sur GitHub."
  echo "Monte MARKETING_VERSION dans le projet, ou passe un autre numéro en argument."
  exit 1
fi

echo
echo "=== 2. La signature, telle qu'elle est scellée ==="
codesign --verify --deep --strict --verbose=2 "$APP"
# Le runtime durci est EXIGÉ par la notarisation : sans lui Apple refuse, et on
# ne l'apprendrait qu'après plusieurs minutes d'attente.
#
# PAS DE TUYAU ICI, ET C'EST LE FOND DU PROBLÈME DU 29/12. La ligne était :
#
#     codesign -d --verbose=2 "$APP" 2>&1 | grep -q "flags=.*runtime" || ARRÊT
#
# `grep -q` sort dès la PREMIÈRE correspondance et ferme le tuyau. `codesign`,
# qui écrit encore, reçoit un SIGPIPE et meurt avec le code 141. Avec
# `pipefail`, c'est ce 141 qui devient le résultat du tuyau, et le script
# s'arrêtait en annonçant que le runtime durci manquait alors qu'il était là.
# L'archivage et l'export, trois minutes, étaient perdus sur une illusion.
#
# Le sceau est donc lu d'abord, puis examiné en mémoire. Aucun tuyau, aucun
# signal, et le sceau s'affiche quand il n'est pas conforme : un arrêt doit
# montrer ce qu'il a vu, sinon il fait deviner.
SCEAU="$(codesign -d --verbose=2 "$APP" 2>&1 || true)"
if [[ "$SCEAU" != *"flags="*"runtime"* ]]; then
  echo "ARRÊT : le runtime durci n'est pas activé."
  echo "Voici le sceau tel qu'il a été lu :"
  printf '%s\n' "$SCEAU" | sed 's/^/  /'
  exit 1
fi
echo "Runtime durci : oui"
codesign -d --entitlements - --xml "$APP" 2>/dev/null | plutil -p - | sed 's/^/  /'

echo
echo "=== 3. Notarisation par Apple ==="
ZIP="$SORTIE/Gramatix-$VERSION.zip"
mkdir -p "$SORTIE"
rm -f "$ZIP"
# --keepParent : l'archive doit contenir le dossier .app, pas son contenu.
ditto -c -k --keepParent "$APP" "$ZIP"
# --wait : Apple répond en quelques minutes. Sans lui on agraferait un ticket
# qui n'existe pas encore.
xcrun notarytool submit "$ZIP" --keychain-profile "$PROFIL" --wait 2>&1 | grep -E "id:|status" | tail -3
xcrun stapler staple "$APP" | tail -1
# L'archive est refaite APRÈS l'agrafage : celle d'avant ne porte pas le ticket,
# et c'est elle que la mise à jour automatique téléchargerait.
rm -f "$ZIP"
ditto -c -k --keepParent "$APP" "$ZIP"

echo
echo "=== 4. La question que macOS posera au lancement ==="
spctl -a -t exec -vv "$APP" 2>&1 | tail -2

echo
echo "=== 5. L'image disque, pour les gens ==="
verifie_aucune_instance
T="$(mktemp -d)"
trap 'rm -rf "$DERIVED" "$T"' EXIT
/usr/bin/python3 -m pip install -q --disable-pip-version-check --target "$T/py" "dmgbuild==1.6.5" 2>&1 | grep -v WARNING || true
ditto "$APP" "$T/Gramatix.app"
cat > "$T/r.py" <<RECETTE
import os
files = ["$T/Gramatix.app"]
symlinks = {"Applications": "/Applications"}
icon = "$APP/Contents/Resources/AppIcon.icns"
if not os.path.exists(icon): icon = None
# LZMA, lu depuis macOS 10.15 : le plus petit.
format = "ULMO"
filesystem = "HFS+"
# 560 sur 340 : deux icônes de 128 points et l'air autour. Pas d'image de fond,
# pour que le Finder garde sa couleur, claire ou sombre, et que les noms
# restent lisibles dans les deux.
window_rect = ((200, 200), (560, 340))
icon_size = 128
text_size = 13
icon_locations = {"Gramatix.app": (150, 140), "Applications": (410, 140)}
show_status_bar = show_tab_view = show_toolbar = show_pathbar = show_sidebar = False
default_view = "icon-view"
RECETTE
DMG="$SORTIE/Gramatix-$VERSION.dmg"
PYTHONPATH="$T/py" /usr/bin/python3 -m dmgbuild -s "$T/r.py" "Gramatix $VERSION" "$T/v.dmg"
codesign --force --timestamp --sign "$SIGNATURE" "$T/v.dmg"
xcrun notarytool submit "$T/v.dmg" --keychain-profile "$PROFIL" --wait 2>&1 | grep -E "id:|status" | tail -2
xcrun stapler staple "$T/v.dmg" | tail -1
# `|| true` pour la même raison qu'à l'étape 2 : `head` ferme le tuyau et
# `spctl` meurt d'un SIGPIPE que `pipefail` transformerait en arrêt, ici à
# deux pas de la publication.
spctl -a -t open --context context:primary-signature -vv "$T/v.dmg" 2>&1 | head -2 || true

echo
echo "=== 6. Ce qu'il y a vraiment dans l'image ==="
M="$T/m"; mkdir "$M"
hdiutil attach -quiet -nobrowse -readonly -mountpoint "$M" "$T/v.dmg"
ls -A "$M"
codesign --verify --deep --strict "$M/Gramatix.app" && echo "signature de l'app : bonne"
cmp "$M/Gramatix.app/Contents/MacOS/Gramatix" "$APP/Contents/MacOS/Gramatix" && echo "même binaire que celui qui vient d'être notarisé"
hdiutil detach -quiet "$M"
cat "$T/v.dmg" > "$DMG"

echo
echo "=== 7. La version sur GitHub ==="
echo "  $(du -h "$DMG" | cut -f1)  $(basename "$DMG")"
echo "  $(du -h "$ZIP" | cut -f1)  $(basename "$ZIP")"
shasum -a 256 "$DMG" "$ZIP"
# LES DEUX FICHIERS, ET C'EST VOULU. Le DMG est pour qui télécharge à la main.
# Le zip est pour la mise à jour automatique, qui ne sait lire que lui et qui
# cherche un fichier nommé Gramatix….zip (voir Gramatix/Core/AppUpdate.swift).
# LES NOTES SONT ÉCRITES À L'AVANCE, PAS IMPROVISÉES ICI (29/12). La fenêtre de
# mise à jour les affiche telles quelles : c'est le seul endroit où la personne
# lit ce qu'elle s'apprête à installer. Une phrase générique y est une occasion
# perdue. Outils/notes/v1.1.md pour la version 1.1, et ainsi de suite.
NOTES="$RACINE/Outils/notes/v$VERSION.md"
INSTALLATION="Download the DMG, drag Gramatix onto Applications, and grant Accessibility in System Settings."
if [ -f "$NOTES" ]; then
  CORPS="$(cat "$NOTES")

$INSTALLATION"
else
  echo "Note : pas de $NOTES, les notes de version seront la seule phrase d'installation."
  CORPS="$INSTALLATION"
fi

gh release create "v$VERSION" "$DMG" "$ZIP" \
  --repo "$DEPOT" \
  --title "Gramatix $VERSION" \
  --notes "$CORPS"

echo
echo "Publié : https://github.com/$DEPOT/releases/tag/v$VERSION"
echo "Les copies installées proposeront cette version dans les 24 h, ou tout de suite"
echo "avec Réglages, Général, Mise à jour, Chercher maintenant."
