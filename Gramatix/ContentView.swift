//
//  ContentView.swift
//  Gramatix
//
//  Main window root: a sidebar (General / Integrations / Appearance) + detail.
//

import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// A behind-window `NSVisualEffectView` for the main window's Liquid Glass look.
/// macOS 26 renders this material as Liquid Glass, and `behindWindow` blending
/// makes it refract the desktop. Wrapped as an `NSViewRepresentable` so it lives
/// correctly inside the SwiftUI hierarchy (adding the effect view directly as a
/// subview of the hosting view is unsupported and breaks the layout).
struct LiquidGlassBackdrop: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .underWindowBackground
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }
    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}

enum SidebarItem: String, CaseIterable, Identifiable {
    case profile, memory, general, workspace, history, feedback, report, integrations, advanced
    case apps, help
    case control   // [CONTROL BETA]
    var id: String { rawValue }

    var title: String {
        switch self {
        case .profile:      return "Profile"
        case .memory:       return "Memory"
        case .general:      return "General"
        case .integrations: return "API"
        case .workspace:    return "Cards"
        case .history:      return "History"
        case .feedback:     return "Feature"
        case .report:       return "Report"
        case .apps:         return "My apps"
        case .advanced:     return "Advanced"
        case .help:         return "Help"
        case .control:      return "Control"   // [CONTROL BETA]
        }
    }
    var icon: String {
        switch self {
        case .profile:      return "person.fill"
        case .memory:       return "brain.head.profile"
        case .general:      return "gearshape.fill"
        case .integrations: return "puzzlepiece.extension.fill"
        case .workspace:    return "square.stack.3d.up.fill"
        case .history:      return "clock.arrow.circlepath"
        case .feedback:     return "lightbulb.fill"
        case .report:       return "exclamationmark.bubble.fill"
        case .apps:         return "square.grid.2x2.fill"
        case .advanced:     return "ladybug.fill"
        case .help:         return "questionmark.circle.fill"
        case .control:      return "circle.hexagongrid.fill"   // [CONTROL BETA]
        }
    }

    /// Golden Gate "restored colour" sidebar icons — a coloured rounded-square
    /// glyph per item, exactly like the System Settings sidebar.
    var tint: Color {
        switch self {
        case .profile:      return .indigo
        case .memory:       return .mint
        case .general:      return .gray
        case .workspace:    return .orange
        case .history:      return .purple
        case .feedback:     return .yellow
        case .report:       return .red
        case .apps:         return .green
        case .integrations: return .teal
        case .advanced:     return .pink
        case .help:         return .blue
        case .control:      return .cyan   // [CONTROL BETA]
        }
    }
}

//
//  LE MENU DE L'APPLICATION : UNE PILULE, EN HAUT, AU MILIEU.
//
//  La barre latérale est abandonnée. Elle mangeait un quart de la fenêtre pour
//  huit lignes, elle imposait à chaque section une hauteur de départ différente,
//  et elle ne s'est jamais alignée correctement avec les trois pastilles.
//
//  Ce menu-ci tient en trois idées, et c'est tout :
//
//    1. UNE SEULE PILULE, CENTRÉE. Toutes les icônes dedans, même taille, même
//       gris. L'active est la seule en couleur : on sait où on est sans lire.
//
//    2. LE TITRE VIT AU-DESSUS. Il annonce la section active, et il change
//       instantanément pour celle qu'on survole : on sait où l'on va avant de
//       cliquer, sans infobulle qui met une seconde à sortir.
//
//    3. LE VIDE AUTOUR EST UNE SORTIE. Le parent rend cette zone cliquable pour
//       revenir au Profil. Le menu ne fait donc rien de plus que le menu.
//

struct SectionMenuBar: View {

    /// Les sections, dans l'ordre d'affichage.
    let items: [SidebarItem]

    /// La section active. Cliquer une icône l'écrit.
    @Binding var selection: SidebarItem

    /// Le nombre à signaler sur une icône (une connexion en panne, par exemple).
    /// Zéro veut dire « rien à dire », et alors rien ne s'affiche.
    var badge: (SidebarItem) -> Int

    /// La langue de l'interface, pour traduire les titres.
    var language: String

    @State private var hovered: SidebarItem?

    /// Le titre affiché : celui qu'on survole s'il y en a un, sinon celui de la
    /// section ouverte. Il n'est jamais vide, donc la ligne ne saute jamais.
    private var label: String {
        UIText.t((hovered ?? selection).title, in: language)
    }

    var body: some View {
        VStack(spacing: 10) {
            Text(label)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(hovered == nil ? Color.secondary : Color.primary)
                .contentTransition(.opacity)
                .animation(.easeOut(duration: 0.12), value: label)
                .frame(height: 19)
                // Le titre n'intercepte pas le clic : sinon il ferait un trou
                // dans la zone de sortie, juste au-dessus de la pilule.
                .allowsHitTesting(false)

            pill
        }
    }

    // MARK: La pilule

    private var pill: some View {
        HStack(spacing: 3) {
            ForEach(items) { item in
                icon(item)
            }
        }
        .padding(5)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5))
        .shadow(color: .black.opacity(0.14), radius: 12, y: 4)
        // La pilule absorbe le clic sur toute sa surface, y compris entre deux
        // icônes : viser à côté d'une icône ne doit pas renvoyer au Profil.
        .contentShape(Capsule())
        .onTapGesture {}
    }

    private func icon(_ item: SidebarItem) -> some View {
        let isActive = item == selection
        let isHovered = hovered == item

        return Button {
            guard !isActive else { return }
            withAnimation(.easeOut(duration: 0.18)) { selection = item }
        } label: {
            Image(systemName: item.icon)
                .font(.system(size: 17, weight: .medium))
                // Blanc sur la pastille pleine, gris sinon : un seul point de
                // contraste dans toute la barre, celui qui compte.
                .foregroundStyle(isActive ? Color.white : Color.secondary)
                .frame(width: 48, height: 38)
                .background {
                    if isActive {
                        // `.tint` et non `Color.accentColor` : c'est la teinte
                        // posée par la fenêtre qui doit gagner, pas celle du
                        // système. Une seule couleur d'accent dans toute l'app.
                        Capsule().fill(.tint)
                    } else if isHovered {
                        Capsule().fill(Color.primary.opacity(0.07))
                    }
                }
                .overlay(alignment: .topTrailing) {
                    if badge(item) > 0 {
                        Circle()
                            .fill(Color.red)
                            .frame(width: 7, height: 7)
                            .overlay(Circle().strokeBorder(Color(nsColor: .windowBackgroundColor),
                                                           lineWidth: 1.5))
                            .offset(x: -5, y: 5)
                    }
                }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { inside in
            if inside { hovered = item }
            else if hovered == item { hovered = nil }
        }
        .animation(.easeOut(duration: 0.12), value: isHovered)
        .accessibilityLabel(UIText.t(item.title, in: language))
    }
}

// MARK: - La fenetre

struct MainWindowView: View {
    @EnvironmentObject var services: ServiceContainer

    /// LA SECTION AFFICHÉE. Une seule source de vérité, une seule valeur.
    /// L'ancien `SidebarRoute` enveloppait cette valeur pour distinguer une
    /// destination « portée à une langue » : ces écrans n'existent plus.
    @State private var section: SidebarItem = .profile

    /// Le guide, pour savoir s'il demande un halo quelque part.
    @ObservedObject private var guide = GramatixGuide.shared

    @AppStorage("onboardingCompleted") private var onboardingCompleted = false

    /// L'ORDRE DU MENU, FIXE ET VOULU : un menu qu'on peut réarranger est un
    /// menu qu'on ne mémorise jamais. Il va de ce qu'on ouvre tous les jours à
    /// ce qu'on n'ouvre qu'en cas de problème.
    ///
    ///   Profil · Cartes · Mémoire · Historique
    ///   API · Feature Requests · Général · Advanced
    /// LE JOURNAL N'EST PAS POUR TOUT LE MONDE (28/12, demande d'emm :
    /// « j'aimerais qu'il n'y ait que moi qui puisse voir le log »).
    ///
    /// L'onglet Avancé montre le journal brut : le texte corrigé dans la
    /// journée, les modèles employés, les adresses des connexions. C'est
    /// l'outil de celui qui répare, pas une rubrique de réglages. Il
    /// n'apparaît donc que pour le compte d'admin, et dans une build lancée
    /// depuis Xcode.
    ///
    /// LA LISTE EST CALCULÉE, PAS CONSTANTE, et c'est ce qui la fait
    /// apparaître toute seule : `isAdmin` est faux tant que CloudKit n'a pas
    /// rendu l'identifiant du compte, et le conteneur de services republie à
    /// ce moment-là. L'onglet se montre donc une seconde après l'ouverture,
    /// sans rien relancer.
    private var menuItems: [SidebarItem] {
        var items = Self.commonItems
        if services.featureBoard.isAdmin { items.append(.advanced) }
        // AIDE EST TOUJOURS LA DERNIÈRE, et c'est une règle, pas un hasard.
        // Une porte de sortie se cherche au même endroit à chaque fois ; si
        // elle se déplaçait selon qu'on est admin ou non, elle cesserait d'être
        // un repère.
        items.append(.help)
        return items
    }

    private static let commonItems: [SidebarItem] = [
        .profile, .workspace, .control /* [CONTROL BETA] */, .memory, .history,
        // FEATURE ET SIGNALER NE SONT PLUS DANS LA PILULE (28/12, demande
        // d'emm : « ça ne prend pas de la place en haut dans la barre des
        // sections »). Ils s'ouvrent depuis Général, en feuille, comme dans
        // NabuKey. Leurs cas existent toujours pour que le menu de la barre
        // des menus puisse encore les viser.
        .integrations, .general, .apps
    ]

    var body: some View {
        VStack(spacing: 0) {
            topBar
            // AUCUN TRAIT ENTRE LE MENU ET LA PAGE. Il y en avait un ; il ne
            // séparait rien que l'espace ne séparait déjà, et il coupait la
            // fenêtre en deux alors qu'on venait justement de lui donner une
            // seule teinte continue.
            content
        }
        // UNE SEULE COUCHE DE FOND, DU HAUT JUSQU'EN BAS.
        //
        // La fenêtre ne peint plus rien elle-même (`backgroundColor = .clear`
        // dans l'AppDelegate) : tout le fond est ici, et il traverse la barre de
        // titre. C'est ce qui supprime le bandeau plus clair qui se voyait
        // derrière les trois pastilles.
        .background {
            Group {
                if services.preferences.liquidGlassWindow {
                    ZStack {
                        LiquidGlassBackdrop()
                        // Assombrissement réglable par-dessus le verre : 0 = pur
                        // et limpide, plus haut = givré, plus dense.
                        Color.black.opacity(services.preferences.liquidGlassWindowOpacity)
                    }
                } else {
                    Color(nsColor: .windowBackgroundColor)
                }
            }
            .ignoresSafeArea()
        }
        // Le contenu remonte sous la barre de titre. Sans ça, macOS réserverait
        // une bande en haut et on retrouverait exactement le bandeau qu'on vient
        // de supprimer. La bande du haut a une hauteur fixe, et son milieu est
        // vide : les trois pastilles s'y posent sans rien recouvrir.
        .ignoresSafeArea()
        // Liquid Glass window: hide the opaque background of EVERY scrollable view
        // in one place — the visibility propagates to all descendant scroll views —
        // so the glass shows through the whole window, not just the edges.
        .scrollContentBackground(services.preferences.liquidGlassWindow ? .hidden : .automatic)
        // AUCUNE BARRE DE DÉFILEMENT DANS CETTE FENÊTRE, JAMAIS.
        //
        // `.never` et non `.hidden` : ce n'est pas un détail. `.hidden` veut dire
        // « masquée SAUF si le système l'exige », et macOS l'exige dès que le
        // réglage « Afficher les barres de défilement » est sur « Toujours ».
        // C'est de là que venait la barre grise permanente au milieu de l'écran
        // Cartes. `.never` ne laisse pas ce cas ouvert. Le modificateur se
        // propage à TOUTES les vues défilantes descendantes.
        .scrollIndicators(.never)
        // App-wide selection/accent colour: a soft sky-cyan instead of the system
        // blue/brown. C'est aussi la couleur de l'icône active dans la pilule.
        .tint(Color(red: 0.20, green: 0.50, blue: 0.85))
        // Keep in sync with the window's contentMinSize (AppDelegate) — the hard
        // floor below which layouts break.
        .frame(minWidth: 1100, minHeight: 740)
        .onAppear { applyPendingSidebar() }
        .onChange(of: services.pendingSidebar) { _, _ in applyPendingSidebar() }
        .sheet(isPresented: Binding(
            get: { !onboardingCompleted },
            set: { if !$0 { onboardingCompleted = true } }
        )) {
            OnboardingView { onboardingCompleted = true }
                .environmentObject(services)
        }
    }

    // MARK: - Le haut de la fenêtre

    /// LA BANDE DU HAUT, IDENTIQUE DANS TOUTES LES SECTIONS.
    ///
    /// Sa hauteur est fixe. C'est ce qui garantit ce qui n'a jamais tenu avec la
    /// barre latérale : le contenu de chaque section commence exactement à la
    /// même hauteur, et les trois pastilles de la fenêtre ne bougent jamais.
    ///
    /// Tout ce qui n'est pas la pilule est une sortie : un clic dans le vide
    /// referme la section et ramène au Profil.
    private var topBar: some View {
        ZStack(alignment: .top) {
            // Attrapable pour déplacer la fenêtre, cliquable pour sortir de la
            // section : voir `WindowTitleDragSurface`.
            WindowTitleDragSurface(onClick: goToProfile)
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            SectionMenuBar(items: menuItems,
                           selection: $section,
                           badge: { simpleBadgeCount($0) },
                           language: services.preferences.appLanguage)
                // 11 POINTS, ET CE NOMBRE EST CALCULÉ, PAS CHOISI.
                //
                // Les trois pastilles de macOS ont leur centre à 20 points du
                // haut de la fenêtre. Le titre fait 19 points de haut, donc son
                // centre tombe à 11 + 9,5 = 20,5. Les deux se lisent sur la même
                // ligne, ce qui est tout l'intérêt d'avoir vidé la barre de titre.
                .padding(.top, 11)
        }
        // 108 points : le titre sur la ligne des pastilles, la pilule dessous,
        // et une respiration égale en dessous d'elle. Cette hauteur est fixe et
        // identique partout : c'est elle qui garantit que toutes les sections
        // commencent exactement au même endroit.
        .frame(height: 108)
    }

    /// Revenir au Profil. C'est la seule chose que fait le clic dans le vide :
    /// fermer ce qu'on regardait, sans fermer la fenêtre.
    private func goToProfile() {
        guard section != .profile else { return }
        withAnimation(.easeOut(duration: 0.18)) { section = .profile }
    }

    // MARK: - Le contenu

