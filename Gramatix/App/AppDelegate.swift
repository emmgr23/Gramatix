//
//  AppDelegate.swift
//  Gramatix
//
//  Background lifecycle owner. Configures the app as a menu-bar accessory
//  (Dock icon optional — see applyDockAppearance), boots the service container,
//  owns the menu-bar status item
//  (left-click → open the window, right-click → the menu) and the main window.
//

import AppKit
import SwiftUI
import Combine

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {

    // The single dependency container shared across the app.
    let services = ServiceContainer()

    private var statusItem: NSStatusItem?
    private var mainWindowController: NSWindowController?
    private var appearanceCancellables = Set<AnyCancellable>()
    /// La lueur de l'icône quand une version attend. Nil le reste du temps :
    /// une tâche annulée ne dessine plus rien.
    private var glow: Task<Void, Never>?
    private var systemAppearanceToken: NSObjectProtocol?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Single instance: if another copy is already running, quit this one so
        // we never end up with two menu-bar icons.
        if hasAnotherInstanceRunning() {
            NSApp.terminate(nil)
            return
        }

        // Load any cached AI UI translations and point them at the current
        // interface language BEFORE the UI (and menu bar) resolves any string.
        // La traduction automatique de l'interface a disparu en V2 : elle était
        // désactivée par un interrupteur depuis des semaines, les six langues
        // livrées venant du catalogue de chaînes.

        // Dock presence & icon are user-configurable (default: menu-bar only).
        applyDockAppearance()
        observeDockAppearance()
        observeWindowGlass()
        setupStatusItem()
        services.start()

        // Silent, FREE upkeep on every launch: the deterministic consolidate (0 API
        // calls) re-classifies, de-fragments, strips any injected content, and purges
        // broken lessons — so the end user always opens to clean rules/cards WITHOUT
        // ever touching a maintenance tool. The AI passes (Audit/Regenerate) stay
        // opt-in for power users.

        // Existing installs (already have a connection set up) skip the wizard.
        if !UserDefaults.standard.bool(forKey: "onboardingCompleted"),
           !services.preferences.profiles.isEmpty {
            UserDefaults.standard.set(true, forKey: "onboardingCompleted")
        }
        // First launch (no connection yet): open the window so the wizard shows.
        if !UserDefaults.standard.bool(forKey: "onboardingCompleted") {
            openMainWindow()
        }

        // LIVRÉE BRANCHÉE (29/12, demande d'emm). Jusqu'ici une installation
        // neuve ne savait rien faire : il fallait d'abord aller se créer un
        // compte ailleurs, y fabriquer une clé, la coller. Le premier geste
        // demandé à quelqu'un qui vient d'installer une application de
        // correction était de quitter l'application.
        //
        // Quand le modèle d'Apple est disponible et qu'aucune connexion
        // n'existe, on la branche. La personne corrige sa première phrase sans
        // avoir rien configuré, et le tutoriel lui explique ensuite ce qu'une
        // clé ajoute.
        //
        // APRÈS le test du tutoriel, et c'est volontaire : ajoutée avant, elle
        // ferait croire à une installation déjà configurée, et le nouvel
        // arrivant ne verrait jamais le tutoriel.
        connectAppleIfNothingElse()

        // EN DÉVELOPPEMENT, LA FENÊTRE S'OUVRE SEULE. Gramatix est une
        // application de barre des menus : sa fenêtre n'existe qu'après un clic
        // sur l'icône. C'est juste pour l'usage, et pénible pour qui la
        // fabrique, qui veut voir sa page à chaque compilation et doit viser
        // une icône de 18 points à chaque fois. Rien de tout ça n'existe dans
        // la version publiée, où l'application doit rester discrète.
        #if DEBUG
        openMainWindow()
        #endif
    }

    /// Branche le modèle embarqué d'Apple si rien n'est connecté. Ne touche à
    /// rien dès qu'une connexion existe, même désactivée : un choix déjà fait
    /// ne se défait pas tout seul.
    private func connectAppleIfNothingElse() {
        guard services.preferences.profiles.isEmpty,
              AppleProvider.availability == .ready else { return }
        let profile = APIProfile(name: "Apple Intelligence", backend: .apple, model: "")
        services.preferences.upsertProfile(profile, apiKey: "")
        services.preferences.connect(profile)
        GramatixLog.info("première ouverture : Apple Intelligence branché tout seul")
    }

    // MARK: Dock presence & icon (user-configurable)

    /// Apply the current Dock preferences: activation policy (Dock icon on/off)
    /// and which icon variant to show. The menu-bar item is unaffected.
    private func applyDockAppearance() {
        let prefs = services.preferences
        NSApp.setActivationPolicy(prefs.showDockIcon ? .regular : .accessory)
        NSApp.applicationIconImage = dockIconImage(for: prefs.dockIconTheme)
    }

    /// The icon image for a theme. `auto` resolves against the live system
    /// appearance so the Dock icon matches light/dark exactly like a native app.
    private func dockIconImage(for theme: DockIconTheme) -> NSImage? {
        let wantsDark: Bool
        switch theme {
        case .light: wantsDark = false
        case .dark:  wantsDark = true
        case .auto:
            wantsDark = NSApp.effectiveAppearance
                .bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        }
        return NSImage(named: wantsDark ? "DockIconDark" : "DockIconLight")
    }

    /// Re-apply whenever the preference changes, and (for Automatic) whenever the
    /// system appearance flips between light and dark.
    private func observeDockAppearance() {
        let prefs = services.preferences
        prefs.$showDockIcon
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                MainActor.assumeIsolated { self?.applyDockAppearance() }
            }
            .store(in: &appearanceCancellables)
        prefs.$dockIconTheme
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                MainActor.assumeIsolated { self?.applyDockAppearance() }
            }
            .store(in: &appearanceCancellables)
        // System Light/Dark switch — the reliable, well-known signal for it.
        systemAppearanceToken = DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("AppleInterfaceThemeChangedNotification"),
            object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.services.preferences.dockIconTheme == .auto else { return }
                self.applyDockAppearance()
            }
        }
    }

    // MARK: Scrollbars
    //
    // (Supprimé le 2026-08-05.) Il y avait ici environ 120 lignes qui parcouraient
    // toute la hiérarchie de vues de la fenêtre à CHAQUE passage de boucle, depuis un
    // observateur `.beforeWaiting`, pour mettre `hasVerticalScroller = false` sur
    // chaque NSScrollView. Objectif : ne jamais voir une barre de défilement.
    //
    // Ces deux propriétés font recalculer les `contentInsets` par AppKit, et la barre
    // latérale restait collée en haut jusqu'au redémarrage. La barre latérale n'existe
    // plus, et le contenu traverse maintenant la barre de titre volontairement, avec
    // une bande du haut de hauteur fixe : il n'y a plus d'inset à casser.
    //
    // Un défaut cosmétique ne justifie pas d'opérer les vues que SwiftUI possède.
    // `.scrollIndicators(.hidden)` fait le même travail, dans le cadre prévu pour ça.

    // MARK: Liquid Glass window look (experimental, user-toggle)

    /// Configure the MAIN window for (or against) the translucent Liquid Glass
    /// look. This only flips window-level flags — the actual glass MATERIAL is a
    /// `LiquidGlassBackdrop` (NSViewRepresentable) inside the SwiftUI content, so
    /// there's no unsupported view surgery here. La barre de titre est effacée et
    /// le contenu la traverse : la fenêtre n'a plus qu'une seule teinte.
    private func applyWindowGlass() {
        guard let window = mainWindowController?.window else { return }

        // LE TOGGLE DOIT MARCHER DANS LES DEUX SENS. L'ancienne version
        // appliquait les drapeaux verre inconditionnellement : décocher le
        // réglage repassait le contenu SwiftUI en mode normal, mais laissait la
        // fenêtre non opaque, sans barre de titre, sans aucune branche de
        // restauration. Ici, verre coupé = fenêtre standard restaurée.
        guard services.preferences.liquidGlassWindow else {
            window.styleMask.remove(.fullSizeContentView)
            window.titlebarAppearsTransparent = false
            window.titleVisibility = .visible
            window.titlebarSeparatorStyle = .automatic
            window.isOpaque = true
            window.backgroundColor = .windowBackgroundColor
            window.isMovableByWindowBackground = false
            if let contentView = window.contentView {
                contentView.layer?.cornerRadius = 0
                contentView.layer?.masksToBounds = false
            }
            window.invalidateShadow()
            return
        }

        // LE CONTENU OCCUPE AUSSI LA BARRE DE TITRE, ET C'EST VOULU.
        //
        // Ce drapeau avait tout cassé tant que la fenêtre contenait une
        // `NavigationSplitView` et une barre d'outils : la première ligne de la
        // barre latérale passait sous le bouton rouge, et la hauteur de départ
        // changeait d'une section à l'autre.
        //
        // Ces deux pièces ont disparu. Il ne reste qu'une bande du haut de
        // hauteur FIXE, dont le milieu est vide : les trois pastilles s'y posent
        // sans rien recouvrir. Et c'est la seule façon d'obtenir ce qu'on veut
        // ici : une fenêtre d'une seule teinte, du haut jusqu'en bas, sans le
        // bandeau plus clair que macOS dessine à la place de la barre de titre.
        window.styleMask.insert(.fullSizeContentView)

        // La barre de titre ne dessine plus rien : ni fond, ni trait de
        // séparation, ni nom. Le nom de la section est déjà affiché au-dessus de
        // la pilule, l'écrire deux fois ferait doublon.
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.titlebarSeparatorStyle = .none

        // LA FENÊTRE NE PEINT PLUS SON PROPRE FOND. C'est SwiftUI qui le fait,
        // en une seule couche continue, et qui l'arrondit aux quatre coins. Si
        // la fenêtre gardait un fond opaque, il apparaîtrait en carré derrière
        // les angles arrondis.
        window.isOpaque = false
        window.backgroundColor = .clear

        // Déplaçable en attrapant n'importe quel point vide : la barre de titre
        // n'est plus une bande identifiable, il faut une autre prise.
        window.isMovableByWindowBackground = true

        // LES QUATRE COINS SONT ARRONDIS, PAS SEULEMENT CEUX DU HAUT.
        //
        // Le masque de macOS n'arrondit que ce que la fenêtre peint elle-même ;
        // comme elle ne peint plus rien, c'est la vue de contenu qui porte
        // l'arrondi. `continuous` et non `circular` : c'est la courbe d'Apple,
        // celle qui ne fait pas de cassure là où l'arc rejoint le bord droit.
        if let contentView = window.contentView {
            contentView.wantsLayer = true
            // 20, ET CE NOMBRE VIENT D'APPLE, PAS DE MON ŒIL.
            //
            // Le rayon des fenêtres a bougé trois fois de suite :
            //
            //     Sequoia          10
            //     macOS 26 Tahoe   26
            //     macOS 27         20
            //
            // Viser 20 aligne l'application sur la version qui sort à l'automne
            // 2026 plutôt que sur celle qui s'en va. Sur Tahoe, elle paraîtra
            // très légèrement moins ronde que ses voisines ; à la mise à jour,
            // elle sera juste, sans qu'on ait à y revenir.
            //
            // `NSConvolutionOverride1` est la clé par laquelle macOS laisse
            // forcer ce rayon. Si l'utilisateur l'a réglée, c'est SON choix qui
            // gagne : une fenêtre qui ignore le réglage global se remarque
            // immédiatement, et toujours en mal.
            let systemRadius = UserDefaults.standard.object(forKey: "NSConvolutionOverride1") as? Double
            contentView.layer?.cornerRadius = CGFloat(systemRadius ?? 20)
            contentView.layer?.cornerCurve = .continuous
            contentView.layer?.masksToBounds = true
        }

        window.invalidateShadow()
    }

    /// Re-apply live whenever the user flips the Liquid Glass window toggle.
    private func observeWindowGlass() {
        services.preferences.$liquidGlassWindow
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                MainActor.assumeIsolated { self?.applyWindowGlass() }
            }
            .store(in: &appearanceCancellables)
    }

    // MARK: Menu-bar status item

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            let image = NSImage(systemSymbolName: "pencil.line", accessibilityDescription: "Gramatix")
            image?.isTemplate = true
            button.image = image
            button.target = self
            button.action = #selector(statusItemClicked(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        statusItem = item

        // L'ICÔNE SUIT L'ÉTAT DE LA MISE À JOUR, SANS QUE PERSONNE L'EN
        // AVERTISSE. La recherche quotidienne tourne en arrière-plan et peut
        // trouver une version à n'importe quelle heure ; l'abonnement est ce
        // qui évite d'aller la redemander.
        AppUpdate.shared.$state
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.applyUpdateGlow() }
            .store(in: &appearanceCancellables)
        applyUpdateGlow()
    }

    /// Allume ou éteint la lueur de l'icône.
    private func applyUpdateGlow() {
        glow?.cancel()
        glow = nil
        guard let button = statusItem?.button else { return }
        guard AppUpdate.shared.isAvailable else {
            // Retour au crayon ordinaire, en gabarit : la barre le repeint
            // alors elle-même, clair ou sombre, comme toutes ses voisines.
            let image = NSImage(systemSymbolName: "pencil.line", accessibilityDescription: "Gramatix")
            image?.isTemplate = true
            button.image = image
            return
        }
        let dark = NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        // La tâche tient déjà le bouton le temps de la boucle, et elle est
        // annulée dès que l'état change : un `weak` de plus n'y protégerait
        // de rien et brouillerait la lecture.
        glow = Task { @MainActor in
            await UpdateGlow.run(dark: dark) { image in button.image = image }
        }
    }

    /// LE MENU AU CLIC GAUCHE (30/12, demande d'emm).
    ///
    /// Le clic gauche ouvrait la fenêtre et le clic droit le menu. C'est une
    /// convention répandue, mais elle cache tout ce qui n'est pas la fenêtre
    /// derrière un geste que beaucoup de gens ne font jamais sur une icône de
    /// barre des menus : la carte active, l'historique, la mise à jour.
    ///
    /// Les deux boutons ouvrent maintenant le même menu, dont la première
    /// entrée reste « Ouvrir Gramatix… ». Un clic de plus pour ouvrir la
    /// fenêtre, et tout le reste cesse d'être invisible.
    @objc private func statusItemClicked(_ sender: Any?) {
        showStatusMenu()
    }

    private func showStatusMenu() {
        guard let button = statusItem?.button else { return }
        let menu = buildMenu()
        menu.popUp(positioning: nil,
                   at: NSPoint(x: 0, y: button.bounds.height + 4),
                   in: button)
    }

    private func buildMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        // `NSMenuItem` ne passe ni par le catalogue de chaînes ni par SwiftUI :
        // sans `UIText`, ce menu restait en anglais quelle que soit la langue
        // choisie dans les réglages.
        let lang = services.preferences.appLanguage

        let open = NSMenuItem(title: UIText.t("Open Gramatix…", in: lang),
                              action: #selector(openFromMenu), keyEquivalent: ",")
        open.target = self
        menu.addItem(open)

        menu.addItem(.separator())

        let header = NSMenuItem(title: UIText.t("Active card", in: lang), action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)
        for card in services.preferences.cards {
            let item = NSMenuItem(title: card.name, action: #selector(selectCard(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = card.id
            item.state = (card.id == services.preferences.activeCardID) ? .on : .off
            menu.addItem(item)
        }

        menu.addItem(.separator())

        let count = services.history.entries.count
        if count > 0 {
            let history = NSMenuItem(title: "\(UIText.t("History", in: lang)) (\(count))…",
                                     action: #selector(openHistory), keyEquivalent: "")
            history.target = self
            menu.addItem(history)
        }

        // LA MISE À JOUR EST DANS CE MENU, ET PAS SEULEMENT DANS LES
        // RÉGLAGES (28/12). C'est l'icône de la barre qui pulse quand une
        // version attend : le geste naturel est d'y cliquer, et il doit mener
        // quelque part.
        let ready = AppUpdate.shared.isAvailable
        let title: String
        if case .ready(let release) = AppUpdate.shared.state {
            title = UIText.t("Update to Gramatix", in: lang) + " \(release.version)…"
        } else {
            title = UIText.t("Check for updates…", in: lang)
        }
        let update = NSMenuItem(title: title, action: #selector(updateFromMenu), keyEquivalent: "")
        update.target = self
        if ready {
            // La pastille du menu, pour que l'oeil tombe dessus sans lire.
            update.image = NSImage(systemSymbolName: "arrow.down.circle.fill", accessibilityDescription: nil)
        }
        menu.addItem(update)

        menu.addItem(.separator())

        let quit = NSMenuItem(title: UIText.t("Quit Gramatix", in: lang),
                              action: #selector(quitApp), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)

        if !services.permissions.isTrusted {
            menu.addItem(.separator())
            let warn = NSMenuItem(title: "⚠︎ " + UIText.t("Grant Accessibility…", in: lang),
                                  action: #selector(openAccessibility), keyEquivalent: "")
            warn.target = self
            menu.addItem(warn)
        }

        menu.addItem(.separator())
        let info = NSMenuItem(title: services.preferences.activeEngineDescription, action: nil, keyEquivalent: "")
        info.isEnabled = false
        menu.addItem(info)

        return menu
    }

    @objc private func openFromMenu() { openMainWindow() }

    /// UNE FENÊTRE, PAS UNE PAGE DE RÉGLAGES (corrigé le 29/12).
    ///
    /// Cette entrée ouvrait la fenêtre principale sur Général. Autrement dit
    /// elle demandait de retrouver, au milieu des cases à cocher, la chose
    /// qu'on venait justement de demander, dans une fenêtre qui recouvre le
    /// travail en cours. Une mise à jour est un moment, pas un réglage : elle
    /// a sa propre petite fenêtre flottante, comme dans Vigyl.
    @objc private func updateFromMenu() {
        if !AppUpdate.shared.isAvailable { AppUpdate.shared.checkNow() }
        UpdateWindow.shared.show()
    }
    @objc private func openHistory() { openMainWindow(tab: .history) }
    @objc private func quitApp() { NSApp.terminate(nil) }
    @objc private func openAccessibility() { services.permissions.openSystemSettings() }
    @objc private func selectCard(_ sender: NSMenuItem) {
        if let id = sender.representedObject as? UUID {
            services.preferences.activeCardID = id
        }
    }

    // MARK: Main window (AppKit-hosted SwiftUI)

    func openMainWindow(tab: SidebarItem? = nil) {
        if let tab { services.pendingSidebar = tab }
        if mainWindowController == nil {
            let hosting = NSHostingController(
                rootView: AnyView(MainWindowView().environmentObject(services)))
            // ROOT CAUSE of the un-enforceable minimum: by default the hosting
            // controller lets SwiftUI MANAGE the window's contentMinSize (from
            // the root view's own .frame minimums) — every layout pass silently
            // OVERWROTE the floor we set below. Turning its sizing options off
            // makes our AppKit contentMinSize the single authority.
            hosting.sizingOptions = []
            let window = NSWindow(contentViewController: hosting)
            // LA BARRE DE TITRE PORTE LE NOM DE L'APPLICATION, RIEN D'AUTRE.
            //
            // Le nom de la SECTION, lui, est affiché par le menu en pilule, juste
            // en dessous, et il change au survol. Mettre les deux dans la barre de
            // titre les ferait se contredire. Un titre fixe garantit surtout une
            // hauteur de barre constante : c'est ce qui immobilise les trois
            // pastilles, quelle que soit la section ouverte.
            // Le nom sert au Dock et au sélecteur de fenêtres ; il n'est pas
            // dessiné dans la fenêtre (`titleVisibility` passe à `.hidden` dans
            // `applyWindowGlass`).
            window.title = "Gramatix"
            window.styleMask = [.titled, .closable, .miniaturizable, .resizable,
                                .fullSizeContentView]
            // The opening size IS the minimum: the window can grow, never
            // shrink below what it shows on first launch (clamped to the screen).
            let visible = NSScreen.main?.visibleFrame
                ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
            // La barre latérale prenait 274 points ; sans elle, garder 1 500 de
            // large étirerait chaque page d'autant. 1 240 rend aux sections la
            // largeur qu'elles avaient, et à la fenêtre une silhouette plus juste.
            let defaultContent = NSSize(width: min(1240, visible.width - 24),
                                        height: min(1180, visible.height - 24))
            window.setContentSize(defaultContent)
            window.contentMinSize = defaultContent
            // Fully FIXED size (min == max on both axes): everything already fits at
            // the default size, so resizing only creates empty space. The window is
            // not resizable — cleaner and more professional.
            window.contentMaxSize = defaultContent
            // THE enforcement that cannot be bypassed: as the window's delegate,
            // windowWillResize(_:to:) below clamps every resize attempt itself —
            // no matter who resets contentMinSize behind our back.
            window.delegate = self
            window.isReleasedWhenClosed = false
            // AUCUNE BARRE D'OUTILS. Le menu de l'application est la pilule
            // centrée, dessinée dans le contenu. Une barre d'outils par-dessus
            // ajouterait une seconde rangée de commandes au même endroit, et sa
            // hauteur varierait avec son contenu : exactement le défaut qu'on
            // vient de supprimer.
            window.toolbar = nil
            window.center()
            // La fenêtre est de taille fixe (min == max) : seule la POSITION
            // est mémorisée par l'autosave.
            window.setFrameAutosaveName("GramatixMainWindow")
            mainWindowController = NSWindowController(window: window)
        }
        NSApp.activate(ignoringOtherApps: true)
        mainWindowController?.showWindow(nil)
        mainWindowController?.window?.makeKeyAndOrderFront(nil)
        // Apply the current Liquid Glass window preference (covers a freshly
        // created window and a re-opened existing one).
        applyWindowGlass()

        // A frame RESTORED from a previous session can be below the floor —
        // AppKit only enforces contentMinSize on user resizes, so lift it here.
        // The floor is re-asserted for the window's CURRENT screen too.
        if let window = mainWindowController?.window {
            let visible = window.screen?.visibleFrame ?? NSScreen.main?.visibleFrame
                ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
            let minContent = floorContentSize(for: window.screen)
            window.contentMinSize = minContent
            window.contentMaxSize = minContent
            let content = window.contentRect(forFrameRect: window.frame).size
            // The window is a fixed size — snap a restored frame back to it.
            if content.width != minContent.width || content.height != minContent.height {
                window.setContentSize(minContent)
                var frame = window.frame
                frame.origin.x = min(max(frame.origin.x, visible.minX),
                                     max(visible.minX, visible.maxX - frame.width))
                frame.origin.y = min(max(frame.origin.y, visible.minY),
                                     max(visible.minY, visible.maxY - frame.height))
                window.setFrame(frame, display: true, animate: false)
            }
        }

        // One-time migration: the window frame is autosaved, so installs from
        // before the taller default keep their old, too-short height (the Profile
        // chart gets clipped behind a scroll bar). Grow it ONCE to the new ideal,
        // then the user's own resizes rule again forever.
        let migrationKey = "mainWindowTallDefaultApplied"
        if !UserDefaults.standard.bool(forKey: migrationKey),
           let window = mainWindowController?.window {
            UserDefaults.standard.set(true, forKey: migrationKey)
            let visible = window.screen?.visibleFrame
                ?? NSScreen.main?.visibleFrame ?? .zero
            let target = min(1180, visible.height - 24)
            if visible.height > 0, window.frame.height < target {
                var frame = window.frame
                frame.origin.y -= (target - frame.height)   // keep the top edge
                frame.size.height = target
                if frame.minY < visible.minY { frame.origin.y = visible.minY }
                window.setFrame(frame, display: true, animate: false)
            }
        }
    }

    // MARK: Window floor (delegate-enforced — the authority on resizing)

    /// The minimum CONTENT size: the first-launch size (clamped to the screen).
    private func floorContentSize(for screen: NSScreen?) -> NSSize {
        let visible = screen?.visibleFrame ?? NSScreen.main?.visibleFrame
            ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        return NSSize(width: min(1240, visible.width - 24),
                      height: min(1180, visible.height - 24))
    }

    /// Every interactive resize goes through here — we clamp it OURSELVES, so
    /// the floor holds even if something resets contentMinSize behind our back.
    func windowWillResize(_ sender: NSWindow, to frameSize: NSSize) -> NSSize {
        guard sender === mainWindowController?.window else { return frameSize }
        let content = floorContentSize(for: sender.screen)
        // Fixed size on both axes — every resize attempt snaps back to it.
        return sender.frameRect(forContentRect: NSRect(origin: .zero, size: content)).size
    }

    // MARK: Dock icon click (toggle the main window)

    /// Clicking the Dock icon toggles the main window: show/focus it when it's
    /// hidden or behind, hide it when it's already the front window. (macOS only
    /// delivers this when the app is being reactivated, so a click while the
    /// window is already frontmost may be ignored by the system.)
    func applicationShouldHandleReopen(_ sender: NSApplication,
                                       hasVisibleWindows flag: Bool) -> Bool {
        let window = mainWindowController?.window
        let isFront = (window?.isVisible ?? false)
            && !(window?.isMiniaturized ?? false)
            && (window?.isKeyWindow ?? false)
            && NSApp.isActive
        if isFront {
            window?.orderOut(nil)          // already the front window → hide
        } else {
            openMainWindow()               // hidden / behind / closed → show & focus
        }
        return false
    }

    // MARK: Lifecycle

    private func hasAnotherInstanceRunning() -> Bool {
        guard let bundleID = Bundle.main.bundleIdentifier else { return false }
        let me = NSRunningApplication.current.processIdentifier
        return NSWorkspace.shared.runningApplications.contains {
            $0.bundleIdentifier == bundleID && $0.processIdentifier != me
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        services.stop()
    }
}
