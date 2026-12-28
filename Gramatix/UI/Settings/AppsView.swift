//
//  AppsView.swift
//  Gramatix
//
//  « MES APPLICATIONS » : CE QUE LA MÊME PERSONNE A FAIT D'AUTRE.
//
//  Repris de `Vigyl/Interface/VueApps.swift`, à la demande d'emm le 28/12 :
//  « fais exactement comme on a fait dans Remote Desktop, NabuKey, Calib,
//  Plasma ». Même structure : la fiche de l'application courante en haut, puis
//  la grille de celles qui sont disponibles, puis, à part, celles qui ne le
//  sont pas encore.
//
//  TROIS RÈGLES REPRISES TELLES QUELLES, ET CHACUNE A SA RAISON.
//
//    1. LES IMAGES SONT EMBARQUÉES, PAS TÉLÉCHARGÉES. Une grille d'icônes qui
//       va chercher ses visuels ouvre une connexion à chaque ouverture de la
//       page, et trahit donc que la page a été ouverte. Gramatix ne contacte
//       personne pour s'afficher. Les fichiers viennent du catalogue de Vigyl,
//       lui-même produit depuis emmgr.dev.
//
//    2. UNE APPLICATION SANS LIEN N'EST PAS SORTIE. Pas de bouton grisé, pas
//       de « bientôt » cliquable qui ne mène nulle part : elle est dans un
//       second groupe, sans lien, avec son icône et sa phrase.
//
//    3. LE NOM DE L'AUTEUR N'EST ÉCRIT NULLE PART. C'est sa demande depuis le
//       1er novembre, et elle vaut ici comme ailleurs.
//
//  GRAMATIX NE SE LISTE PAS ELLE-MÊME. Elle est la fiche du haut, avec son
//  icône, sa version et ce qu'elle fait. Se remettre dans la grille d'en
//  dessous ferait doublon, et c'est déjà le choix fait dans Vigyl.
//
//  LIENS VÉRIFIÉS LE 28/12. Les six liens de boutique viennent du catalogue de
//  Vigyl, relu le 22 décembre dans l'App Store public. Les trois dépôts GitHub
//  ont été vérifiés le 28 décembre par une lecture anonyme (`git ls-remote`
//  sans identifiants) : un dépôt privé aurait réclamé un mot de passe.
//

import AppKit
import SwiftUI

/// Une application du même auteur. Sans lien : elle n'est pas encore sortie.
private struct OtherApp: Identifiable {
    let id: String
    let name: String
    let platforms: String
    let blurb: BoardText
    var link: String? = nil
    var store = "App Store"
    /// Faux quand il n'existe pas de capture : l'icône en grand en tient lieu,
    /// sur un dégradé, pour que la carte garde la même silhouette que ses
    /// voisines.
    var hasShot = true

    static let available: [OtherApp] = [
        .init(id: "kvm", name: "Remote Desktop", platforms: "iPhone, iPad, Mac",
              blurb: BoardText(en: "Control a computer remotely, over VNC or through a KVM device.",
                               fr: "Contrôler un ordinateur à distance, par VNC ou par un boîtier KVM."),
              link: "https://apps.apple.com/app/id6825457720"),
        .init(id: "nabukey", name: "NabuKey", platforms: "iPhone, iPad",
              blurb: BoardText(en: "A keyboard that dictates, corrects and translates, with themes you build yourself.",
                               fr: "Un clavier avec dictée, correction et traduction, et des thèmes à composer."),
              link: "https://apps.apple.com/app/id6807318805"),
        .init(id: "silim", name: "Silim", platforms: "iPhone, iPad",
              blurb: BoardText(en: "An RSS reader and a browser that blocks ads and trackers.",
                               fr: "Un lecteur RSS et un navigateur qui bloque les publicités et les traqueurs."),
              link: "https://apps.apple.com/app/id6804481963", hasShot: false),
        .init(id: "plasma", name: "Plasma Ball", platforms: "Mac",
              blurb: BoardText(en: "An animated 3D plasma ball, as your wallpaper.",
                               fr: "Une boule de plasma en 3D, animée, en fond d'écran."),
              link: "https://apps.apple.com/app/id6807157622"),
        .init(id: "calib", name: "Calib", platforms: "Mac",
              blurb: BoardText(en: "Full-screen test patterns to set up a projector, a TV or a monitor.",
                               fr: "Des mires en plein écran pour régler un projecteur, une télé ou un moniteur."),
              link: "https://apps.apple.com/app/id6832501235"),
        .init(id: "synapsdex", name: "Synapsdex", platforms: "Chrome",
              blurb: BoardText(en: "A side panel in X to prepare your replies and your posts.",
                               fr: "Un panneau dans X pour préparer ses réponses et ses posts."),
              link: "https://chromewebstore.google.com/detail/synapsdex/dlbcdaecibhalkjebnjoaklfmakjfoml",
              store: "Chrome Web Store"),
        .init(id: "vigyl", name: "Vigyl", platforms: "Mac",
              blurb: BoardText(en: "Watches what starts on its own and what talks to the internet, and explains it.",
                               fr: "Surveille ce qui démarre tout seul et ce qui parle à internet, et l'explique."),
              link: "https://github.com/emmgr23/vigyl", store: "GitHub"),
        // EKO EST L'ANCIEN ENKI AUDIO, et le dossier Xcode/Eko est un vieux
        // projet Raspberry dont le nom a été repris. La carte montrait donc
        // l'icône et le texte du mauvais projet : un outil réseau, là où c'est
        // un studio audio. Icône et capture viennent de MaskDot.
        .init(id: "eko", name: "Eko", platforms: "Mac",
              blurb: BoardText(en: "Capture the sound of any app or the whole Mac, shape it, and send it anywhere.",
                               fr: "Capter le son de n'importe quelle application ou de tout le Mac, le travailler, l'envoyer où tu veux."),
              link: "https://github.com/emmgr23/eko", store: "GitHub"),
    ]