    private var content: some View {
        view(for: section)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            // « MONTRE-MOI » DESSINE ICI, ET NULLE PART AILLEURS. Les pages
            // posent des noms avec `.guideAnchor(_:)` sans rien savoir du
            // guide ; la racine les ramasse et éclaire celui qu'on demande.
            // Un nom qui n'est plus posé nulle part n'éclaire rien et ne casse
            // rien : la personne arrive quand même sur la bonne page.
            .overlayPreferenceValue(GuideAnchorKey.self) { anchors in
                GeometryReader { geo in
                    if let name = guide.spotlight, let anchor = anchors[name] {
                        GuideSpotlight(rect: geo[anchor])
                    }
                }
            }
            .overlay(alignment: .bottom) {
                if let showing = guide.showing { showingBanner(showing) }
            }
    }

    /// La phrase du guide pendant qu'il montre, et le moyen de l'arrêter.
    private func showingBanner(_ text: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "hand.point.up.left.fill")
                .font(.system(size: 12))
                .foregroundStyle(Color.accentColor)
            Text(text)
                .font(.system(size: 12.5))
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Button("Stop") { guide.stopShowing() }
                .buttonStyle(.plain)
                .rowMeta()
        }
        .padding(.horizontal, 15)
        .padding(.vertical, 11)
        .frame(maxWidth: 520)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(Color.primary.opacity(0.08)))
        .shadow(color: .black.opacity(0.2), radius: 14, y: 5)
        .padding(.bottom, 22)
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }

    /// Un compteur à signaler sur une icône. Aujourd'hui il n'y en a qu'un :
    /// les problèmes de connexion non lus, sur l'onglet API.
    private func simpleBadgeCount(_ item: SidebarItem) -> Int {
        switch item {
        case .integrations: return services.notices.unreadCount
        // Feature : ce qu'Emm n'a pas encore vu s'il est admin, sinon les
        // réponses à MES demandes que je n'ai pas encore lues.
        case .feedback:     return services.featureBoard.isAdmin
                                ? services.featureBoard.adminNew
                                : services.featureBoard.repliesUnread
        // Signaler : une réponse dans un de mes fils, ou un fil à traiter.
        case .report:       return services.reports.unread
        default:            return 0
        }
    }

    @ViewBuilder
    private func view(for item: SidebarItem) -> some View {
        switch item {
        case .profile:      ProfileView()
        case .memory:       MemoryTabView()
        case .general:      GeneralSettingsView()
        case .integrations: IntegrationsView()
        case .workspace:    WorkspaceSettingsView()
        case .history:      HistoryView()
        case .feedback:     FeatureBoardView()
        case .report:       ReportView()
        case .apps:         AppsView()
        case .advanced:     AdvancedSettingsView()
        case .help:         SectionPage(fill: .filling) { GuideView() }
        case .control:      ControlSettingsView()   // [CONTROL BETA]
        }
    }

    /// Ouvrir une section depuis l'extérieur (le menu de la barre des menus,
    /// une notification). Le service pose la demande, la vue la consomme.
    private func applyPendingSidebar() {
        if let pending = services.pendingSidebar {
            withAnimation(.easeOut(duration: 0.18)) { section = pending }
            services.pendingSidebar = nil
        }
    }
}

// MARK: - La prise de la bande du haut

/// LA BANDE DU HAUT DOIT FAIRE DEUX CHOSES, PAS UNE (2026-09-04).
///
/// Cette bande a remplacé la barre de titre : la fenêtre est en
/// `fullSizeContentView`, la barre système ne dessine plus rien, et c'est le
/// contenu SwiftUI qui occupe les 108 points du haut. On y avait posé un
/// `Color.clear` avec un `onTapGesture` pour que le clic dans le vide ramène au
/// Profil, et ce geste avale le clic enfoncé. Résultat : la seule zone d'une
/// fenêtre macOS qu'on attrape par réflexe pour la déplacer était devenue la
/// seule qui ne déplaçait rien. L'utilisateur devait chercher une prise ailleurs.
///
/// Les deux gestes ne se contredisent pourtant pas, ils se distinguent : un
/// appui qui ne bouge pas est un clic, un appui qui bouge est un déplacement.
/// C'est exactement ce que fait une vraie barre de titre.
///
/// `performDrag` est la boucle de déplacement d'AppKit, celle qui donne
/// l'accrochage aux bords, le passage entre bureaux et l'inertie. Elle rend la
/// main au relâchement, et il suffit alors de comparer l'origine de la fenêtre
/// avant et après pour savoir laquelle des deux intentions c'était.
///
/// Même motif que `WindowDragSurface` dans la carte flottante, qui tourne en
/// production depuis des semaines : ce n'est pas une expérimentation.
private struct WindowTitleDragSurface: NSViewRepresentable {
    var onClick: () -> Void

    func makeNSView(context: Context) -> DragNSView {
        let view = DragNSView()
        view.onClick = onClick
        return view
    }

    func updateNSView(_ nsView: DragNSView, context: Context) {
        nsView.onClick = onClick
    }

    final class DragNSView: NSView {
        var onClick: (() -> Void)?

        // On refuse le déplacement automatique d'AppKit pour le conduire
        // nous-mêmes : sans ça, `isMovableByWindowBackground` déclencherait un
        // glissement AVANT qu'on puisse décider s'il s'agissait d'un clic.
        override var mouseDownCanMoveWindow: Bool { false }

        // La fenêtre n'a pas besoin d'être au premier plan pour qu'on l'attrape.
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        // DÉCIDER NOUS-MÊMES, DÉPLACER AVEC APPKIT (corrigé le 30/12).
        //
        // Le 12 septembre, le déplacement est passé en manuel : à chaque
        // `mouseDragged`, on lisait la souris et on posait la frame avec
        // `setFrameOrigin`. La raison était bonne, `performDrag(with:)` appelé
        // depuis `mouseDown` peut ne rien faire sans le dire, et il fallait
        // d'abord distinguer un clic d'un glissement.
        //
        // LE PRIX EN ÉTAIT VISIBLE, et emm l'a filmé le 30 décembre : pendant
        // le déplacement, le contenu débordait du cadre, en bas et sur les
        // côtés. Le verre liquide n'est pas dessiné dans la fenêtre, il vit
        // dans une fenêtre ENFANT que macOS gère lui-même, `_NSGlassEffectWindow`
        // dans les journaux. Déplacer le parent image par image depuis le fil
        // principal la laisse suivre avec un temps de retard, et ce décalage
        // EST le glitch. Le serveur de fenêtres déplace les deux ensemble ;
        // nous, non.
        //
        // D'où ce partage : on garde la décision, on rend le mouvement. Le
        // seuil de deux points distingue toujours le clic du glissement, et au
        // premier vrai mouvement on passe la main à AppKit, qui déplace tout
        // d'un bloc. `performDrag` est appelé depuis `mouseDragged`, avec un
        // vrai événement de glissement, ce qui est précisément le cas où il ne
        // refuse pas.
        private var mouseStart = NSPoint.zero
        private var moved = false

        override func mouseDown(with event: NSEvent) {
            guard let window else { super.mouseDown(with: event); return }
            if !window.isMovable { window.isMovable = true }
            mouseStart = NSEvent.mouseLocation
            moved = false
        }

        override func mouseDragged(with event: NSEvent) {
            guard let window, !moved else { return }
            let now = NSEvent.mouseLocation
            // Deux points de tolérance : une main qui clique n'est jamais
            // parfaitement immobile, un déplacement réel dépasse toujours ça.
            guard abs(now.x - mouseStart.x) >= 2 || abs(now.y - mouseStart.y) >= 2 else { return }
            moved = true
            window.performDrag(with: event)
        }

        override func mouseUp(with event: NSEvent) {
            // Rien n'a bougé : c'était un clic dans le vide, pas un glissement.
            if !moved { onClick?() }
            moved = false
        }
    }
}

// MARK: - General

struct GeneralSettingsView: View {
    @EnvironmentObject var services: ServiceContainer

    /// Le même drapeau que celui qui garde le tutoriel au premier lancement :
    /// le remettre à faux rouvre la fenêtre, sans autre mécanisme.
    @AppStorage("onboardingCompleted") private var onboardingCompleted = false

    /// Les deux écrans communautaires, en feuille depuis cette page.
    @State private var showingFeature = false
    @State private var showingReport = false

    // La page n'a plus qu'un onglet, Général : les onglets « Learning » et
    // « Data » ne montraient que le cerveau et ses sauvegardes.


    var body: some View {
        VStack(spacing: 0) {
            Form {
            Section("Permissions") {
                HStack {
                    Image(systemName: services.permissions.isTrusted ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                        .foregroundStyle(services.permissions.isTrusted ? .green : .orange)
                    Text(services.permissions.isTrusted
                         ? "Accessibility granted"
                         : "Accessibility required for the trigger and text capture")
                    Spacer()
                    if !services.permissions.isTrusted {
                        Button("Open System Settings") {
                            services.permissions.openSystemSettings()
                        }
                    }
                }
            }
            .guideAnchor("general.permissions")

            Section("Trigger") {
                // Mouse — always the right-click hold (left-click can't work: it
                // drops the selection). No toggle, always active.
                HStack {
                    Label("Mouse", systemImage: "computermouse")
                    Spacer()
                    Text("Hold right-click").foregroundStyle(.secondary)
                }

                // Keyboard — optional, independent, runs at the same time as the mouse.
                Picker("Keyboard", selection: Binding(
                    get: { services.preferences.hotKeyIsModifierOnly },
                    set: { isHold in
                        services.preferences.hotKeyIsModifierOnly = isHold
                        // AU BASCULEMENT VERS « HOLD A KEY », INITIALISER SUR UNE
                        // TOUCHE VALIDE. Sinon, keyCode garde l'ancien raccourci
                        // (ex. Espace, code 49) qui ne correspond à aucune entrée
                        // de `holdKeys` : le Picker s'affichait sans sélection et
                        // le déclencheur clavier ne fonctionnait plus du tout,
                        // silencieusement, jusqu'à un choix manuel.
                        if isHold,
                           !Self.holdKeys.contains(where: { $0.code == services.preferences.hotKeyKeyCode }),
                           let fallback = Self.holdKeys.first {
                            services.preferences.hotKeyKeyCode = fallback.code
                            services.preferences.hotKeyModifiers = Int(fallback.modifier.rawValue)
                        }
                        services.applyTriggerSettings()
                    }
                )) {
                    Text("Shortcut").tag(false)
                    Text("Hold a key").tag(true)
                }
                .pickerStyle(.segmented)

                if services.preferences.hotKeyIsModifierOnly {
                    Picker("Key to hold", selection: holdKeyBinding) {
                        ForEach(Self.holdKeys, id: \.code) { Text($0.label).tag($0.code) }
                    }
                } else {
                    HStack {
                        Text("Shortcut")
                        Spacer()
                        HotKeyRecorderView(
                            keyCode: Binding(
                                get: { services.preferences.hotKeyKeyCode },
                                set: { services.preferences.hotKeyKeyCode = $0 }
                            ),
                            modifiers: Binding(
                                get: { services.preferences.hotKeyModifiers },
                                set: { services.preferences.hotKeyModifiers = $0 }
                            ),
                            onChange: {
                                services.preferences.hotKeyIsModifierOnly = false
                                services.applyTriggerSettings()
                            }
                        )
                    }
                }
                Text("The keyboard trigger is optional and works alongside the mouse — and it never loses your selection.")
                    .rowHint()

                // Hold duration — universal (applies to both mouse and keyboard).
                VStack(spacing: 6) {
                    HStack {
                        Text("Hold duration")
                        Spacer()
                        Text(String(format: "%.1f s", services.preferences.triggerHoldSeconds))
                            .foregroundStyle(.secondary)
                    }
                    Slider(value: Binding(
                        get: { services.preferences.triggerHoldSeconds },
                        set: { services.preferences.triggerHoldSeconds = $0; services.applyTriggerSettings() }
                    ), in: 0.3...1.5, step: 0.1)
                }
                .guideAnchor("general.hold")
            }
            .guideAnchor("general.trigger")

            Section("Appearance") {
                Toggle("Show icon in the Dock", isOn: Binding(
                    get: { services.preferences.showDockIcon },
                    set: { services.preferences.showDockIcon = $0 }
                ))
                Text("Off keeps Gramatix in the menu bar only. The menu-bar icon is always shown.")
                    .rowHint()

                Picker("Dock icon", selection: Binding(
                    get: { services.preferences.dockIconTheme },
                    set: { services.preferences.dockIconTheme = $0 }
                )) {
                    ForEach(DockIconTheme.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                .disabled(!services.preferences.showDockIcon)
                Text("Automatic follows the system appearance. Light and Dark force one version.")
                    .rowHint()

                Toggle("Liquid Glass window", isOn: Binding(
                    get: { services.preferences.liquidGlassWindow },
                    set: { services.preferences.liquidGlassWindow = $0 }
                ))
                Text("Experimental. Makes this window translucent — title bar included — with Apple's Liquid Glass material (macOS 26), so it refracts your desktop. Off keeps the standard window. (Each card's own Liquid Glass is set in its personalization.)")
                    .rowHint()

                if services.preferences.liquidGlassWindow {
                    HStack {
                        Text("Glass opacity")
                        Spacer()
                        Text("\(Int(services.preferences.liquidGlassWindowOpacity * 100))%")
                            .foregroundStyle(.secondary).monospacedDigit()
                    }
                    Slider(value: Binding(
                        get: { services.preferences.liquidGlassWindowOpacity },
                        set: { services.preferences.liquidGlassWindowOpacity = $0 }
                    ), in: 0...0.8)
                    Text("0% = pure, clear glass that refracts your desktop. Higher = a darker, more solid frosted glass — easier to read over a busy wallpaper.")
                        .rowHint()
                }
            }
            .guideAnchor("general.appearance")

            Section("App language") {
                Picker("Language", selection: Binding(
                    get: { services.preferences.appLanguage },
                    set: { newLang in
                        services.preferences.appLanguage = newLang
                        // État réel du catalogue de chaînes : français et
                        // espagnol traduits ; les autres langues retombent sur
                        // l'anglais (UIText couvre le chrome dynamique dans les
                        // 9 langues, le reste attend sa traduction).
                    }
                )) {
                    ForEach(Preferences.appLanguages, id: \.self) {
                        Text(UIText.language($0, in: services.preferences.appLanguage)).tag($0)
                    }
                }
                Text("Your choice, never automatic. New rules and flashcards are explained in this language right away (only the example sentences stay in the language being learned).")
                    .rowHint()

                // Il ne reste que l'invitation à relancer : le catalogue de chaînes
                // se résout au démarrage, pas à chaud.
                if services.preferences.appLanguage != services.launchAppLanguage {
                    HStack(spacing: 10) {
                        Image(systemName: "arrow.clockwise.circle.fill").foregroundStyle(.orange)
                        Text("Relaunch to apply the new interface language.").font(.callout)
                        Spacer()
                        Button("Relaunch now") {
                            // Arguments séparés, jamais d'interpolation dans
                            // `sh -c` : un chemin de bundle contenant un
                            // guillemet cassait (ou détournait) la commande.
                            let path = Bundle.main.bundlePath
                            let task = Process()
                            task.executableURL = URL(fileURLWithPath: "/bin/sh")
                            task.arguments = ["-c", "sleep 0.4; open \"$0\"", path]
                            try? task.run()
                            NSApp.terminate(nil)
                        }
                        .buttonStyle(.borderedProminent).controlSize(.small)
                    }
                    .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.orange.opacity(0.12),
                                in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }

                Toggle("Each language's rules in their own language (immersion)", isOn: Binding(
                    get: { services.preferences.lessonsInTargetLanguage },
                    set: { services.preferences.lessonsInTargetLanguage = $0 }
                ))
                Text("Even with the interface in your language: English rules in English, German rules in German. Existing rules keep their language until you regenerate them.")
                    .rowHint()
            }

            Section("My languages (priority order)") {
                if services.preferences.priorityLanguages.isEmpty {
                    Text("Add the languages you write in. When a word is ambiguous (e.g. « ocasion »), the app corrects it in the highest-priority language.")
                        .rowHint()
                }
                ForEach(Array(services.preferences.priorityLanguages.enumerated()), id: \.offset) { index, lang in
                    HStack(spacing: 8) {
                        Text("\(index + 1).")
                            .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        Text(lang)
                        Spacer()
                        Button { movePriorityLanguage(index, by: -1) } label: { Image(systemName: "chevron.up") }
                            .buttonStyle(.plain).disabled(index == 0)
                        Button { movePriorityLanguage(index, by: 1) } label: { Image(systemName: "chevron.down") }
                            .buttonStyle(.plain)
                            .disabled(index == services.preferences.priorityLanguages.count - 1)
                        Button(role: .destructive) { removePriorityLanguage(index) } label: { Image(systemName: "minus.circle") }
                            .buttonStyle(.plain).foregroundStyle(.secondary)
                    }
                }
                Menu {
                    ForEach(WidgetSpec.commonLanguages.filter { !services.preferences.priorityLanguages.contains($0) }, id: \.self) { lang in
                        Button(lang) { services.preferences.priorityLanguages.append(lang) }
                    }
                } label: {
                    Label("Add language", systemImage: "plus")
                }
            }
            .guideAnchor("general.languages")

            Section("Updates") {
                UpdateCard()
            }
            .guideAnchor("general.update")

            // DEUX ÉCRANS, PAS DEUX ONGLETS (28/12). Ils ont vécu une journée
            // dans la pilule du haut, qui porte déjà huit icônes : deux de
            // plus et le menu devenait une liste. Ils sont rares à l'usage,
            // on les ouvre quand on a quelque chose à dire, donc ils sont ici,
            // en feuille, comme dans NabuKey.
            // LE TUTORIEL NE DOIT PLUS SE PERDRE (29/12). Il ne s'ouvrait
            // qu'une fois, au tout premier lancement, et le drapeau survit aux
            // mises à jour comme au changement d'identifiant. Résultat : emm
            // n'a pas pu revoir son propre tutoriel, et personne ne peut
            // réapprendre le geste après l'avoir oublié.
            Section("Tutorial") {
                VStack(alignment: .leading, spacing: 8) {
                    Text("The first-run guide: the Accessibility permission, connecting an AI, and the gesture itself.")
                        .rowHint()
                        .fixedSize(horizontal: false, vertical: true)
                    Button {
                        onboardingCompleted = false
                    } label: {
                        Label("Show the tutorial again", systemImage: "graduationcap.fill")
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .guideAnchor("general.tutorial")

            Section("Feature requests and reports") {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Suggest a feature and vote on what others asked for, or tell me about a problem in a private thread. Both live in iCloud, with no account to create.")
                        .rowHint()
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 10) {
                        Button {
                            showingFeature = true
                        } label: {
                            Label("Feature requests", systemImage: "lightbulb.fill")
                        }
                        Button {
                            showingReport = true
                        } label: {
                            Label("Report a problem", systemImage: "exclamationmark.bubble.fill")
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .guideAnchor("general.feedback")

            }   // end Form
        }       // end VStack
        .formStyle(.grouped)
        .sheet(isPresented: $showingFeature) {
            BoardSheet(title: bt(BoardPhrase.featureTitle), width: 720, height: 680) {
                FeatureBoardView().environmentObject(services)
            }
        }
        .sheet(isPresented: $showingReport) {
            BoardSheet(title: bt(BoardPhrase.reportTitle), width: 700, height: 660) {
                ReportView().environmentObject(services)
            }
        }
        .onAppear {
            services.permissions.refresh()
        }
    }

    // ICLOUD, APPAIRAGE IPHONE ET DONNÉES STOCKÉES ONT DISPARU EN V2.
    //
    // Les trois ne servaient qu'au cerveau : sauvegarder les règles apprises, les
    // envoyer à l'iPhone compagnon, et les effacer par morceaux. Sans cerveau,
    // il n'y a plus rien à synchroniser ni à effacer.

    // MARK: Hold-a-key options (single modifier triggers)

    private struct HoldKeyOption { let label: String; let code: Int; let modifier: NSEvent.ModifierFlags }

    private static let holdKeys: [HoldKeyOption] = [
        .init(label: "Right Option (⌥)",  code: 61, modifier: .option),
        .init(label: "Left Option (⌥)",   code: 58, modifier: .option),
        .init(label: "Right Command (⌘)", code: 54, modifier: .command),
        .init(label: "Left Command (⌘)",  code: 55, modifier: .command),
        .init(label: "Right Control (⌃)", code: 62, modifier: .control),
        .init(label: "Right Shift (⇧)",   code: 60, modifier: .shift),
    ]

    private var holdKeyBinding: Binding<Int> {
        Binding(
            get: { services.preferences.hotKeyKeyCode },
            set: { code in
                guard let opt = Self.holdKeys.first(where: { $0.code == code }) else { return }
                services.preferences.hotKeyKeyCode = opt.code
                services.preferences.hotKeyModifiers = Int(opt.modifier.rawValue)
                services.preferences.hotKeyIsModifierOnly = true
                services.applyTriggerSettings()
            }
        )
    }

    // MARK: Priority languages

    private func removePriorityLanguage(_ index: Int) {
        guard services.preferences.priorityLanguages.indices.contains(index) else { return }
        services.preferences.priorityLanguages.remove(at: index)
    }
    private func movePriorityLanguage(_ index: Int, by delta: Int) {
        let target = index + delta
        guard services.preferences.priorityLanguages.indices.contains(index),
              services.preferences.priorityLanguages.indices.contains(target) else { return }
        services.preferences.priorityLanguages.swapAt(index, target)
    }
}

// MARK: - Workspace (cards)

struct WorkspaceSettingsView: View {
    @EnvironmentObject var services: ServiceContainer
    /// Current interface language, for localizing dynamic pill/label strings.
    private var app: String { services.preferences.appLanguage }
    @State private var selectedCardID: UUID?
    @State private var draggingAction: CardAction?
    @State private var liveOrder: [CardAction]?
    @State private var showTemplates = false
    @State private var hoveredCard: UUID?
    @State private var cardToDelete: Card?
    /// The action whose colour palette popover is open.
    @State private var colorEditing: UUID?
    /// Accordion: the one action currently expanded for editing (nil = all collapsed).
    @State private var expandedActionID: UUID?
    /// The Custom action whose name/instruction popover is open.
    @State private var customEditing: UUID?
    /// The language pill currently being dragged (live reorder), and its action.
    @State private var draggingLanguage: String?
    @State private var draggingLanguageAction: UUID?
    /// The language pill whose action popover is open ("actionID|language").
    @State private var languageMenu: String?

    private var cards: [Card] { services.preferences.cards }
    private var activeID: UUID { services.preferences.activeCardID }
    private var selectedIndex: Int? { cards.firstIndex { $0.id == selectedCardID } }

    var body: some View {
        // Single column: a horizontal strip of cards on top, the full-width editor
        // of the selected card below — no more half-empty side list.
        VStack(spacing: 0) {
            cardStrip
            Divider()
            editorPane
        }
        .frame(maxHeight: .infinity)
        .confirmationDialog(
            "Delete “\(cardToDelete?.name ?? "")”?",
            isPresented: Binding(get: { cardToDelete != nil },
                                 set: { if !$0 { cardToDelete = nil } }),
            presenting: cardToDelete
        ) { card in
            Button("Delete card", role: .destructive) { deleteCard(card.id) }
            Button("Cancel", role: .cancel) { }
        } message: { card in
            // Deux clés complètes plutôt qu'un « s » injecté : un pluriel
            // bricolé par interpolation est intraduisible (l'accord porte sur
            // d'autres mots en français/espagnol).
            Text(card.actions.count == 1
                 ? "Its 1 section and its settings will be removed. This can’t be undone."
                 : "Its \(card.actions.count) sections and their settings will be removed. This can’t be undone.")
        }
        .onAppear {
            if selectedCardID == nil || selectedIndex == nil { selectedCardID = activeID }
        }
    }

    // MARK: Cards strip (horizontal selector)

    private var cardStrip: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("Cards")
                    .font(.title2.weight(.semibold))
                Spacer()
                Button { showTemplates.toggle() } label: {
                    Label("New card", systemImage: "plus")
                }
                .buttonStyle(.borderless)
                .guideAnchor("cards.new")
                .help("New card from a template")
                .popover(isPresented: $showTemplates, arrowEdge: .bottom) {
                    templateGallery
                }
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(cards) { card in cardPill(card) }
                }
                .padding(.bottom, 2)
            }
            .guideAnchor("cards.list")
        }
        .padding(.horizontal, 28)
        .padding(.top, 22)
        .padding(.bottom, 22)
    }

    /// One selectable card in the horizontal strip.
    private func cardPill(_ card: Card) -> some View {
        let selected = selectedCardID == card.id
        let isActive = activeID == card.id
        return VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                Button { services.preferences.activeCardID = card.id } label: {
                    Image(systemName: isActive ? "largecircle.fill.circle" : "circle")
                        .foregroundStyle(isActive ? Color.accentColor : .secondary)
                }
                .buttonStyle(.plain)
                .help("Make this the active card (shown when you trigger Gramatix)")

                Text(card.name)
                    .fontWeight(isActive ? .semibold : .regular)
                    .lineLimit(1)

                if isActive {
                    Text("Active")
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 5).padding(.vertical, 1)
                        .background(Color.accentColor.opacity(0.18), in: Capsule())
                        .foregroundStyle(Color.accentColor)
                }

                Spacer(minLength: 4)

                if cards.count > 1 {
                    Button { cardToDelete = card } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("Delete this card")
                    .opacity(hoveredCard == card.id ? 1 : 0)
                    .allowsHitTesting(hoveredCard == card.id)
                }
            }

            // The card's sections at a glance — the same colour-coded chips as the
            // editor, compact.
            HStack(spacing: 5) {
                if card.actions.isEmpty {
                    Text("Empty card").font(.caption2).foregroundStyle(.secondary)
                } else {
                    ForEach(card.actions.prefix(7)) { a in
                        let color = CardColors.resolve(hex: a.colorHex, task: a.task)
                        Image(systemName: a.task.systemImage)
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(color)
                            .frame(width: 18, height: 18)
                            .background(color.opacity(0.16),
                                        in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                    }
                    if card.actions.count > 7 {
                        Text("+\(card.actions.count - 7)")
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                }

                // Trigger shortcut, if any (e.g. "⇧⌘").
                if card.triggerModifiers != 0 {
                    Spacer(minLength: 4)
                    Text(TriggerModifier.symbols(for: card.triggerModifiers))
                        .font(.system(size: 10, weight: .semibold))
                        .padding(.horizontal, 5).padding(.vertical, 1)
                        .background(Color.primary.opacity(0.07),
                                    in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(10)
        .frame(width: 236, alignment: .leading)
        .background(selected ? Color.accentColor.opacity(0.12) : Color.primary.opacity(0.05),
                    in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
            .strokeBorder(selected ? Color.accentColor.opacity(0.55) : Color.primary.opacity(0.08),
                          lineWidth: selected ? 1.5 : 1))
        .contentShape(RoundedRectangle(cornerRadius: 10))
        .onTapGesture { selectedCardID = card.id }
        .onHover { inside in
            if inside { hoveredCard = card.id }
            else if hoveredCard == card.id { hoveredCard = nil }
        }
    }

    // MARK: Template gallery (new card)

    /// The "new card" gallery: ready-made blueprints the user personalizes.
    /// Starting from a template beats a blank card — nobody stares at an empty
    /// composer wondering what to build.
    private var templateGallery: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("New card")
                .font(.headline)
            Text("Pick a starting point — you can rename it and change everything afterwards.")
                .rowHint()
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                ForEach(Card.templates) { template in
                    templateTile(template)
                }
            }
        }
        .padding(14)
        .frame(width: 460)
    }

    private func templateTile(_ template: Card.Template) -> some View {
        let actions = template.build()
        return Button {
            addCard(from: template)
            showTemplates = false
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Image(systemName: template.icon)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.orange)
                        .frame(width: 24, height: 24)
                        .background(Color.orange.opacity(0.14), in: RoundedRectangle(cornerRadius: 6))
                    Text(template.name).font(.subheadline.weight(.semibold))
                    Spacer(minLength: 0)
                }
                Text(template.tagline)
                    .rowHint()
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                // The template's sections, as the same colour-coded icons the
                // card rows use — you see what you'll get before clicking.
                if !actions.isEmpty {
                    HStack(spacing: 5) {
                        ForEach(actions) { a in
                            Image(systemName: a.task.systemImage)
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(CardColors.resolve(hex: a.colorHex, task: a.task))
                        }
                    }
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, minHeight: 92, alignment: .topLeading)
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08)))
            .contentShape(RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
    }

    /// Create a card from a template, give it a unique name, select it for editing.
    private func addCard(from template: Card.Template) {
        var name = template.name == "Blank" ? "My card" : template.name
        let existing = Set(cards.map { $0.name })
        if existing.contains(name) {
            var n = 2
            while existing.contains("\(name) \(n)") { n += 1 }
            name = "\(name) \(n)"
        }
        let new = Card(name: name, actions: template.build())
        updateCards { $0.append(new) }
        selectedCardID = new.id
    }


    // MARK: Editor (full-width, below the strip)

    private var editorPane: some View {
        // Two columns: the scrollable editor on the left, a live preview on the
        // right. A GeometryReader allocates the widths explicitly so the columns
        // can never overlap, and the preview is dropped when the window is narrow.
        GeometryReader { geo in
            let showPreview = selectedIndex != nil && geo.size.width >= 900
            // A bit more room for the preview (the card is what the user checks),
            // capped so it stays reasonable on very wide windows.
            let previewWidth = showPreview ? min(640, geo.size.width * 0.48) : 0
            HStack(spacing: 0) {
                editorScroll
                    .frame(width: geo.size.width - previewWidth)
                if showPreview, let ci = selectedIndex {
                    Divider()
                    livePreviewColumn(ci, columnWidth: previewWidth)
                }
            }
        }
    }

    private var editorScroll: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                if let ci = selectedIndex {
                    // DEUX TITRES À UNE LETTRE L'UN DE L'AUTRE (29/12). La page
                    // s'appelle « Cards », la liste du haut « Cards », et ce
                    // bloc « Card ». Trois choses différentes, le même mot, sur
                    // le même écran : il faut relire pour savoir de laquelle on
                    // parle, et une interface ne doit jamais se faire relire.
                    settingsCard("Actions") { cardActions(ci) }.guideAnchor("cards.actions")
                    settingsCard("This card") {
                        cardMeta(ci)
                        Divider().opacity(0.25)
                        cardAppearance(ci)
                    }
                    .guideAnchor("cards.meta")
                } else {
                    settingsCard("This card") {
                        Text("Select a card to edit.").foregroundStyle(.secondary)
                    }
                }
            }
            .padding(.horizontal, 28).padding(.vertical, 24)
            // Cap the editor's width so the Actions / Card cards stop stretching
            // endlessly as the window widens — extra space stays empty instead.
            .frame(maxWidth: 700, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        // Le modificateur doit être posé SUR la vue défilante, pas sur son
        // contenu : à l'intérieur, il ne décrivait aucun défilement et ne
        // faisait rien. C'est l'autre moitié de la barre grise.
        .scrollIndicators(.never)
    }