    static let comingSoon: [OtherApp] = [
        .init(id: "nemeka", name: "Nemeka", platforms: "Mac",
              blurb: BoardText(en: "The AI models of your choice in one window, with agents and dictation.",
                               fr: "Les modèles d'IA de ton choix dans une fenêtre, avec des agents et la dictée.")),
    ]
}

// MARK: - La page

struct AppsView: View {

    var body: some View {
        SectionPage(subtitle: bt(BoardPhrase.appsBlurb)) {
            selfCard
            SectionHeading(bt(BoardPhrase.appsAvailable))
            grid
            VStack(alignment: .leading, spacing: 10) {
                SectionHeading(bt(BoardPhrase.appsComingSoon))
                comingSoon
            }
        }
    }

    /// 230 points : deux cartes dans une fenêtre étroite, quatre sur une large.
    private let columns = [GridItem(.adaptive(minimum: 230), spacing: 14, alignment: .top)]

    /// Gramatix elle-même : son icône vivante, prise à l'application plutôt
    /// qu'au catalogue, donc toujours celle de la build en cours.
    private var selfCard: some View {
        HStack(alignment: .top, spacing: 16) {
            Image(nsImage: NSApplication.shared.applicationIconImage)
                .resizable().interpolation(.high)
                .frame(width: 60, height: 60)
            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(verbatim: "Gramatix")
                        .font(.system(size: 17, weight: .semibold))
                    Text(verbatim: Self.version)
                        .font(.system(size: 12.5).monospacedDigit())
                        .foregroundStyle(BoardStyle.faint)
                }
                Text(bt(BoardPhrase.appsSelf))
                    .font(.system(size: 13))
                    .foregroundStyle(BoardStyle.dim)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    Link(bt(BoardPhrase.sourceCode), destination: BoardLinks.repo)
                    Text(verbatim: "·").foregroundStyle(BoardStyle.faint)
                    Link(bt(BoardPhrase.licence), destination: BoardLinks.licence)
                }
                .font(.system(size: 12, weight: .medium))
                .padding(.top, 1)
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .boardCard(16)
    }

    private static var version: String {
        let i = Bundle.main.infoDictionary
        return "\(i?["CFBundleShortVersionString"] as? String ?? "?") (\(i?["CFBundleVersion"] as? String ?? "?"))"
    }

    private var grid: some View {
        LazyVGrid(columns: columns, spacing: 14) {
            ForEach(OtherApp.available) { AppCard(app: $0) }
        }
    }

    /// Pas de carte, pas de lien, pas de bouton mort : une ligne qui dit ce que
    /// c'est et qu'on l'attend.
    private var comingSoon: some View {
        LazyVGrid(columns: columns, spacing: 14) {
            ForEach(OtherApp.comingSoon) { app in
                HStack(alignment: .top, spacing: 11) {
                    Image("app-\(app.id)-icone")
                        .resizable().interpolation(.high)
                        .frame(width: 36, height: 36)
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 7) {
                            Text(verbatim: app.name)
                                .font(.system(size: 13.5, weight: .semibold))
                            Text(bt(BoardPhrase.appsSoonBadge))
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(BoardStyle.dim)
                                .padding(.horizontal, 6)
                                .frame(height: 17)
                                .background(Color.primary.opacity(0.07), in: Capsule())
                        }
                        Text(bt(app.blurb))
                            .font(.system(size: 12))
                            .foregroundStyle(BoardStyle.dim)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }
}

// MARK: - Une carte

/// La capture en haut, l'icône et le nom dessous. Toute la carte ouvre la
/// boutique : une cible de la taille de la carte vaut mieux qu'un lien de la
/// taille d'un mot.
private struct AppCard: View {
    let app: OtherApp
    @State private var hovering = false

    var body: some View {
        Button {
            if let url = app.link.flatMap(URL.init(string:)) { NSWorkspace.shared.open(url) }
        } label: {
            VStack(alignment: .leading, spacing: 0) {
                thumbnail
                VStack(alignment: .leading, spacing: 9) {
                    HStack(spacing: 10) {
                        Image("app-\(app.id)-icone")
                            .resizable().interpolation(.high)
                            .frame(width: 38, height: 38)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: app.name)
                                .font(.system(size: 14, weight: .semibold))
                            Text(verbatim: app.platforms)
                                .font(.system(size: 11.5))
                                .foregroundStyle(BoardStyle.faint)
                        }
                        Spacer(minLength: 0)
                    }
                    Text(bt(app.blurb))
                        .font(.system(size: 12.5))
                        .foregroundStyle(BoardStyle.dim)
                        .multilineTextAlignment(.leading)
                        // Deux lignes réservées : les cartes d'une rangée
                        // gardent la même hauteur quoi qu'elles disent.
                        .lineLimit(2, reservesSpace: true)
                    HStack(spacing: 5) {
                        Text(verbatim: app.store)
                        Image(systemName: "arrow.up.right")
                            .font(.system(size: 9.5, weight: .bold))
                    }
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                }
                .padding(13)
            }
            .background(BoardStyle.card)
            .clipShape(.rect(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(hovering ? Color.accentColor.opacity(0.55) : BoardStyle.hairline,
                              lineWidth: 1))
            .contentShape(.rect(cornerRadius: 14))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(.snappy(duration: 0.18), value: hovering)
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isLink)
        .accessibilityLabel(Text(verbatim: "\(app.name), \(bt(app.blurb)) \(app.store)"))
    }

    /// LA VIGNETTE EST UNE BOÎTE QUI SE REMPLIT, PAS UNE IMAGE QU'ON CADRE.
    ///
    /// LE DÉBORDEMENT DU 28/12 VENAIT DE L'ORDRE DES MODIFICATEURS. La capture
    /// portait `.scaledToFill()` puis `.frame(height: 118).clipped()`. Un
    /// cadre qui ne fixe QUE la hauteur laisse la largeur libre : une capture
    /// en 3 sur 1, comme celle d'Eko, s'étalait donc bien au delà de sa carte,
    /// par dessus la carte voisine, et `clipped()` rognait sur un cadre déjà
    /// trop large. Les cartes de la seconde rangée se chevauchaient.
    ///
    /// Ici c'est un `Color.clear` qui définit la boîte, en hauteur ET en
    /// largeur, l'image n'est qu'une décoration posée dessus, et le rognage se
    /// fait sur cette boîte. Une capture de n'importe quel format est alors
    /// remplie et recadrée, jamais étirée, et ne sort jamais de sa carte.
    private var thumbnail: some View {
        Color.clear
            .frame(maxWidth: .infinity)
            // 16 sur 9, le format des captures du catalogue.
            .frame(height: 118)
            .overlay {
                if app.hasShot {
                    Image("app-\(app.id)-vue")
                        .resizable().interpolation(.high)
                        .scaledToFill()
                } else {
                    LinearGradient(colors: [Color(red: 0.13, green: 0.22, blue: 0.42),
                                            Color(red: 0.05, green: 0.08, blue: 0.16)],
                                   startPoint: .top, endPoint: .bottom)
                        .overlay {
                            Image("app-\(app.id)-icone")
                                .resizable().interpolation(.high)
                                .scaledToFit()
                                .padding(24)
                        }
                }
            }
            .clipped()
    }
}