    /// Whether the live preview shows a single-word lookup or a sentence.
    @State private var previewMode: PreviewMode = .sentence

    /// The right-hand column: a live, real-time preview of the floating card as it
    /// looks when triggered — the same ResultView, same glass tint, centred, and
    /// updating as the card is edited.
    @ViewBuilder
    private func livePreviewColumn(_ ci: Int, columnWidth: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(UIText.t("Live preview", in: app))
                    .font(.title3.weight(.semibold))
                Spacer()
                // Toggle the preview between a single word and a sentence, so the
                // word-only / sentence-only sections show exactly as they would.
                Picker("", selection: $previewMode) {
                    Text(UIText.t("Word", in: app)).tag(PreviewMode.word)
                    Text(UIText.t("Sentence", in: app)).tag(PreviewMode.sentence)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
            }
            // The card MUST live in a ScrollView to render properly (ResultView
            // measures its own height). We fill the viewport height and centre the
            // card within it (minHeight = the viewport); a tall card overflows and
            // scrolls instead.
            GeometryReader { geo in
                ScrollView(.vertical, showsIndicators: false) {
                    CardPreview(card: cards[ci],
                                router: services.router,
                                priorityLanguages: services.preferences.priorityLanguages,
                                appLanguage: services.preferences.appLanguage,
                                mode: previewMode,
                                cardWidth: min(480, columnWidth - 90))
                        .frame(maxWidth: .infinity)
                        // La place du point d'angle est maintenant DANS la carte,
                        // via `cardMargin` ; ce padding ne servait qu'à compenser
                        // son absence et ne faisait plus qu'ajouter du vide.
                        .frame(minHeight: geo.size.height, alignment: .center)
                }
            }
        }
        .padding(24)
        .frame(width: columnWidth)
        .frame(maxHeight: .infinity, alignment: .top)
    }

    /// A full-width settings card: a title above a rounded container that fills the
    /// available width (replacing the grouped Form's narrow centred column).
    @ViewBuilder
    private func settingsCard<Content: View>(_ title: String,
                                             @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(UIText.t(title, in: app))
                .font(.title3.weight(.semibold))
            VStack(alignment: .leading, spacing: 16) {
                content()
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.primary.opacity(0.045),
                        in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
    }

    /// The three card shades (black · original macOS grey · lighter grey). Any
    /// stored value snaps to the closest one so the segmented picker always shows
    /// a selection (e.g. after removing the old dark→light slider).
    static func nearestCardShade(_ value: Double) -> Double {
        [0.05, 0.13, 0.22].min(by: { abs($0 - value) < abs($1 - value) }) ?? 0.13
    }

    /// A full-width toggle row (label left, switch right) with a caption beneath —
    /// the Form gave us this for free; outside one we lay it out ourselves.
    /// UN INTERRUPTEUR TIENT SUR UNE LIGNE. SON EXPLICATION VIT AU SURVOL.
    ///
    /// Quatre interrupteurs suivis chacun de deux lignes de gris, c'est douze
    /// lignes de texte pour quatre décisions : la page devenait un mode d'emploi
    /// qu'il fallait faire défiler. Les intitulés se suffisent, et l'explication
    /// reste à un survol de distance pour qui en a besoin.
    private func appearanceToggle(_ title: String, caption: String, isOn: Binding<Bool>,
                                  disabled: Bool = false) -> some View {
        HStack {
            Text(UIText.t(title, in: app))
            Spacer()
            Toggle("", isOn: isOn).labelsHidden().toggleStyle(.switch)
        }
        .help(UIText.t(caption, in: app))
        .disabled(disabled)
    }

    /// A binding to one field of THIS card's appearance (writes go through
    /// updateCards so they persist).
    private func appearanceBinding<V>(_ ci: Int,
                                      _ keyPath: WritableKeyPath<CardAppearance, V>) -> Binding<V> {
        Binding(
            get: { cards[ci].appearance[keyPath: keyPath] },
            set: { newValue in
                updateCards {
                    guard $0.indices.contains(ci) else { return }
                    $0[ci].appearance[keyPath: keyPath] = newValue
                }
            }
        )
    }

    /// How THIS card's floating panel looks and behaves — now per-card.
    @ViewBuilder
    private func cardAppearance(_ ci: Int) -> some View {
        // 16 points entre deux réglages : assez pour qu'une ligne ne se lise pas
        // comme la suivante, assez serré pour que le bloc reste un bloc.
        VStack(alignment: .leading, spacing: 16) {
            appearanceToggle("Liquid Glass",
                caption: "Apple's translucent Liquid Glass material (macOS 26): the card floats as a real glass panel that refracts what's behind it. The opacity below still tints it for readability; the blur is handled by the glass itself.",
                isOn: appearanceBinding(ci, \.liquidGlass))

            appearanceToggle("Colour the sections",
                caption: "Off = a clean minimal look: no tinted backgrounds, thin separators, only the section titles keep their colour.",
                isOn: appearanceBinding(ci, \.showColors))

            appearanceToggle("Dismiss when clicking outside",
                caption: "When off, the card stays open and shows a close button instead.",
                isOn: appearanceBinding(ci, \.dismissOnOutsideClick))

            appearanceToggle("Close the card after replacing text",
                caption: "Off = the card stays open after you inject a correction/translation (⇄), so you can keep working.",
                isOn: appearanceBinding(ci, \.closeAfterReplace))

            HStack {
                Text(UIText.t("Close button side", in: app))
                Spacer()
                Picker("", selection: appearanceBinding(ci, \.closeButtonOnLeft)) {
                    Text("Left (macOS-style)").tag(true)
                    Text("Right").tag(false)
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
                .disabled(cards[ci].appearance.dismissOnOutsideClick)
            }

            HStack {
                Text(UIText.t("Card colour", in: app))
                Spacer()
                Picker("", selection: Binding(
                    get: { Self.nearestCardShade(cards[ci].appearance.backgroundShade) },
                    set: { v in updateCards {
                        guard $0.indices.contains(ci) else { return }
                        $0[ci].appearance.backgroundShade = v
                    } }
                )) {
                    Text("Black").tag(0.05)
                    Text("Grey").tag(0.13)
                    Text("Light grey").tag(0.22)
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
            }

            // LA TAILLE DU TEXTE EST UN RÉGLAGE, PLUS UN EFFET DE BORD DU GESTE.
            //
            // Elle vivait au bout de la poignée de redimensionnement : passé une
            // certaine largeur, tirer ne redimensionnait plus, ça zoomait. Le
            // même mouvement ne donnait donc pas le même résultat deux fois, et
            // on ne pouvait pas revenir à ce qu'on avait. Ici, on la choisit une
            // fois, on la voit, et la poignée ne s'en occupe plus.
            HStack {
                Text(UIText.t("Text size", in: app))
                Spacer()
                Text("\(Int(services.preferences.cardZoom * 100))%")
                    .foregroundStyle(.secondary).monospacedDigit()
                    .frame(width: 46, alignment: .trailing)
                Slider(value: Binding(get: { services.preferences.cardZoom },
                                      set: { services.preferences.cardZoom = $0 }),
                       in: 0.85...1.8)
                    .frame(width: 200)
            }
            .help(UIText.t("Scales the whole card — text, spacing and window together. The resize grip only changes the width.", in: app))

            // Two sliders side by side: each fills half the row, so the width is
            // used without either one stretching across the whole page.
            HStack(alignment: .top, spacing: 32) {
                sliderBlock(title: "Background opacity",
                            value: "\(Int(cards[ci].appearance.backgroundOpacity * 100))%",
                            binding: appearanceBinding(ci, \.backgroundOpacity),
                            // 0…1.0 (et non 0,9) : à 100 % la carte est presque
                            // solide, à peine traversée par le fond — demandé le
                            // 2026-08-08. L'ancienne borne à 90 % interdisait ce
                            // dernier cran sans raison.
                            range: 0...1.0,
                            caption: "Higher = more solid, so the card stays readable over light backgrounds.")

                sliderBlock(title: "Background blur",
                            value: cards[ci].appearance.liquidGlass ? "—" : "\(Int(cards[ci].appearance.backgroundBlur))",
                            binding: appearanceBinding(ci, \.backgroundBlur),
                            range: 0...50,
                            caption: cards[ci].appearance.liquidGlass
                                ? "Handled by the Liquid Glass material."
                                : nil)
                    .disabled(cards[ci].appearance.liquidGlass)
                    .opacity(cards[ci].appearance.liquidGlass ? 0.4 : 1)
            }
        }
    }

    /// A labelled slider with its value on the right and an optional caption. Used
    /// two-up so neither slider has to span the whole page width.
    private func sliderBlock(title: String, value: String, binding: Binding<Double>,
                             range: ClosedRange<Double>, caption: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(UIText.t(title, in: app))
                Spacer()
                Text(value).foregroundStyle(.secondary).monospacedDigit()
            }
            Slider(value: binding, in: range)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // Comme les interrupteurs : l'explication au survol, pas sous le curseur.
        .help(caption.map { UIText.t($0, in: app) } ?? "")
    }

    // MARK: Card editor

    /// Card-level settings (name + shortcut). Lives in its OWN card, ABOVE the
    /// actions — it configures the card, not its content.
    @ViewBuilder
    private func cardMeta(_ ci: Int) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            LabeledContent("Card name") {
                TextField("", text: nameBinding(ci))
                    .multilineTextAlignment(.trailing)
                    .textFieldStyle(.plain)
            }

            // Per-card shortcut: hold these modifiers during the trigger gesture
            // (e.g. ⇧ + right-click hold) to open THIS card instead of the default.
            HStack(spacing: 6) {
                Text("Shortcut").foregroundStyle(.secondary)
                Text("trigger +").font(.callout).foregroundStyle(.secondary)
                ForEach(TriggerModifier.allCases) { mod in
                    let active = cards[ci].triggerModifiers & mod.rawValue != 0
                    Button { toggleTriggerModifier(ci, mod.rawValue) } label: {
                        Text(mod.symbol)
                            .font(.system(size: 12, weight: .semibold))
                            .frame(width: 26, height: 22)
                            .background(active ? Color.accentColor.opacity(0.25)
                                               : Color.primary.opacity(0.06),
                                        in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                            .foregroundStyle(active ? Color.accentColor : Color.secondary)
                            .contentShape(RoundedRectangle(cornerRadius: 6))
                    }
                    .buttonStyle(.plain)
                    .help(mod.name)
                }
                Spacer(minLength: 8)
                Text(cards[ci].triggerModifiers == 0
                     ? "None — the bare trigger opens the default card."
                     : "Hold \(TriggerModifier.symbols(for: cards[ci].triggerModifiers)) while triggering to open this card.")
                    .rowHint()
                    .lineLimit(2)
                    .multilineTextAlignment(.trailing)
                    // Bounded + wrappable: a long caption must NEVER inflate the
                    // editor pane's intrinsic width (it was overflowing the window).
                    .frame(maxWidth: 240, alignment: .trailing)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// The card's actions: the reorderable list + the add-action menu.
    @ViewBuilder
    private func cardActions(_ ci: Int) -> some View {
        Group {
            if cards[ci].actions.isEmpty {
                Text("No actions yet. Add one below.")
                    .rowHint()
            }

            // Actions: flat rows separated by a hairline — no boxed rectangles,
            // matching the minimal look of the real cards.
            VStack(spacing: 0) {
                ForEach(Array(displayedActions(ci).enumerated()), id: \.element.id) { idx, action in
                    let ai = indexOfAction(ci, action.id)
                    if idx > 0 {
                        Divider().opacity(0.35)
                    }
                    DragHandleRow(content: {
                        actionNode(ci, ai, action)
                    }, trailing: {
                        // Delete — outside the row, after the handle, on hover only.
                        Button(role: .destructive) { removeAction(ci, ai) } label: {
                            Image(systemName: "trash.fill")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(.white)
                                .frame(width: 30, height: 30)
                                .background(Color.red, in: Circle())
                        }
                        .buttonStyle(.plain)
                        .help("Delete section")
                    })
                    .opacity(draggingAction?.id == action.id ? 0.45 : 1)
                    .onDrop(of: [.text], delegate: ActionDropDelegate(
                        item: action,
                        actions: liveOrderBinding(ci),
                        dragging: $draggingAction,
                        onCommit: { commitOrder(ci) }
                    ))
                }
            }
            // NO container-level onDrop: it shadowed the per-row drop targets, so
            // rows never received `dropEntered` (→ no reorder). Each row handles
            // both the live reorder and the commit on release.
            //
            // DRAG ANNULÉ (relâché hors des rangées, ou Échap) : `performDrop`
            // n'est jamais appelé et l'état restait figé — rangée à 45 %
            // d'opacité, ordre fantôme affiché jusqu'au prochain drop réussi.
            // Auto-guérison : le prochain clic ou le prochain début de drag
            // COMMITTE l'état en attente (l'ordre vivant est conservé, jamais
            // jeté).
            .simultaneousGesture(TapGesture().onEnded {
                if draggingAction != nil || liveOrder != nil { commitOrder(ci) }
            })

            if cards[ci].actions.count > 1 {
                Text("Tip: drag a section by its grip to reorder it.")
                    .font(.caption2).foregroundStyle(.secondary)
            }

            Menu {
                Button("Correction") { addAction(ci, CardAction(task: .correct)) }
                Button("Grammar rules") { addAction(ci, CardAction(task: .rules)) }
                Button("Rephrasing") { addAction(ci, CardAction(task: .rephrase)) }
                Button("Translation") { addAction(ci, CardAction(task: .translate, languages: ["English"])) }
                Button("Synonyms") { addAction(ci, CardAction(task: .synonyms, count: 6)) }
                Button("Antonyms") { addAction(ci, CardAction(task: .antonyms, count: 6)) }
                Button("Conjugation") { addAction(ci, CardAction(task: .conjugate)) }
                Divider()
                Button("Tone") { addAction(ci, CardAction(task: .tone)) }
                Button("Define") { addAction(ci, CardAction(task: .define)) }
                Button("Style check") { addAction(ci, CardAction(task: .styleCheck)) }
                Button("Explain") { addAction(ci, CardAction(task: .explain)) }
                Button("Custom action") { addAction(ci, CardAction(task: .custom)) }
                Divider()
                Section("For a single word") {
                    Button("Pronunciation") { addAction(ci, CardAction(task: .pronounce)) }
                    Button("Word family") { addAction(ci, CardAction(task: .wordFamily)) }
                    Button("False friends") { addAction(ci, CardAction(task: .falseFriends)) }
                    Button("Etymology") { addAction(ci, CardAction(task: .etymology)) }
                }
            } label: {
                Label("Add action", systemImage: "plus")
            }
        }
    }

    /// One action in the editor: ONE row — icon, name, then every setting as an
    /// interactive PILL (Linear/Figma property style). The setting displays its
    /// own value and is edited in place: no label rows, no chevrons, nothing
    /// hidden. Shared behaviour pills (word limit, run mode, colour) sit at the
    /// trailing edge in a consistent order on every action.
    private func actionNode(_ ci: Int, _ ai: Int, _ action: CardAction) -> some View {
        let color = CardColors.resolve(hex: action.colorHex, task: action.task)
        let expanded = expandedActionID == action.id
        return VStack(alignment: .leading, spacing: expanded ? 12 : 0) {
            // ── HEADER (always visible) ─────────────────────────────────────────
            // At rest the row is calm: identity + a plain-text summary of its
            // settings. Tapping it expands the row to reveal the controls (one row
            // open at a time — progressive disclosure).
            HStack(spacing: 10) {
                // The grip lives OUTSIDE the tappable area below, so its drag isn't
                // intercepted by the expand tap gesture (that's what broke reorder).
                actionGrip(ci, action)

                // Everything to the right of the grip is the tap-to-expand area.
                HStack(spacing: 10) {
                    // No circle: the colour lives in the icon itself. Clicking the
                    // icon opens the colour palette (it replaces the old left swatch).
                    Button { colorEditing = action.id } label: {
                        Image(systemName: action.task.systemImage)
                            .font(.system(size: 24, weight: .semibold))
                            .symbolRenderingMode(.monochrome)
                            .foregroundStyle(color)
                            .frame(width: 30, alignment: .center)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Section colour — click the icon to change")
                    .popover(isPresented: Binding(get: { colorEditing == action.id },
                                                  set: { if !$0 { colorEditing = nil } }),
                             arrowEdge: .bottom) {
                        colorPalette(ci, ai, action)
                    }

                    VStack(alignment: .leading, spacing: 1) {
                        Text(UIText.t(actionDisplayName(action), in: app))
                            .font(.subheadline.weight(.semibold))
                        Text(UIText.t(action.task.subtitle, in: app))
                            .rowHint()
                            .lineLimit(1)
                    }

                    Spacer(minLength: 16)

                    // Settings summary anchored to the RIGHT edge (near the chevron)
                    // so the wide row reads as identity-left / status-right instead of
                    // a big empty middle. Hidden once expanded — the controls take over.
                    if !expanded {
                        Text(summaryText(action))
                            .rowHint()
                            .lineLimit(1)
                            .layoutPriority(-1)   // truncate this before the title
                    }

                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(expanded ? 90 : 0))
                        .padding(.leading, 14)
                        .padding(.trailing, 4)
                }
                .contentShape(Rectangle())
                .onTapGesture {
                    withAnimation(.easeOut(duration: 0.18)) {
                        expandedActionID = expanded ? nil : action.id
                    }
                }
            }

            // ── BODY (only when expanded) ───────────────────────────────────────
            if expanded {
                VStack(alignment: .leading, spacing: 0) {
                    let rows = settingRows(action)
                    ForEach(Array(rows.enumerated()), id: \.element) { idx, row in
                        if idx > 0 { Divider() }
                        settingRowView(ci, ai, action, row)
                    }
                    if hasContentOptions(action.task) {
                        if !rows.isEmpty { Divider() }
                        contentOptionsBlock(ci, ai, action)
                    }
                }
                .padding(.leading, 28)   // align under the icon, past the grip
                .padding(.trailing, 4)
                .transition(.opacity)
            }
        }
        .padding(.vertical, 9).padding(.horizontal, 2)
        .frame(maxWidth: .infinity, alignment: .leading)
        // No box: flat rows, separated by a hairline in the list above.
        .contentShape(Rectangle())
    }

    /// A calm, plain-text summary of an action's settings, shown under the title
    /// when the row is collapsed — enough context to decide whether to open it.
    private func summaryText(_ a: CardAction) -> String {
        var parts: [String] = []
        switch a.task {
        case .translate:
            let n = max(a.languages.count, 1)
            parts.append("\(n) " + UIText.t(n == 1 ? "language" : "languages", in: app))
        case .synonyms, .antonyms:
            parts.append("\(a.count) " + UIText.t("results", in: app))
        case .conjugate:
            parts.append("\(a.conjugationTenses.count) " + UIText.t("tenses", in: app))
        case .tone:
            parts.append("\(a.tones.count) " + UIText.t("tones", in: app))
        case .define:
            let n = a.defineFields.count
            parts.append("\(n) " + UIText.t(n == 1 ? "field" : "fields", in: app))
        default:
            break
        }
        if a.task != .translate {
            parts.append(UIText.t(a.loadMode == .onDemand ? "On demand" : "Instant", in: app))
        }
        if supportsWordLimit(a.task) {
            parts.append(a.wordLimit == 0 ? UIText.t("Any length", in: app)
                                          : "≤ \(a.wordLimit) " + UIText.t("words", in: app))
        }
        if supportsWordExpand(a.task) && a.autoWordExpand && a.loadMode == .onDemand {
            parts.append(UIText.t("auto for 1 word", in: app))
        }
        if a.sentencesOnly {
            parts.append(UIText.t("sentences only", in: app))
        }
        return parts.joined(separator: " · ")
    }

    /// The slim colour bar on the far left. It IS the colour control now (the
    /// right-hand dot is gone): click it to open the preset palette.
    /// The drag grip, now inside the row (just right of the colour bar). Dragging
    /// it reorders the sections.
    private func actionGrip(_ ci: Int, _ action: CardAction) -> some View {
        Image(systemName: "line.3.horizontal")
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(.secondary.opacity(0.55))
            .frame(width: 18, height: 28)
            .contentShape(Rectangle())
            .onDrag({
                draggingAction = action
                if liveOrder == nil { liveOrder = cards[ci].actions }
                GramatixLog.log("drag", "onDrag START — grip of \(action.task.rawValue)")
                return NSItemProvider(object: action.id.uuidString as NSString)
            }, preview: { Color.clear.frame(width: 1, height: 1) })
            .help("Drag to reorder")
    }

    /// A Custom action shows the name the user gave it.
    private func actionDisplayName(_ a: CardAction) -> String {
        if a.task == .custom, !a.customName.trimmingCharacters(in: .whitespaces).isEmpty {
            return a.customName
        }
        return a.task.title
    }

    private func supportsWordLimit(_ task: LLMTask) -> Bool {
        switch task {
        case .correct, .rules, .translate, .conjugate: return true
        default: return false
        }
    }

    /// Tasks that are meaningful for a single word — they can opt to auto-show
    /// inline when just one word is selected (instead of staying on-demand).
    private func supportsWordExpand(_ task: LLMTask) -> Bool {
        switch task {
        case .define, .synonyms, .antonyms, .conjugate: return true
        default: return false
        }
    }

    // MARK: — Action settings: labeled rows (the redesigned editor) ────────────
    //
    // Each setting is its own labeled row with the control that matches its kind:
    // a boolean → a native switch, a two-state choice → a segmented control, a
    // many-value choice → a dropdown. State is carried by the control's SHAPE
    // (knob position, highlighted segment), never by a faint colour change.

    /// The ordered settings rows visible for a given action.
    private enum ActionSettingRow: Hashable { case runs, length, autoWord, sentencesOnly, customCopy }

    private func settingRows(_ a: CardAction) -> [ActionSettingRow] {
        var r: [ActionSettingRow] = []
        // Translation sets the run mode PER LANGUAGE (chips below), so no Runs row.
        if a.task != .translate { r.append(.runs) }
        if supportsWordLimit(a.task) { r.append(.length) }
        if supportsWordExpand(a.task) && a.loadMode == .onDemand { r.append(.autoWord) }
        if supportsSentencesOnly(a.task) { r.append(.sentencesOnly) }
        if a.task == .custom { r.append(.customCopy) }
        return r
    }

    /// A single labeled settings row: title (+ caption) on the left, control on the right.
    private func settingRow<Control: View>(_ title: String,
                                           caption: String? = nil,
                                           @ViewBuilder control: () -> Control) -> some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 13))
                if let caption {
                    Text(caption).font(.system(size: 11)).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 12)
            control()
        }
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func settingRowView(_ ci: Int, _ ai: Int, _ action: CardAction, _ row: ActionSettingRow) -> some View {
        switch row {
        case .runs:
            settingRow(UIText.t("Runs", in: app),
                       caption: UIText.t("When this section is generated", in: app)) {
                Picker("", selection: Binding(get: { action.loadMode },
                                              set: { setLoadMode(ci, ai, $0) })) {
                    Text(UIText.t("Instant", in: app)).tag(CardAction.LoadMode.instant)
                    Text(UIText.t("On demand", in: app)).tag(CardAction.LoadMode.onDemand)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
            }
        case .length:
            settingRow(UIText.t("Length limit", in: app),
                       caption: UIText.t("Skip when the text is longer", in: app)) {
                limitMenu(ci, ai, action)
            }
        case .autoWord:
            settingRow(UIText.t("Auto for one word", in: app),
                       caption: UIText.t("Show inline when a single word is selected", in: app)) {
                switchControl(action.autoWordExpand) { setAutoWordExpand(ci, ai, $0) }
            }
        case .sentencesOnly:
            settingRow(UIText.t("Sentences only", in: app),
                       caption: UIText.t("A single word skips this — just define it", in: app)) {
                switchControl(action.sentencesOnly) { setSentencesOnly(ci, ai, $0) }
            }
        case .customCopy:
            settingRow(UIText.t("Copyable result", in: app),
                       caption: UIText.t("One-click copy + the replace button (off = plain text)", in: app)) {
                switchControl(action.customCopyable) { setCustomCopyable(ci, ai, $0) }
            }
        }
    }

    /// A native switch bound to a boolean setter — unmistakable on/off state.
    private func switchControl(_ isOn: Bool, _ set: @escaping (Bool) -> Void) -> some View {
        Toggle("", isOn: Binding(get: { isOn }, set: { set($0) }))
            .toggleStyle(.switch)
            .labelsHidden()
            .controlSize(.small)
    }

    /// The word-limit chooser as a bordered dropdown (many values → a menu).
    private func limitMenu(_ ci: Int, _ ai: Int, _ action: CardAction) -> some View {
        Menu {
            Button((action.wordLimit == 0 ? "✓ " : "") + UIText.t("Any length", in: app)) { setWordLimit(ci, ai, 0) }
            Divider()
            ForEach([10, 25, 50, 100, 200], id: \.self) { n in
                Button((action.wordLimit == n ? "✓ " : "") + UIText.t("Hide over", in: app) + " \(n) " + UIText.t("words", in: app)) {
                    setWordLimit(ci, ai, n)
                }
            }
        } label: {
            HStack(spacing: 5) {
                Text(action.wordLimit == 0 ? UIText.t("Any length", in: app)
                                           : "≤ \(action.wordLimit) " + UIText.t("words", in: app))
                    .font(.system(size: 12))
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold))
            }
            .foregroundStyle(.primary)
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.18)))
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
        .help("Hide this section when the selected text is longer than this (it isn't requested either — faster, cheaper).")
    }

    /// Whether this task exposes task-specific content options (languages, tones, …).
    private func hasContentOptions(_ task: LLMTask) -> Bool {
        switch task {
        case .translate, .tone, .conjugate, .synonyms, .antonyms, .custom, .define: return true
        case .correct, .rephrase, .rules, .styleCheck,
             .pronounce, .wordFamily, .falseFriends, .etymology, .explain: return false
        }
    }

    private func contentOptionsLabel(_ task: LLMTask) -> String {
        switch task {
        case .translate:            return UIText.t("Languages", in: app)
        case .tone:                 return UIText.t("Tones", in: app)
        case .conjugate:            return UIText.t("Tenses", in: app)
        case .synonyms, .antonyms:  return UIText.t("Results", in: app)
        case .define:               return UIText.t("Fields", in: app)
        case .custom:               return UIText.t("Prompt", in: app)
        default:                    return UIText.t("Options", in: app)
        }
    }

    /// The task-specific chips (languages, tones, fields…) under a clear label.
    private func contentOptionsBlock(_ ci: Int, _ ai: Int, _ action: CardAction) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(contentOptionsLabel(action.task))
                .font(.system(size: 13))
            contentPills(ci, ai, action)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 9)
    }

    // MARK: Pills (a setting shown as its own value, edited in place)

    /// The shared pill chrome.
    private func pillLabel(_ text: String, icon: String? = nil,
                           emphasized: Bool = false) -> some View {
        HStack(spacing: 4) {
            if let icon {
                Image(systemName: icon).font(.system(size: 9, weight: .semibold))
            }
            Text(text).font(.caption)
        }
        .foregroundStyle(emphasized ? Color.primary : Color.secondary)
        .padding(.horizontal, 8).padding(.vertical, 3)
        .background(Color.primary.opacity(0.07), in: Capsule())
        .contentShape(Capsule())
    }

    // MARK: Colour (preset palette in a small popover)

    /// The curated section palette — the task defaults plus a few extras. A grid
    /// of one-click dots beats the huge native colour well for this job.
    private static let presetColors: [String] = [
        "#34C759", "#007AFF", "#30B0C7", "#AF52DE", "#FF9500", "#FF2D55",
        "#5856D6", "#00C7BE", "#32ADE6", "#FFCC00", "#FF3B30", "#A2845E"
    ]

    private func colorPalette(_ ci: Int, _ ai: Int, _ action: CardAction) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(22), spacing: 8), count: 6),
                      spacing: 8) {
                ForEach(Self.presetColors, id: \.self) { hex in
                    Button {
                        setColorHex(ci, ai, hex)
                        colorEditing = nil
                    } label: {
                        Circle()
                            .fill(Color(hex: hex) ?? .gray)
                            .frame(width: 20, height: 20)
                            .overlay(
                                Circle().strokeBorder(
                                    Color.white.opacity(action.colorHex.caseInsensitiveCompare(hex) == .orderedSame ? 0.9 : 0),
                                    lineWidth: 2)
                            )
                    }
                    .buttonStyle(.plain)
                }
            }
            HStack(spacing: 10) {
                Button("Default") { resetColor(ci, ai); colorEditing = nil }
                    .font(.caption)
                Spacer()
                ColorPicker("", selection: colorBinding(ci, ai), supportsOpacity: false)
                    .labelsHidden()
                    .help("Custom colour")
            }
        }
        .padding(12)
    }

    /// The action's CONTENT settings as pills, on their own wrapping row.
    /// Correction and Rephrasing have none (their whole config is the shared
    /// behaviour pills in the header row).
    @ViewBuilder
    private func contentPills(_ ci: Int, _ ai: Int, _ action: CardAction) -> some View {
        switch action.task {
        case .translate:
            languagePills(ci, ai, action)
        case .tone:
            tonePills(ci, ai, action.tones)
        case .conjugate:
            tensesPill(ci, ai, action.conjugationTenses)
        case .synonyms, .antonyms:
            countPill(ci, ai, action.count)
        case .custom:
            customInlineEditor(ci, ai, action)
        case .define:
            defineFieldPills(ci, ai, action)
        // Grammar rules / Style explanations now follow the app language and the
        // immersion toggle globally (Settings → App language), so there's no
        // per-card "Explain in" pill anymore.
        case .correct, .rephrase, .rules, .styleCheck,
             .pronounce, .wordFamily, .falseFriends, .etymology, .explain:
            EmptyView()
        }
    }

    /// Define's fields, each a toggle pill. Meaning is always shown (a locked
    /// chip); the rest are added/removed at will.
    private func defineFieldPills(_ ci: Int, _ ai: Int, _ action: CardAction) -> some View {
        let enabled = Set(action.defineFields)
        return FlowLayout(spacing: 6, lineSpacing: 6) {
            ForEach(DefineField.allCases) { field in
                Button { toggleDefineField(ci, ai, field) } label: {
                    pillLabel(UIText.t(field.title, in: app),
                              icon: enabled.contains(field) ? "checkmark" : "plus",
                              emphasized: enabled.contains(field))
                }
                .buttonStyle(.plain)
                .help(enabled.contains(field)
                      ? "Shown in the definition — click to remove."
                      : "Click to add this to the definition.")
            }
        }
    }

    private func toggleDefineField(_ ci: Int, _ ai: Int, _ field: DefineField) {
        updateCards {
            guard $0.indices.contains(ci), $0[ci].actions.indices.contains(ai) else { return }
            var f = $0[ci].actions[ai].defineFields
            if let idx = f.firstIndex(of: field) {
                f.remove(at: idx)
            } else {
                f.append(field)
                f.sort { (DefineField.allCases.firstIndex(of: $0) ?? 0)
                       < (DefineField.allCases.firstIndex(of: $1) ?? 0) }
            }
            $0[ci].actions[ai].defineFields = f
        }
    }

    /// The dashed "add" pill (languages, tones).
    private func addPillLabel(_ text: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: "plus").font(.system(size: 9, weight: .semibold))
            Text(text).font(.caption)
        }
        .foregroundStyle(.secondary)
        .padding(.horizontal, 8).padding(.vertical, 3)
        .background(Color.primary.opacity(0.04), in: Capsule())
        .overlay(Capsule().strokeBorder(Color.primary.opacity(0.15),
                                        style: StrokeStyle(lineWidth: 1, dash: [3])))
        .contentShape(Capsule())
    }

    /// One pill per tone (click → remove) + a dashed "add" pill with the grouped
    /// catalog. Everything visible, edited in place.
    private func tonePills(_ ci: Int, _ ai: Int, _ tones: [String]) -> some View {
        FlowLayout(spacing: 6, lineSpacing: 6) {
            ForEach(tones, id: \.self) { tone in
                Menu {
                    Button("Remove", role: .destructive) { toggleTone(ci, ai, tone) }
                } label: {
                    pillLabel(tone, icon: "theatermasks", emphasized: true)
                }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
            }
            Menu {
                ForEach(ToneCatalog.groups, id: \.name) { group in
                    Section(group.name) {
                        ForEach(group.tones.filter { !tones.contains($0) }, id: \.self) { tone in
                            Button(tone) { toggleTone(ci, ai, tone) }
                        }
                    }
                }
            } label: {
                addPillLabel("Tone")
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
        }
    }

    /// Conjugation tenses: one picker pill showing the count.
    private func tensesPill(_ ci: Int, _ ai: Int, _ tenses: [String]) -> some View {
        Menu {
            ForEach(ConjugationCatalog.universalTenses, id: \.self) { tense in
                Button { toggleTense(ci, ai, tense) } label: {
                    Text((tenses.contains(tense) ? "✓ " : "") + tense)
                }
            }
        } label: {
            pillLabel(tenses.isEmpty ? UIText.t("Choose tenses", in: app)
                      : "\(tenses.count) " + UIText.t(tenses.count == 1 ? "tense" : "tenses", in: app),
                      icon: "tablecells", emphasized: true)
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
        .help(tenses.isEmpty ? "Pick the tenses to conjugate"
              : tenses.joined(separator: ", "))
    }

    /// Synonyms / antonyms count: a picker pill (1…10).
    private func countPill(_ ci: Int, _ ai: Int, _ count: Int) -> some View {
        Menu {
            ForEach(1...10, id: \.self) { n in
                Button((count == n ? "✓ " : "") + "\(n) results") { setCount(ci, ai, n) }
            }
        } label: {
            pillLabel("\(count) " + UIText.t("results", in: app), icon: "number", emphasized: true)
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
    }

    /// Custom action: name + instruction edited INLINE, right inside the expanded
    /// action (no floating popover — that was fiddly and easy to lose focus in). The
    /// editor keeps a LOCAL text buffer so typing stays smooth even though every commit
    /// re-encodes the cards; a stable `.id` preserves that buffer across re-renders.
    private func customInlineEditor(_ ci: Int, _ ai: Int, _ action: CardAction) -> some View {
        CustomActionEditor(name: action.customName, prompt: action.customPrompt, app: app) { name, prompt in
            updateCards {
                guard $0.indices.contains(ci), $0[ci].actions.indices.contains(ai) else { return }
                $0[ci].actions[ai].customName = name
                $0[ci].actions[ai].customPrompt = prompt
            }
        }
        .id(action.id)
    }

    /// Languages as numbered CHIPS. Drag a chip to reorder (live, like Safari
    /// tabs); click it for its run mode or to remove it. A chip carries its OWN
    /// run mode: ⚡ instant, hand = on-demand.
    private func languagePills(_ ci: Int, _ ai: Int, _ action: CardAction) -> some View {
        let langs = action.languages
        return VStack(alignment: .leading, spacing: 6) {
            if langs.isEmpty {
                Text("No language — defaults to English.")
                    .rowHint()
            }
            FlowLayout(spacing: 6, lineSpacing: 6) {
                ForEach(langs, id: \.self) { lang in
                    let li = langs.firstIndex(of: lang) ?? 0
                    let onDemand = action.loadMode == .onDemand
                        || action.onDemandLanguages.contains(lang)
                    let menuKey = "\(action.id.uuidString)|\(lang)"
                    // A PLAIN view, not a Menu: a Menu grabs the mouse-down to
                    // open itself, which kills the drag before it can start.
                    // Tap → small action popover; press-and-move → reorder.
                    HStack(spacing: 5) {
                        Text("\(li + 1)")
                            .font(.system(size: 9, weight: .bold).monospacedDigit())
                            .foregroundStyle(.secondary)
                        Text(UIText.language(lang, in: app)).font(.caption)
                        Image(systemName: onDemand ? "hand.tap" : "bolt.fill")
                            .font(.system(size: 8, weight: .semibold))
                            .foregroundStyle(.secondary)
                        Image(systemName: "chevron.down")
                            .font(.system(size: 7, weight: .semibold))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 9).padding(.vertical, 4)
                    .background(Color.primary.opacity(0.07), in: Capsule())
                    .contentShape(Capsule())
                    .opacity(draggingLanguage == lang && draggingLanguageAction == action.id ? 0.4 : 1)
                    .onTapGesture { languageMenu = menuKey }
                    .onDrag {
                        draggingLanguage = lang
                        draggingLanguageAction = action.id
                        return NSItemProvider(object: lang as NSString)
                    }
                    .onDrop(of: [.text], delegate: LanguagePillDropDelegate(
                        target: lang,
                        isSameAction: { draggingLanguageAction == action.id },
                        dragging: $draggingLanguage,
                        reorder: { dragged in
                            withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                                reorderLanguage(ci, ai, dragged: dragged, over: lang)
                            }
                        }
                    ))
                    .popover(isPresented: Binding(get: { languageMenu == menuKey },
                                                  set: { if !$0 { languageMenu = nil } }),
                             arrowEdge: .bottom) {
                        VStack(alignment: .leading, spacing: 0) {
                            Button {
                                setLanguageOnDemand(ci, ai, lang, !onDemand)
                                languageMenu = nil
                            } label: {
                                Label(onDemand ? "Run instantly" : "Run on demand",
                                      systemImage: onDemand ? "bolt.fill" : "hand.tap")
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .buttonStyle(.borderless)
                            .padding(.vertical, 4)
                            Divider()
                            Button(role: .destructive) {
                                removeLanguage(ci, ai, li)
                                languageMenu = nil
                            } label: {
                                Label("Remove", systemImage: "trash")
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .buttonStyle(.borderless)
                            .padding(.vertical, 4)
                        }
                        .padding(8)
                        .frame(width: 180)
                    }
                    .help(onDemand ? "\(lang): generated when its chip is clicked on the card"
                                   : "\(lang): generated as soon as the panel opens")
                }
                if langs.count < 6 {
                    Menu {
                        ForEach(WidgetSpec.commonLanguages.filter { !langs.contains($0) }, id: \.self) { lang in
                            Button(lang) { addLanguage(ci, ai, lang) }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "plus").font(.system(size: 9, weight: .semibold))
                            Text("Add").font(.caption)
                        }
                        .padding(.horizontal, 9).padding(.vertical, 4)
                        .background(Color.primary.opacity(0.05), in: Capsule())
                        .overlay(Capsule().strokeBorder(Color.primary.opacity(0.12),
                                                        style: StrokeStyle(lineWidth: 1, dash: [3])))
                        .contentShape(Capsule())
                    }
                    .menuStyle(.button)
                    .buttonStyle(.plain)
                    .menuIndicator(.hidden)
                    .fixedSize()
                }
            }
            Text("Priority order, left to right — drag a language to reorder; click it to set when it runs or remove it.")
                .font(.caption2).foregroundStyle(.secondary)
        }
        // Fallback: a drop released outside any pill still clears the drag state.
        .onDrop(of: [.text], isTargeted: nil) { _ in
            draggingLanguage = nil
            draggingLanguageAction = nil
            return true
        }
    }

    /// Live reorder while dragging: the dragged language takes the hovered
    /// pill's slot (Safari-tab style).
    private func reorderLanguage(_ ci: Int, _ ai: Int, dragged: String, over target: String) {
        updateCards {
            guard $0.indices.contains(ci), $0[ci].actions.indices.contains(ai) else { return }
            var langs = $0[ci].actions[ai].languages
            guard let from = langs.firstIndex(of: dragged),
                  let to = langs.firstIndex(of: target), from != to else { return }
            langs.move(fromOffsets: IndexSet(integer: from),
                       toOffset: to > from ? to + 1 : to)
            $0[ci].actions[ai].languages = langs
        }
    }

    /// Sets ONE language's run mode. Normalizes the legacy action-level
    /// "everything on demand" into per-language flags first, so flipping one
    /// language never silently changes the others.
    private func setLanguageOnDemand(_ ci: Int, _ ai: Int, _ lang: String, _ onDemand: Bool) {
        updateCards {
            guard $0.indices.contains(ci), $0[ci].actions.indices.contains(ai) else { return }
            var a = $0[ci].actions[ai]
            if a.loadMode == .onDemand {
                a.onDemandLanguages = a.languages
                a.loadMode = .instant
            }
            if onDemand {
                if !a.onDemandLanguages.contains(lang) { a.onDemandLanguages.append(lang) }
            } else {
                a.onDemandLanguages.removeAll { $0 == lang }
            }
            $0[ci].actions[ai] = a
        }
    }

    // MARK: Mutations

    private func updateCards(_ transform: (inout [Card]) -> Void) {
        var c = services.preferences.cards
        transform(&c)
        services.preferences.cards = c
    }

    private func deleteCard(_ id: UUID) {
        guard cards.count > 1 else { return }
        updateCards { $0.removeAll { $0.id == id } }
        let remaining = services.preferences.cards
        if services.preferences.activeCardID == id {
            services.preferences.activeCardID = remaining.first?.id ?? id
        }
        if selectedCardID == id { selectedCardID = remaining.first?.id }
    }

    private func nameBinding(_ ci: Int) -> Binding<String> {
        Binding(
            get: { cards.indices.contains(ci) ? cards[ci].name : "" },
            set: { v in updateCards { if $0.indices.contains(ci) { $0[ci].name = v } } }
        )
    }

    private func colorBinding(_ ci: Int, _ ai: Int) -> Binding<Color> {
        Binding(
            get: {
                guard cards.indices.contains(ci), cards[ci].actions.indices.contains(ai) else { return .gray }
                let a = cards[ci].actions[ai]
                return CardColors.resolve(hex: a.colorHex, task: a.task)
            },
            set: { newColor in
                updateCards {
                    if $0.indices.contains(ci), $0[ci].actions.indices.contains(ai) {
                        $0[ci].actions[ai].colorHex = newColor.toHex()
                    }
                }
            }
        )
    }

    private func resetColor(_ ci: Int, _ ai: Int) {
        updateCards {
            if $0.indices.contains(ci), $0[ci].actions.indices.contains(ai) {
                $0[ci].actions[ai].colorHex = ""
            }
        }
    }

    private func indexOfAction(_ ci: Int, _ id: UUID) -> Int {
        guard cards.indices.contains(ci) else { return 0 }
        return cards[ci].actions.firstIndex { $0.id == id } ?? 0
    }

    /// The order shown while editing: the in-memory `liveOrder` during a drag
    /// (cheap, no disk writes), otherwise the saved order.
    private func displayedActions(_ ci: Int) -> [CardAction] {
        liveOrder ?? (cards.indices.contains(ci) ? cards[ci].actions : [])
    }

    /// Binding the drop delegate reorders during a drag — writes to `liveOrder`
    /// only (committed to disk once, on drop).
    private func liveOrderBinding(_ ci: Int) -> Binding<[CardAction]> {
        Binding(
            get: { displayedActions(ci) },
            set: { liveOrder = $0 }
        )
    }

    /// Persist the reordered list once the drag ends.
    private func commitOrder(_ ci: Int) {
        GramatixLog.log("drag", "commitOrder — liveOrder=\(liveOrder?.map { $0.task.rawValue }.joined(separator: ",") ?? "nil")")
        if let lo = liveOrder {
            updateCards { if $0.indices.contains(ci) { $0[ci].actions = lo } }
        }
        liveOrder = nil
        draggingAction = nil
    }


    /// Sets a synonyms/antonyms result count (1…10).
    private func setCount(_ ci: Int, _ ai: Int, _ count: Int) {
        updateCards {
            guard $0.indices.contains(ci), $0[ci].actions.indices.contains(ai) else { return }
            $0[ci].actions[ai].count = min(max(count, 1), 10)
        }
    }

    /// Sets a section's colour from the preset palette.
    private func setColorHex(_ ci: Int, _ ai: Int, _ hex: String) {
        updateCards {
            guard $0.indices.contains(ci), $0[ci].actions.indices.contains(ai) else { return }
            $0[ci].actions[ai].colorHex = hex
        }
    }

    private func addAction(_ ci: Int, _ a: CardAction) {
        updateCards { if $0.indices.contains(ci) { $0[ci].actions.append(a) } }
    }
    private func removeAction(_ ci: Int, _ ai: Int) {
        updateCards {
            if $0.indices.contains(ci), $0[ci].actions.indices.contains(ai) {
                $0[ci].actions.remove(at: ai)
            }
        }
    }
    private func addLanguage(_ ci: Int, _ ai: Int, _ lang: String) {
        updateCards {
            guard $0.indices.contains(ci), $0[ci].actions.indices.contains(ai) else { return }
            guard $0[ci].actions[ai].languages.count < 6,
                  !$0[ci].actions[ai].languages.contains(lang) else { return }
            $0[ci].actions[ai].languages.append(lang)
        }
    }
    private func removeLanguage(_ ci: Int, _ ai: Int, _ li: Int) {
        updateCards {
            guard $0.indices.contains(ci), $0[ci].actions.indices.contains(ai),
                  $0[ci].actions[ai].languages.indices.contains(li) else { return }
            $0[ci].actions[ai].languages.remove(at: li)
        }
    }
    /// Toggles one modifier bit on a card's trigger shortcut. A combination is
    /// UNIQUE across cards: assigning it here clears it from any other card.
    private func toggleTriggerModifier(_ ci: Int, _ flag: UInt) {
        updateCards {
            guard $0.indices.contains(ci) else { return }
            $0[ci].triggerModifiers ^= flag
            let combo = $0[ci].triggerModifiers
            if combo != 0 {
                for i in $0.indices where i != ci && $0[i].triggerModifiers == combo {
                    $0[i].triggerModifiers = 0
                }
            }
        }
    }

    /// Sets an action's word limit (0 = Off — always shown).
    private func setWordLimit(_ ci: Int, _ ai: Int, _ limit: Int) {
        updateCards {
            guard $0.indices.contains(ci), $0[ci].actions.indices.contains(ai) else { return }
            $0[ci].actions[ai].wordLimit = max(0, limit)
        }
    }

    /// Sets when the action runs (instantly, or on demand via its chip).
    private func setLoadMode(_ ci: Int, _ ai: Int, _ mode: CardAction.LoadMode) {
        updateCards {
            guard $0.indices.contains(ci), $0[ci].actions.indices.contains(ai) else { return }
            $0[ci].actions[ai].loadMode = mode
        }
    }

    private func setAutoWordExpand(_ ci: Int, _ ai: Int, _ on: Bool) {
        updateCards {
            guard $0.indices.contains(ci), $0[ci].actions.indices.contains(ai) else { return }
            $0[ci].actions[ai].autoWordExpand = on
        }
    }

    private func setSentencesOnly(_ ci: Int, _ ai: Int, _ on: Bool) {
        updateCards {
            guard $0.indices.contains(ci), $0[ci].actions.indices.contains(ai) else { return }
            $0[ci].actions[ai].sentencesOnly = on
        }
    }

    private func setCustomCopyable(_ ci: Int, _ ai: Int, _ on: Bool) {
        updateCards {
            guard $0.indices.contains(ci), $0[ci].actions.indices.contains(ai) else { return }
            $0[ci].actions[ai].customCopyable = on
        }
    }

    /// Sections that run on BOTH a word and a sentence, so "sentences only" is a
    /// meaningful choice (skip them on a lone-word lookup → pure dictionary).
    private func supportsSentencesOnly(_ task: LLMTask) -> Bool {
        [.correct, .rules, .translate].contains(task)
    }

    /// Toggles one tone on a Tone action (keeps the catalog's order).
    private func toggleTone(_ ci: Int, _ ai: Int, _ tone: String) {
        updateCards {
            guard $0.indices.contains(ci), $0[ci].actions.indices.contains(ai) else { return }
            var tones = $0[ci].actions[ai].tones
            if let idx = tones.firstIndex(of: tone) {
                tones.remove(at: idx)
            } else {
                tones.append(tone)
                tones.sort { (ToneCatalog.all.firstIndex(of: $0) ?? 0)
                           < (ToneCatalog.all.firstIndex(of: $1) ?? 0) }
            }
            $0[ci].actions[ai].tones = tones
        }
    }

    // MARK: Conjugation mutators

    private func toggleTense(_ ci: Int, _ ai: Int, _ tense: String) {
        updateCards {
            guard $0.indices.contains(ci), $0[ci].actions.indices.contains(ai) else { return }
            var tenses = $0[ci].actions[ai].conjugationTenses
            if let idx = tenses.firstIndex(of: tense) {
                tenses.remove(at: idx)
            } else {
                tenses.append(tense)
                // Keep the catalog's order for a tidy display.
                tenses.sort { (ConjugationCatalog.universalTenses.firstIndex(of: $0) ?? 0)
                            < (ConjugationCatalog.universalTenses.firstIndex(of: $1) ?? 0) }
            }
            $0[ci].actions[ai].conjugationTenses = tenses
        }
    }
}

/// Live reorder for the language pills: entering a pill while dragging moves the
/// dragged language into its slot immediately (the row animates), and releasing
/// simply ends the gesture — the order is already right.
private struct LanguagePillDropDelegate: DropDelegate {
    let target: String
    let isSameAction: () -> Bool
    @Binding var dragging: String?
    let reorder: (String) -> Void

    func dropEntered(info: DropInfo) {
        guard isSameAction(), let dragged = dragging, dragged != target else { return }
        reorder(dragged)
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }

    func performDrop(info: DropInfo) -> Bool {
        dragging = nil
        return true
    }
}

// MARK: - Drag-to-reorder (card editor)

/// A live, NON-interactive preview of the floating card, built from seeded sample
/// data (no LLM call). The VM is rebuilt whenever the card's actions change; the
/// glass tint & behaviour follow the card's appearance in real time.
/// Whether the live preview shows a single-word lookup or a sentence — the two
/// behave differently (word-only vs sentence-only sections), so the editor can
/// toggle between them.
enum PreviewMode: String, CaseIterable, Identifiable { case sentence, word
    var id: String { rawValue }
}

/// Inline editor for a Custom action's name + instruction. Keeps a LOCAL text buffer
/// so typing is smooth and never loses focus, and commits to the card on each change.
private struct CustomActionEditor: View {
    let app: String
    let commit: (String, String) -> Void
    @State private var localName: String
    @State private var localPrompt: String

    init(name: String, prompt: String, app: String, commit: @escaping (String, String) -> Void) {
        self.app = app
        self.commit = commit
        _localName = State(initialValue: name)
        _localPrompt = State(initialValue: prompt)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(UIText.t("Name", in: app)).font(.system(size: 11)).foregroundStyle(.secondary)
                TextField(UIText.t("e.g. Reply draft", in: app), text: $localName)
                    .textFieldStyle(.roundedBorder).font(.system(size: 13))
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(UIText.t("Instruction", in: app)).font(.system(size: 11)).foregroundStyle(.secondary)
                TextField(UIText.t("What should this do with the selected text? e.g. Explain it simply, or turn it into a bullet list.", in: app),
                          text: $localPrompt, axis: .vertical)
                    .textFieldStyle(.roundedBorder).font(.system(size: 13)).lineLimit(4...12)
            }
            Text(UIText.t("The result appears on the card as its own section.", in: app))
                .font(.system(size: 11)).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // DEBOUNCE : `commit` ré-encode et persiste le tableau `cards` entier.
        // Le faire à CHAQUE frappe multipliait les écritures disque pour rien ;
        // 400 ms après la dernière frappe suffisent, et la sortie de vue
        // committe immédiatement ce qui reste en attente.
        .onChange(of: localName) { _, _ in scheduleCommit() }
        .onChange(of: localPrompt) { _, _ in scheduleCommit() }
        .onDisappear { pendingCommit?.cancel(); commit(localName, localPrompt) }
    }

    @State private var pendingCommit: Task<Void, Never>?

    private func scheduleCommit() {
        pendingCommit?.cancel()
        let name = localName, prompt = localPrompt
        pendingCommit = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard !Task.isCancelled else { return }
            commit(name, prompt)
        }
    }
}

private struct CardPreview: View {
    let card: Card
    let router: LLMRouter
    let priorityLanguages: [String]
    let appLanguage: String
    var mode: PreviewMode = .sentence
    var cardWidth: CGFloat = 380

    @State private var model: ResultViewModel?

    /// La marge transparente autour de la carte, identique à celle du panneau
    /// flottant (`FloatingPanelController.cardMargin`). L'aperçu doit montrer la
    /// carte telle qu'elle apparaît, pas une version recadrée.
    private static let panelMargin: CGFloat = 16

    var body: some View {
        let look = card.appearance
        Group {
            if let model {
                ResultView(
                    viewModel: model,
                    // LA MÊME MARGE QUE LE VRAI PANNEAU, ET ELLE N'EST PAS
                    // DÉCORATIVE. Le point rouge est posé À CHEVAL sur l'angle
                    // arrondi : son centre tombe exactement sur la courbe, donc
                    // sa moitié extérieure vit dans cette marge. Sans elle, il
                    // n'avait pas de place, il était rogné et paraissait mal
                    // centré. 16 points, la valeur du contrôleur de panneau.
                    cardMargin: Self.panelMargin,
                    showClose: !look.dismissOnOutsideClick,
                    closeOnLeft: look.closeButtonOnLeft,
                    cardName: card.name,
                    onPreferredHeight: { _ in },
                    onReplace: { _ in },
                    onClose: { },
                    showColors: look.showColors,
                    appLanguage: appLanguage,
                    liquidGlass: look.liquidGlass,
                    glassTintShade: look.backgroundShade,
                    glassTintOpacity: look.backgroundOpacity
                )
                // NE PAS S'ÉTIRER, NI EN HAUTEUR NI EN LARGEUR.
                //
                // `ResultView` finit par `.frame(maxWidth: .infinity,
                // maxHeight: .infinity, alignment: .top)`. Dans la vraie fenêtre
                // c'est invisible : elle est taillée exactement à la carte. Ici
                // la colonne est plus haute ET plus large, alors la vue prenait
                // toute la place — d'où le grand vide sous la dernière section,
                // et surtout un fond bien plus large que la carte, dont le bord
                // ne tombait plus là où le point rouge l'attend.
                //
                // `fixedSize()` sans argument fixe les DEUX axes à la taille
                // idéale, c'est-à-dire à la carte elle-même. C'est cette
                // largeur-là que le point d'angle prend pour repère.
                .fixedSize()
                // Le fond n'est teinté QUE sous la carte, pas sous la marge : il
                // se rétracte donc de la même valeur. C'est ce que fait le vrai
                // panneau, où le flou est un calque masqué à la forme de la carte.
                .background {
                    if !look.liquidGlass {
                        ZStack {
                            Self.blurMaterial(look.backgroundBlur)
                            Color(white: look.backgroundShade).opacity(look.backgroundOpacity)
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .padding(Self.panelMargin)
                    }
                }
                .environment(\.colorScheme, .dark)
                .allowsHitTesting(false)   // a preview, not a control surface
            }
        }
        .frame(maxWidth: .infinity)   // centre the card in the column
        .onAppear { rebuild() }
        // Only the ACTIONS change the content; appearance/name update live via the
        // body (no VM rebuild needed), so we don't churn the model on every slider.
        .onChange(of: card.actions) { _, _ in rebuild() }
        .onChange(of: mode) { _, _ in rebuild() }
        // La largeur et les langues prioritaires influencent le contenu du VM
        // (largeur de carte, sections dépendantes de la langue) : sans ces deux
        // déclencheurs, l'aperçu gardait l'ancienne largeur après un
        // redimensionnement de la fenêtre, et d'anciennes langues après un
        // changement de priorités.
        .onChange(of: cardWidth) { _, newWidth in model?.cardWidth = newWidth }
        .onChange(of: priorityLanguages) { _, _ in rebuild() }
    }

    private static func blurMaterial(_ blur: Double) -> some View {
        let material: Material
        if blur < 13 { material = .ultraThinMaterial }
        else if blur < 26 { material = .thinMaterial }
        else if blur < 39 { material = .regularMaterial }
        else { material = .thickMaterial }
        return Rectangle().fill(material)
    }

    private func rebuild() {
        let s = mode == .word ? Self.wordSample(for: appLanguage)
                              : Self.sample(for: appLanguage)
        // Source-AWARE expansion, so the preview shows EXACTLY the sections that a
        // real word (word-only sections) or a real sentence (sentence-only sections)
        // would produce — matching what the toggle promises.
        let widgets = card.expandedWidgets(sourceText: s.source, priorityLanguages: priorityLanguages)
        var seeded: [UUID: String] = [:]
        for w in widgets { seeded[w.id] = Self.output(for: w, sample: s, mode: mode) }
        let vm = ResultViewModel(sourceText: s.source, router: router, widgets: widgets,
                                 appLanguage: appLanguage, seededOutputs: seeded)
        vm.cardWidth = cardWidth   // drives the card's own internal width frame
        model = vm
    }

    /// A full set of plausible sample outputs, written in ONE language, so the
    /// preview reads naturally in whatever language the app is set to.
    private struct PreviewSample {
        let source: String        // a sentence carrying one small mistake
        let correction: String
        let rephrase: String
        let rules: String         // WRONG/FIX/TYPE/WHY block
        let define: String        // MEANING/… block
        let synonyms: String
        let antonyms: String
        let conjugation: String   // the sentence rewritten per tense
        // Word-only sections (defaulted so the sentence samples don't need them).
        var pronounce: String = ""
        var wordFamily: String = ""
        var falseFriends: String = ""
        var etymology: String = ""
    }

    /// Sample content per app language (falls back to English).
    private static func sample(for language: String) -> PreviewSample {
        switch language {
        case "French":
            return PreviewSample(
                source: "Il son content de recevoir votre retour.",
                correction: "Ils sont contents de recevoir votre retour.",
                rephrase: "Ils seraient ravis d'avoir votre avis.",
                rules: "WRONG: son\nFIX: sont\nTYPE: Grammaire\nWHY: « sont » est le verbe être au pluriel ; « son » est un déterminant possessif.",
                define: "MEANING: Ils se réjouissent de recevoir vos commentaires.\nNUANCE: ton poli et reconnaissant.",
                synonyms: "heureux, satisfait, ravi, comblé",
                antonyms: "mécontent, triste, insatisfait",
                conjugation: "TENSE: Présent\nIls sont contents de recevoir votre retour.\nTENSE: Imparfait\nIls étaient contents de recevoir votre retour.\nTENSE: Futur\nIls seront contents de recevoir votre retour.")
        case "Spanish":
            return PreviewSample(
                source: "Estan contentos de recibir tu comentario.",
                correction: "Están contentos de recibir tu comentario.",
                rephrase: "Les encantaría conocer tu opinión.",
                rules: "WRONG: Estan\nFIX: Están\nTYPE: Ortografía\nWHY: «están» lleva tilde en la «a» (palabra aguda terminada en -n).",
                define: "MEANING: Se alegran de recibir tus comentarios.\nNUANCE: tono cortés y agradecido.",
                synonyms: "feliz, satisfecho, encantado, contento",
                antonyms: "descontento, triste, insatisfecho",
                conjugation: "TENSE: Presente\nEstán contentos de recibir tu comentario.\nTENSE: Pretérito\nEstuvieron contentos de recibir tu comentario.\nTENSE: Futuro\nEstarán contentos de recibir tu comentario.")
        case "Portuguese":
            return PreviewSample(
                source: "Eles estao felizes por receber o seu feedback.",
                correction: "Eles estão felizes por receber o seu feedback.",
                rephrase: "Teriam todo o gosto em ouvir a sua opinião.",
                rules: "WRONG: estao\nFIX: estão\nTYPE: Ortografia\nWHY: «estão» escreve-se com til no «a» (3.ª pessoa do plural).",
                define: "MEANING: Ficam contentes por receber os seus comentários.\nNUANCE: tom cortês e agradecido.",
                synonyms: "feliz, contente, satisfeito, encantado",
                antonyms: "descontente, triste, insatisfeito",
                conjugation: "TENSE: Presente\nEles estão felizes por receber o seu feedback.\nTENSE: Pretérito\nEles estiveram felizes por receber o seu feedback.\nTENSE: Futuro\nEles estarão felizes por receber o seu feedback.")
        case "German":
            return PreviewSample(
                source: "Sie freuen sich uber Ihr Feedback.",
                correction: "Sie freuen sich über Ihr Feedback.",
                rephrase: "Wir würden uns über Ihre Meinung freuen.",
                rules: "WRONG: uber\nFIX: über\nTYPE: Rechtschreibung\nWHY: „über\" wird mit Umlaut „ü\" geschrieben.",
                define: "MEANING: Sie freuen sich, Ihr Feedback zu erhalten.\nNUANCE: höflicher, dankbarer Ton.",
                synonyms: "froh, erfreut, glücklich, zufrieden",
                antonyms: "unzufrieden, traurig, verärgert",
                conjugation: "TENSE: Präsens\nSie freuen sich über Ihr Feedback.\nTENSE: Präteritum\nSie freuten sich über Ihr Feedback.\nTENSE: Futur\nSie werden sich über Ihr Feedback freuen.")
        case "Italian":
            return PreviewSample(
                source: "Sono felici di ricevere il tuo comento.",
                correction: "Sono felici di ricevere il tuo commento.",
                rephrase: "Sarebbero lieti di conoscere la tua opinione.",
                rules: "WRONG: comento\nFIX: commento\nTYPE: Ortografia\nWHY: «commento» si scrive con due «m».",
                define: "MEANING: Sono contenti di ricevere i tuoi commenti.\nNUANCE: tono cortese e riconoscente.",
                synonyms: "felice, contento, lieto, soddisfatto",
                antonyms: "scontento, triste, insoddisfatto",
                conjugation: "TENSE: Presente\nSono felici di ricevere il tuo commento.\nTENSE: Passato\nErano felici di ricevere il tuo commento.\nTENSE: Futuro\nSaranno felici di ricevere il tuo commento.")
        default: // English
            return PreviewSample(
                source: "Their happy to recieve you're feedback.",
                correction: "They're happy to receive your feedback.",
                rephrase: "We'd be glad to hear your thoughts.",
                rules: "WRONG: recieve\nFIX: receive\nTYPE: Spelling\nWHY: \"i before e except after c\" — receive is spelled with -ei-.",
                define: "MEANING: They are glad to get your comments.\nNUANCE: polite, appreciative tone.",
                synonyms: "glad, pleased, delighted, content",
                antonyms: "unhappy, sad, displeased",
                conjugation: "TENSE: Present\nThey are happy to receive your feedback.\nTENSE: Past\nThey were happy to receive your feedback.\nTENSE: Future\nThey will be happy to receive your feedback.")
        }
    }

    /// A plausible translation of the sample, per target language.
    private static func translation(_ target: String?) -> String {
        switch target {
        case "French":     return "Ils sont heureux de recevoir vos commentaires."
        case "Spanish":    return "Están encantados de recibir tus comentarios."
        case "Portuguese": return "Ficam felizes por receber o seu feedback."
        case "German":     return "Sie freuen sich über Ihr Feedback."
        case "Italian":    return "Sono felici di ricevere il tuo feedback."
        case "Dutch":      return "Ze zijn blij met je feedback."
        case "Russian":    return "Они рады получить ваш отзыв."
        default:           return "They're happy to receive your feedback."
        }
    }

    /// Map a widget to its seeded sample content (never generated by the LLM).
    private static func output(for w: WidgetSpec, sample s: PreviewSample, mode: PreviewMode) -> String {
        switch w.task {
        case .correct:    return s.correction
        case .rules:      return s.rules
        case .rephrase:   return s.rephrase
        case .translate:  return mode == .word ? wordTranslation(w.language) : translation(w.language)
        case .synonyms:   return s.synonyms
        case .antonyms:   return s.antonyms
        case .define:     return s.define
        case .conjugate:  return s.conjugation
        case .tone:       return s.rephrase
        case .custom:     return s.rephrase
        case .styleCheck: return s.rephrase
        case .pronounce:    return s.pronounce
        case .wordFamily:   return s.wordFamily
        case .falseFriends: return s.falseFriends
        case .etymology:    return s.etymology
        case .explain:      return mode == .word ? "In plain words: a thing that illustrates a rule or a type."
                                                  : "In plain words: they're glad to receive your comments."
        }
    }

    /// A single-word translation of the word sample, per target language.
    private static func wordTranslation(_ target: String?) -> String {
        switch target {
        case "French":     return "exemple"
        case "Spanish":    return "ejemplo"
        case "Portuguese": return "exemplo"
        case "German":     return "Beispiel"
        case "Italian":    return "esempio"
        case "Dutch":      return "voorbeeld"
        case "Russian":    return "пример"
        default:           return "example"
        }
    }

    /// A single-WORD sample (with its word-only sections), per app language. Falls
    /// back to English for languages without a dedicated word sample.
    private static func wordSample(for language: String) -> PreviewSample {
        switch language {
        case "French":
            return PreviewSample(
                source: "exemple",
                correction: "exemple",
                rephrase: "exemple",
                rules: "",
                define: "MEANING: chose qui illustre une règle générale ou un type.\nGRAMMAR: nom masculin.\nFORMALITY: neutre.\nEXAMPLES: C'est un bon exemple. | Suis son exemple.\nCOLLOCATIONS: par exemple, bel exemple, donner l'exemple",
                synonyms: "modèle, illustration, cas, échantillon, spécimen",
                antonyms: "exception, contre-exemple",
                conjugation: "",
                pronounce: "IPA: /ɛɡ.zɑ̃pl/\nSAY: eg-ZANPL",
                wordFamily: "exemple, exemplaire (adj.), exemplifier (v.)",
                falseFriends: "Aucun faux-ami courant pour ce mot.",
                etymology: "ORIGIN: emprunté au latin « exemplum » (échantillon, modèle).\nFREQUENCY: très courant (A2).")
        default: // English (and any language without a word sample)
            return PreviewSample(
                source: "example",
                correction: "example",
                rephrase: "example",
                rules: "",
                define: "MEANING: a thing that illustrates a general rule or a type.\nGRAMMAR: noun.\nFORMALITY: neutral.\nEXAMPLES: This is a good example. | Follow her example.\nCOLLOCATIONS: for example, prime example, set an example",
                synonyms: "instance, sample, illustration, case, specimen",
                antonyms: "exception, anomaly",
                conjugation: "",
                pronounce: "IPA: /ɪɡˈzɑːmpəl/\nSAY: egg-ZAM-pul",
                wordFamily: "example, exemplary (adj.), exemplify (v.), exemplar (n.)",
                falseFriends: "No common false friend for this word.",
                etymology: "ORIGIN: from Latin exemplum “sample, model”.\nFREQUENCY: very common (A2).")
        }
    }
}

/// A row = the section card + a delete button that appears on hover, glued to its
/// right. The drag grip now lives INSIDE the card (see `actionGrip`).
private struct DragHandleRow<Content: View, Trailing: View>: View {
    @ViewBuilder var content: Content
    @ViewBuilder var trailing: Trailing
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 6) {
            content
            trailing                             // outside-right (delete on hover)
                .padding(.leading, 16)           // clear gap from the row's chevron
                .opacity(hovering ? 1 : 0)       // only when the mouse is over the row
                .animation(.easeInOut(duration: 0.12), value: hovering)
        }
        .onHover { hovering = $0 }
    }
}

// DELETED (2026-08-05): `OverlayScrollers`, puis `HiddenScrollers`, puis
// `AppDelegate.stripScrollers`. Trois générations du même hack, chacune plus
// agressive que la précédente, toutes chargées de cacher une barre de défilement en
// opérant des vues AppKit que SwiftUI possède. La dernière a fini par mettre à zéro
// le `contentInset` du haut de la barre latérale, qui s'est retrouvée collée sous la
// barre de titre jusqu'au redémarrage.
//
// La règle est désormais simple : on ne touche plus jamais à un NSScrollView.
// `.scrollIndicators(.hidden)` est le modificateur prévu pour ça, et il suffit.

/// Reorders the (in-memory) list live as a dragged section is hovered over a row,
/// then commits once on drop.
private struct ActionDropDelegate: DropDelegate {
    let item: CardAction
    @Binding var actions: [CardAction]
    @Binding var dragging: CardAction?
    let onCommit: () -> Void

    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }

    func dropEntered(info: DropInfo) {
        GramatixLog.log("drag", "dropEntered over \(item.task.rawValue) — dragging=\(dragging?.task.rawValue ?? "nil"), actions=\(actions.count)")
        guard let dragging, dragging.id != item.id,
              let from = actions.firstIndex(where: { $0.id == dragging.id }),
              let to = actions.firstIndex(where: { $0.id == item.id }) else {
            GramatixLog.log("drag", "dropEntered — no move (guard failed)")
            return
        }
        GramatixLog.log("drag", "move \(from) → \(to)")
        withAnimation(.easeInOut(duration: 0.14)) {
            actions.move(fromOffsets: IndexSet(integer: from),
                         toOffset: to > from ? to + 1 : to)
        }
    }

    func performDrop(info: DropInfo) -> Bool {
        GramatixLog.log("drag", "performDrop (row) — committing")
        onCommit()
        return true
    }
}

// MARK: - Advanced (debug log)

struct AdvancedSettingsView: View {
    // (pas d'@EnvironmentObject services : la vue n'en lisait rien, et cette
    //  dépendance d'observation re-rendait le journal à chaque changement de
    //  n'importe quel store du conteneur.)
    @ObservedObject private var store = LogStore.shared
    var body: some View {
        // Il ne reste que le journal : la boîte « données d'apprentissage » et ses
        // outils (consolider, auditer, régénérer, annuler) portaient tous sur le
        // cerveau, qui n'existe plus.
        // `.filling` : le journal a son propre ScrollView.
        SectionPage(fill: .filling,
                    // CETTE PHRASE PARLAIT À DES GENS QUI NE LISENT PLUS CETTE
                    // PAGE. Elle invitait à coller le journal dans un
                    // signalement, du temps où tout le monde voyait cet écran.
                    // Depuis le 29/12 il est réservé au compte d'admin, et
                    // personne d'autre ne peut joindre un journal.
                    subtitle: "What the app does, line by line. Only you can see this page, and no one else's log ever leaves their Mac.") {
            logBox
        }
    }

    // MARK: Debug log

    private var logBox: some View {
        let isLive = store.isLive
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Debug log").font(.headline)
                Text("\(store.displayLines.count) lines")
                    .rowHint()
                Spacer()

                // Live (since last Clear) · Today (everything) · saved days (5-day).
                Menu {
                    Button("Live") { store.select(.live) }
                    Button("Today") { store.select(.today) }
                    let days = store.pastDays()
                    if !days.isEmpty { Divider() }
                    ForEach(days, id: \.self) { day in
                        Button(day) { store.select(.day(day)) }
                    }
                } label: {
                    Label(viewLabel(store.view), systemImage: "calendar")
                }
                .menuStyle(.borderlessButton).fixedSize()

                Button("Copy all") { copyEverything() }
                    .help("Copies the whole log at once, ready to paste into a conversation")
                Button("Copy") { copyAll() }
                    .disabled(store.displayLines.isEmpty)
                Button("Clear") { store.clear() }
                    .disabled(!isLive || store.displayLines.isEmpty)
                    .help("Empties Live only — Today keeps everything")
            }

            Text(isLive
                 ? "Clear empties Live only — everything you clear stays in Today (and on disk, 5 days)."
                 : "Read-only view. Switch to Live to clear.")
                .font(.caption2).foregroundStyle(.secondary)

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(Array(store.displayLines.enumerated()), id: \.offset) { index, line in
                            Text(line)
                                .font(.system(.caption, design: .monospaced))
                                .foregroundStyle(lineColor(line))
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .id(index)
                        }
                        if store.displayLines.isEmpty {
                            Text("No logs to show. Use Gramatix (trigger a correction, generate a lesson) and they'll appear here.")
                                .rowHint()
                        }
                    }
                    .padding(8)
                }
                .onChange(of: store.displayLines.count) { _, _ in
                    if isLive, let last = store.displayLines.indices.last {
                        withAnimation { proxy.scrollTo(last, anchor: .bottom) }
                    }
                }
            }
            .background(Color(nsColor: .textBackgroundColor),
                        in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color(nsColor: .separatorColor)))
        }
        .padding(20)
    }

    private func viewLabel(_ view: LogView) -> String {
        switch view {
        case .live:        return "Live"
        case .today:       return "Today"
        case .day(let k):  return k
        }
    }

    /// Colour scheme: WARM = something to watch (warnings, errors); COOL = normal,
    /// positive activity. So a wall of orange no longer means "everything's wrong".
    private func lineColor(_ line: String) -> Color {
        // Warm — errors and warnings only.
        if line.contains("[error]") || line.contains("SELF-CHECK FAILED") { return .red }
        if line.contains("⚠️") { return .orange }
        // Cool — normal, positive activity worth scanning.
        // A finished operation (Consolidate / Audit / Regenerate) — green, so the
        // end of a long run is unmistakable at a glance.
        if line.contains("✅") { return .green }
        if line.contains("[learn]") { return .blue }
        if line.contains("[lesson]") { return .teal }
        if line.contains("[selfcheck]") { return .green }
        if line.contains("[usage]") { return .cyan }
        return .primary
    }

    private func copyAll() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(store.joined, forType: .string)
    }

    /// Rules + flashcards + the full log, in one clipboard. Diagnosing anything
    /// needs all three together: the rule says what was taught, the cards say what
    /// Copie le journal seul. La V2 n'a plus de règles ni de cartes à exporter :
    /// « tout copier » ne copiait rien d'autre que le cerveau.
    private func copyEverything() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString("═══ LOG ═══\n\n" + store.joined, forType: .string)
    }
}

#Preview {
    MainWindowView()
        .environmentObject(ServiceContainer())
}
