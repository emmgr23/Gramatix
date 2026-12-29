//
//  ServiceContainer.swift
//  Gramatix
//
//  VERSION 2 : LA CORRECTION, ET RIEN D'AUTRE.
//
//  Ce conteneur est celui de Gramatix, amputé de tout ce qui servait à
//  apprendre : le cerveau (`LearningStore`), la fabrique de leçons
//  (`LessonGenerator`), les paquets de règles curées, la révision espacée et
//  leurs deux écrans. Ce qui reste est la chaîne qui a toujours marché :
//  déclencheur, capture du texte, panneau flottant, appel au modèle, historique.
//
//  Lightweight dependency-injection container. Owns the long-lived services
//  and wires the trigger → capture → panel → LLM flow together.
//

import AppKit
import Combine

@MainActor
final class ServiceContainer: ObservableObject {

    // MARK: Services
    let preferences = Preferences()
    let permissions = AccessibilityPermissionManager()
    let textCapture = TextCaptureService()
    let history = HistoryStore()
    let featureBoard = FeatureBoardStore.shared
    let reports = ReportStore.shared
    let memory = MemoryStore()
    let usage = UsageStore()
    let lookupStats = LookupStatsStore()
    /// Le carnet de notes des connexions : fiabilité, vitesse et incidents de
    /// qualité par API, pour que le Profil élise la meilleure avec des faits.
    let apiStats = ApiStatsStore()
    // [CONTROL BETA] Le menu circulaire (module isolé UI/Control/ — voir
    // ControlMenuStore pour la procédure de retrait complet).
    let controlMenu = ControlMenuStore()
    private var controlMenuController: ControlMenuController?
    /// Ce qui alimente le Profil : cartes, fautes, traductions, conversations,
    /// jour par jour et langue par langue.
    let progress = ProgressStore()
    let notices = ConnectionNoticeStore()
    let router: LLMRouter
    let panelController: FloatingPanelController

    /// Quand le geste a buté sur l'autorisation manquante pour la dernière
    /// fois. Sert à distinguer un premier essai d'une personne qui insiste.
    private var lastAccessibilityRefusal = Date.distantPast

    private let monitor = GlobalRightClickMonitor()
    private let hotKey = GlobalHotKeyMonitor()
    private var cancellables = Set<AnyCancellable>()

    /// A sidebar tab the menu bar asks the main window to open (e.g. History).
    @Published var pendingSidebar: SidebarItem?

    /// The interface language in effect at launch. Compared against the live
    /// `preferences.appLanguage` to know when a relaunch is needed to apply a
    /// newly chosen language (the String Catalog resolves at launch time).
    let launchAppLanguage: String

    init() {
        self.launchAppLanguage = preferences.appLanguage
        self.router = LLMRouter(preferences: preferences)
        self.panelController = FloatingPanelController()
        self.panelController.history = history
        self.panelController.progress = progress
        self.panelController.memory = memory
        self.panelController.usage = usage
        self.panelController.notices = notices
        self.panelController.apiStats = apiStats

        // Les statistiques fines du Profil (% sans faute, top des fautes,
        // mots vérifiés) sont nées après des semaines d'usage : au premier
        // lancement qui les connaît, elles se reconstruisent d'un coup depuis
        // l'Historique au lieu de partir de zéro. Une seule fois (drapeau).
        progress.backfillFromHistory(history.entries)

        // Keep the History cap in sync with the user's setting.
        history.maxEntries = preferences.historyLimit
        preferences.$historyLimit
            .removeDuplicates()
            .sink { [weak self] limit in self?.history.maxEntries = limit }
            .store(in: &cancellables)

        // Re-publish child changes so any view observing the container updates.
        // Delivered on the next main-queue tick (never synchronously): a child
        // mutation made *during* a SwiftUI view update (e.g. committing a
        // segmented Picker's selection) would otherwise re-broadcast mid-render
        // and trip "Publishing changes from within view updates is not allowed".
        preferences.objectWillChange
            .merge(with: permissions.objectWillChange)
            .merge(with: history.objectWillChange)
            .merge(with: featureBoard.objectWillChange)
            .merge(with: reports.objectWillChange)
            .merge(with: AppUpdate.shared.objectWillChange)
            .merge(with: memory.objectWillChange)
            .merge(with: usage.objectWillChange)
            .merge(with: lookupStats.objectWillChange)
            .merge(with: apiStats.objectWillChange)
            .merge(with: controlMenu.objectWillChange)   // [CONTROL BETA]
            .merge(with: progress.objectWillChange)
            .merge(with: notices.objectWillChange)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)

        // When Accessibility is granted, (re)apply the trigger settings so the
        // global triggers begin working without needing to relaunch the app.
        permissions.$isTrusted
            .removeDuplicates()
            .sink { [weak self] trusted in
                GramatixLog.trigger("accessibility \(trusted ? "granted" : "NOT granted")")
                self?.applyTriggerSettings()
            }
            .store(in: &cancellables)

        // Launch-time self-checks for the fragile string heuristics (DEBUG only).
        // Silent when sound; scream in the log if a case regresses.
        //
        // `ModelCapability` a été retiré le 2026-08-10. Il classait les modèles
        // par capacité pour décider combien de passes de vérification une LEÇON
        // méritait : la fonctionnalité n'existe plus, le routeur choisit par
        // ordre de priorité, et `of(_:)` n'était plus appelé que par son propre
        // auto-contrôle. Vingt-trois classifications à chaque lancement pour
        // répondre à une question que plus personne ne posait.
        SpellSafetyNet.runSelfCheckLoggingFailures()
    }

    // MARK: Lifecycle

    func start() {
        permissions.beginPolling()
        monitor.onLongRightClick = { [weak self] screenPoint, modifiers in
            self?.handleTrigger(at: screenPoint, modifiers: modifiers)
        }
        hotKey.onTrigger = { [weak self] in
            // The hotkey's own modifiers are part of the shortcut itself, so the
            // hotkey always opens the default card.
            self?.handleTrigger(at: NSEvent.mouseLocation)
        }
        applyTriggerSettings()

        // [CONTROL BETA] Armer le menu circulaire. Il ne montre rien tant que
        // son interrupteur est éteint dans l'onglet Control ; l'exécution
        // d'une action passe par le MÊME chemin que le déclencheur (capture
        // puis panneau), avec la seule section demandée.
        let controller = ControlMenuController(store: controlMenu,
                                               appLanguage: { [weak self] in self?.preferences.appLanguage ?? "English" })
        // LA CAPTURE EST BRANCHÉE SUR L'OUVERTURE DE L'ANNEAU, pas sur son
        // relâchement : voir `ControlMenuController.onCapture`. Elle se glisse
        // dans le temps que l'utilisateur passe à viser un bouton, donc elle ne
        // coûte plus rien — jusqu'à une seconde et demie gagnée quand
        // l'application de devant oblige à passer par ⌘C.
        controller.onCapture = { [weak self] in
            guard let self else { return nil }
            if NSWorkspace.shared.frontmostApplication?.bundleIdentifier == Bundle.main.bundleIdentifier {
                GramatixLog.trigger("[control] ignored — Gramatix is the frontmost app")
                ControlHUD.show(UIText.t("Select text in another app first.", in: self.preferences.appLanguage))
                return nil
            }
            let text = self.textCapture.captureSelectedText()
            if (text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                ControlHUD.show(UIText.t("No text selected.", in: self.preferences.appLanguage))
                return nil
            }
            return text
        }
        controller.onAction = { [weak self] action, text in
            self?.runControlAction(action, on: text)
        }
        controller.start()
        controlMenuController = controller

        // POURQUOI CE LOG EXISTE.
        //
        // Sans l'autorisation d'Accessibilité, `addGlobalMonitorForEvents` ne
        // reçoit AUCUN événement souris. L'application ne plante pas, ne se
        // plaint pas, n'écrit rien : le clic droit maintenu ne produit
        // simplement rien du tout, y compris dans le journal. C'est le silence
        // le plus trompeur de toute l'application, et il coûte cher à chaque
        // fois qu'on repart de zéro sur un nouveau bundle, qui hérite de zéro
        // autorisation. Cette ligne le dit tout de suite.
        if permissions.isTrusted {
            GramatixLog.trigger("monitors armed — right-click hold \(preferences.triggerHoldSeconds)s")
        } else {
            GramatixLog.trigger("MONITORS ARMED BUT DEAF — Accessibility permission missing, no mouse event will ever arrive")
            permissions.promptIfNeeded()
        }

        // UN SIGNALEMENT PART AVEC L'ÉTAT DE L'APPLICATION, PAS SEULEMENT
        // AVEC UNE PHRASE. Sans ça, chaque rapport coûtait trois
        // allers-retours pour apprendre quel moteur tournait et combien de
        // cartes existaient.
        ReportStore.environmentProvider = { [weak self] in
            guard let self else { return "" }
            return """
            Engine: \(self.preferences.activeEngineDescription)
            Cards: \(self.preferences.cards.count) configured
            Lookups: \(self.lookupStats.words(for: nil)) word(s), \(self.lookupStats.sentences(for: nil)) sentence(s)
            History: \(self.history.entries.count) entr(ies)
            """
        }

        // LE TABLEAU ET LES SIGNALEMENTS SE RELISENT AU LANCEMENT, MAIS PAS
        // POUR TOUT LE MONDE. Qui n'a jamais rien proposé ni rien signalé n'a
        // aucune réponse à voir : il ne paie donc aucune requête CloudKit, et
        // ne découvre les deux onglets qu'en les ouvrant. Emm, lui, voit ses
        // pastilles dès l'ouverture de la fenêtre.
        Task {
            await featureBoard.checkQuietly()
            await reports.checkQuietly()
        }

        // LA RECHERCHE DE MISE À JOUR NE TOURNE QUE DANS L'APP INSTALLÉE.
        // `start()` s'arrête de lui-même si Gramatix est lancée depuis Xcode
        // ou depuis le dossier des téléchargements : il n'y aurait rien à
        // remplacer, et proposer une mise à jour à quelqu'un qui vient de
        // compiler n'aurait aucun sens.
        AppUpdate.shared.start()
    }

    func stop() {
        monitor.stop()
        hotKey.stop()
    }

    /// Apply the current trigger preferences. Mouse (right-click hold) and the
    /// keyboard trigger run at the SAME time. Idempotent.
    func applyTriggerSettings() {
        monitor.stop()
        hotKey.stop()

        // Mouse: always the right-click hold.
        monitor.holdThreshold = preferences.triggerHoldSeconds
        monitor.start()

        // Keyboard: also active (its start() does nothing if no key is configured).
        hotKey.update(
            keyCode: preferences.hotKeyKeyCode,
            modifiers: NSEvent.ModifierFlags(rawValue: UInt(preferences.hotKeyModifiers)),
            isModifierOnly: preferences.hotKeyIsModifierOnly,
            holdThreshold: preferences.triggerHoldSeconds
        )
        hotKey.start()
    }

    // MARK: Trigger handling

    /// Called when the user holds the right mouse button past the threshold.
    private func handleTrigger(at screenPoint: NSPoint, modifiers: NSEvent.ModifierFlags = []) {
        // Never trigger on Gramatix's own windows (settings / the floating panel).
        // The panel is non-activating, so when text is selected in another app we
        // are not the active app — this guard only blocks self-triggering (which
        // would fire an empty Cmd+C capture and make macOS beep).
        //
        // LE TEST EST `frontmostApplication`, PAS `NSApp.isActive` : la vérité
        // SYSTÈME, immunisée contre un état d'activation interne périmé. Le
        // 8 août à 09:15, NSApp.isActive était resté coincé à vrai (effet de
        // bord du resignKey avalé pour le verre) et le déclencheur ignorait
        // TOUT, y compris les sélections faites dans d'autres apps.
        if NSWorkspace.shared.frontmostApplication?.bundleIdentifier == Bundle.main.bundleIdentifier {
            GramatixLog.trigger("ignored — Gramatix is the frontmost app")
            return
        }

        GramatixLog.trigger("triggered — backend=\(preferences.activeBackend.rawValue)")

        // SANS L'ACCESSIBILITÉ, LE GESTE ÉCHOUAIT EN SILENCE (29/12).
        //
        // Le maintien était bien détecté, le journal le montre quatre fois de
        // suite, et tout s'arrêtait ici. `promptIfNeeded` n'y pouvait rien :
        // macOS ne montre sa demande QU'UNE FOIS, et plus jamais ensuite. Donc
        // l'utilisateur sélectionne, maintient, et il ne se passe rien. Rien
        // ne distingue « il manque une autorisation » de « l'application est
        // cassée », et c'est le défaut le plus cher d'une fonction qui
        // n'ouvre aucune fenêtre quand elle réussit.
        //
        // La pastille existait déjà pour exactement ce problème, mais n'était
        // câblée que sur le raccourci clavier. Elle l'est maintenant ici.
        //
        // DIRE, PUIS AGIR. Au premier refus on explique et on laisse macOS
        // poser sa question. Si le geste est refait dans les quarante
        // secondes, c'est que la personne insiste et que la demande du système
        // n'est pas venue : on lui ouvre le bon panneau des Réglages. Ouvrir
        // les Réglages d'emblée serait brutal, ne rien faire la deuxième fois
        // serait un mur.
        guard permissions.isTrusted else {
            let insisting = Date().timeIntervalSince(lastAccessibilityRefusal) < 40
            lastAccessibilityRefusal = Date()
            if insisting {
                GramatixLog.trigger("no accessibility permission — opening System Settings")
                ControlHUD.show(UIText.t("Opening System Settings…", in: preferences.appLanguage),
                                kind: .warning, seconds: 2.4)
                permissions.openSystemSettings()
            } else {
                GramatixLog.trigger("no accessibility permission — prompting")
                ControlHUD.show(UIText.t("Gramatix needs Accessibility to read your selection.",
                                         in: preferences.appLanguage),
                                kind: .warning, seconds: 2.8)
                permissions.promptIfNeeded()
            }
            return
        }

        // CONVERSATION MODE: while a translation conversation is open, the trigger
        // does NOT open a new card — it feeds the selected text straight into the
        // conversation (a new incoming message, translated). Back/close restores
        // the normal behaviour. Complements the panel's own text field.
        if panelController.isConversationActive {
            let frontPid = NSWorkspace.shared.frontmostApplication?.processIdentifier
            if let text = textCapture.captureSelectedText(targetPid: frontPid)?
                .trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
                GramatixLog.trigger("conversation mode — feeding \(text.count) chars into the conversation")
                panelController.feedConversation(text)
            } else {
                GramatixLog.trigger("conversation mode — no selection captured")
            }
            return
        }

        guard let selected = textCapture.captureSelectedText(),
              !selected.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            GramatixLog.trigger("no text selection — not showing panel")
            return
        }
        // LE TEXTE CAPTURÉ EST JOURNALISÉ EN ENTIER, SANS AUCUNE TRONCATURE.
        // Demande explicite de l'utilisateur (2026-08-07) : c'est la seule
        // façon de vérifier ce que le modèle a VRAIMENT lu quand on conteste
        // sa correction — la version tronquée à 60 puis 200 caractères cachait
        // précisément la fin de phrase où vivait la faute discutée.
        // Contrepartie de confidentialité, assumée : le journal est persisté
        // en clair 5 jours, et ses 250 dernières lignes partent dans un
        // rapport de bug quand la case « Include my recent activity log »
        // reste cochée (le composeur le dit à l'envoi).
        GramatixLog.trigger("captured \(selected.count) chars: \"\(selected)\"")

        // Usage stat (independent of learning): count this lookup as a word or a
        // sentence, bucketed by detected language.
        let lookupLanguage = CombinedPromptBuilder.detectLanguageName(
            selected, priority: preferences.priorityLanguages)
        lookupStats.record(text: selected, language: lookupLanguage)

        // Per-card shortcut: trigger + held modifiers (⇧⌃⌥⌘) opens the card
        // bound to EXACTLY that combination; the bare trigger opens the default.
        var card: Card? = nil
        let held = UInt(modifiers.rawValue) & TriggerModifier.allCases.reduce(0) { $0 | $1.rawValue }
        if held != 0 {
            card = preferences.cards.first { $0.triggerModifiers == held }
            if let card {
                GramatixLog.trigger("modifier shortcut \(TriggerModifier.symbols(for: held)) → card \"\(card.name)\"")
            } else {
                GramatixLog.trigger("modifiers \(TriggerModifier.symbols(for: held)) held but no card bound — using the default card")
            }
        }

        panelController.present(
            selectedText: selected,
            at: screenPoint,
            router: router,
            preferences: preferences,
            onReplace: { [weak self] newText in
                self?.textCapture.replaceSelection(with: newText)
            },
            card: card
        )
    }

    // [CONTROL BETA] Exécute une action du menu circulaire, EN DIRECT.
    //
    // C'est la raison d'être de Contrôle (demande explicite du 2026-08-08) :
    // AUCUNE fenêtre. La sélection est capturée, le modèle est appelé pour la
    // seule section demandée (même construction de prompt et même bassin de
    // connexions que la carte, failover compris), et le résultat REMPLACE la
    // sélection sur place. La carte reste le mode « comprendre » ; Contrôle
    // est le mode « fais-le ». Revers assumé : rien ne passe par l'Historique
    // ni par la progression, puisqu'aucune carte n'existe.
    /// Le texte arrive DÉJÀ CAPTURÉ, saisi à l'ouverture de l'anneau. Les
    /// gardes qui vivaient ici — application au premier plan, sélection vide —
    /// ont migré dans `onCapture`, où elles s'exécutent avant que l'anneau ne
    /// s'ouvre plutôt qu'après que l'utilisateur a choisi.
    private func runControlAction(_ action: ControlAction, on selected: String) {
        GramatixLog.trigger("[control] \(action.id) — captured \(selected.count) chars: \"\(selected)\"")
        let lookupLanguage = CombinedPromptBuilder.detectLanguageName(
            selected, priority: preferences.priorityLanguages)
        lookupStats.record(text: selected, language: lookupLanguage)

        // LA DÉTECTION PEUT ÉCHOUER, et il faut alors répondre quelque chose.
        // `detectLanguageName` rend nil sous deux caractères, ou devant un texte
        // qui ne ressemble à rien de connu. Retomber sur l'anglais, comme le
        // fait le constructeur d'invite par défaut, serait le pire choix pour
        // quelqu'un qui travaille en français toute la journée : on prend donc
        // sa première langue prioritaire, puis la langue de l'interface.
        let textLanguage = lookupLanguage
            ?? preferences.priorityLanguages.first
            ?? preferences.appLanguage
        let widget = action.widget(textLanguage: textLanguage)
        // UNE INVITE COURTE, PARCE QUE LE GESTE DOIT DURER UNE SECONDE.
        //
        // On passait par `CombinedPromptBuilder`, qui construit l'appel d'une
        // CARTE : marqueurs de section, liste de contrôle finale, consignes de
        // cohérence entre sections. Contrôle ne demande jamais qu'une section,
        // donc rien de tout cela ne s'applique — et le journal du 9 août a
        // chiffré la note : 1012 tokens d'invite pour traduire vingt-sept
        // caractères, six secondes avant le premier mot. `ControlPrompt` dit la
        // même chose en un dixième, garde ce qui se voit (orthographe de la
        // langue cible, mémoire de l'utilisateur) et jette le reste.
        let prompt = ControlPrompt.build(
            action: action, text: selected, textLanguage: textLanguage,
            appLanguage: preferences.appLanguage,
            memory: memory.promptBlock(language: lookupLanguage, tasks: [widget.task]))
        let pool = router.activeProviders()
        guard !pool.isEmpty else {
            GramatixLog.trigger("[control] no connection configured — action aborted")
            ControlHUD.show(UIText.t("No connection configured.", in: preferences.appLanguage),
                            kind: .failure)
            return
        }

        Task { @MainActor [weak self] in
            guard let self else { return }
            for (i, entry) in pool.enumerated() {
                let profileID = entry.profile.id.uuidString
                let provider = self.router.provider(for: entry.profile,
                                                    failFast: i < pool.count - 1)
                let callStart = Date()
                do {
                    let full = try await provider.complete(
                        system: prompt.system, user: prompt.user,
                        onToken: { _ in }, onUsage: { _, _, _ in })
                    // PLUS DE MARQUEUR À RETROUVER : avec une seule section, la
                    // réponse EST le résultat. On perd du même coup l'échec le
                    // plus vexant du chemin précédent — une section déclarée
                    // manquante, et un appel entier repayé, parce que le modèle
                    // avait écrit « [translation : spanish] » au lieu de
                    // « [TRANSLATION:Spanish] ».
                    let output = ControlPrompt.clean(full)
                    let estTokens = max(1, (prompt.system.count + prompt.user.count + full.count + 3) / 4)
                    self.usage.record(profileID: profileID, estimatedTokens: estTokens)
                    guard !output.isEmpty else {
                        GramatixLog.trigger("[control] \(entry.profile.name) answered without the section — trying the next connection")
                        self.apiStats.record(profileID: profileID, event: .success(
                            firstWordSeconds: nil, totalSeconds: Date().timeIntervalSince(callStart),
                            malformedSections: 1, spellRepairs: 0, consistencyFixes: 0))
                        continue
                    }
                    self.apiStats.record(profileID: profileID, event: .success(
                        firstWordSeconds: nil, totalSeconds: Date().timeIntervalSince(callStart),
                        malformedSections: 0, spellRepairs: 0, consistencyFixes: 0))
                    // LE REMPLACEMENT, ET RIEN D'AUTRE. La sélection doit être
                    // restée en place dans l'app cible (l'appel prend quelques
                    // secondes) : c'est elle que le collage remplace.
                    self.textCapture.replaceSelection(with: Self.pastableText(output, widget: widget))
                    // LE PRESSE-PAPIERS EN PLUS, PAS À LA PLACE. Le bouton écrit
                    // par-dessus la sélection ; garder le résultat sous la main
                    // pour le coller ailleurs est un besoin distinct, et c'est
                    // pour ça que c'est un réglage par bouton et non un choix
                    // global. On écrit APRÈS le remplacement : `replaceSelection`
                    // peut passer par le presse-papiers pour coller, donc écrire
                    // avant reviendrait à se faire écraser sans bruit.
                    if action.copyToClipboard == true {
                        let board = NSPasteboard.general
                        board.clearContents()
                        board.setString(output, forType: .string)
                    }
                    GramatixLog.trigger("[control] \(action.id) done via \(entry.profile.name) — replaced in place (\(output.count) chars)\(action.copyToClipboard == true ? " + copied to clipboard" : ""): \"\(output)\"")
                    return
                } catch {
                    if error is CancellationError { return }
                    let msg = (error as? LLMError)?.errorDescription ?? error.localizedDescription
                    GramatixLog.trigger("[control] \(entry.profile.name) failed: \(msg)")
                    self.apiStats.record(profileID: profileID, event: .failure)
                    self.notices.record(connection: entry.profile.name, message: msg)
                }
            }
            GramatixLog.trigger("[control] all \(pool.count) connection(s) failed — nothing replaced")
            ControlHUD.show(UIText.t("Every connection failed.", in: self.preferences.appLanguage),
                            kind: .failure)
        }
    }

    // MARK: Reopen from History

    /// Re-shows a History entry as the live floating card, pre-filled with its
    /// CACHED results — no LLM call, no tokens. It behaves like a fresh card: the
    /// conversation, copy, and "replace / send" actions all work against whatever
    /// text you select in another app after reopening it.
    func reopenHistoryCard(_ entry: HistoryEntry, refresh: Bool = false, refreshSection: Int? = nil) {
        var widgets: [WidgetSpec] = []
        var outputs: [UUID: String] = [:]
        for section in entry.sections {
            let task = section.task ?? Self.task(fromTitle: section.title)
            var widget = WidgetSpec(task: task, language: section.language, colorHex: section.colorHex)
            if task == .custom { widget.customName = section.title }
            widgets.append(widget)
            outputs[widget.id] = section.content
        }
        guard !widgets.isEmpty else { return }

        // Centre the panel on the screen that holds the mouse (or the main one).
        let mouse = NSEvent.mouseLocation
        let screen = (NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main)?.visibleFrame ?? .zero
        let center = NSPoint(x: screen.midX, y: screen.midY)

        panelController.present(
            selectedText: entry.sourceText,
            at: center,
            router: router,
            preferences: preferences,
            onReplace: { [weak self] newText in
                // The reopened card never captured a selection, so aim the paste at
                // whatever app is frontmost right now (where the user just selected
                // text), then write into it — exactly like a live card.
                self?.textCapture.prepareExternalReplaceTarget()
                self?.textCapture.replaceSelection(with: newText)
            },
            widgetsOverride: widgets,
            seededOutputs: outputs,
            seededConversations: entry.conversations ?? [:]
        )

        // "Refresh" from History: the saved card is on screen, now ask the model
        // again — for one section, or for the whole card — instead of replaying
        // what was stored. The section index matches `entry.sections`, which is the
        // order the widgets were rebuilt in just above.
        if let refreshSection {
            panelController.refreshShownCard(sectionIndex: refreshSection)
        } else if refresh {
            panelController.refreshShownCard()
        }
    }

    /// [CONTROL BETA] CE QU'ON COLLE N'EST PAS TOUJOURS CE QUE LE MODÈLE REND.
    ///
    /// La conjugaison répond par un tableau étiqueté : une ligne « TENSE: … »
    /// puis les formes. C'est exactement ce qu'il faut pour la carte, et
    /// exactement ce qu'il ne faut pas coller dans un document — on se
    /// retrouverait avec le mot « TENSE » au milieu de sa phrase.
    ///
    /// ON COMPTE LES SECTIONS RENDUES, PAS LES TEMPS DEMANDÉS, et c'est la
    /// deuxième fois que ce détail se venge. Le premier jet interrogeait
    /// l'action, qui ignore la langue du texte ; le deuxième interrogeait le
    /// widget, exact mais insuffisant. Le journal du 9 août montre pourquoi :
    /// deux temps étaient demandés, le modèle n'en a rendu qu'un, et
    /// l'étiquette est restée collée alors qu'elle ne distinguait plus rien.
    /// Un modèle qui omet une section demandée n'est pas un cas d'école, c'est
    /// l'ordinaire — la seule vérité disponible est donc ce qu'il a écrit.
    ///
    /// Une seule section : on retire l'étiquette, elle est redondante avec le
    /// choix que l'utilisateur vient de faire. Plusieurs : on la garde, elle
    /// est la seule chose qui sépare les lignes entre elles.
    private static func pastableText(_ output: String, widget: WidgetSpec) -> String {
        guard widget.task == .conjugate else { return output }
        let lines = output.split(separator: "\n", omittingEmptySubsequences: false)
        let labels = lines.filter {
            $0.trimmingCharacters(in: .whitespaces).uppercased().hasPrefix("TENSE:")
        }
        guard labels.count == 1 else { return output }
        let cleaned = lines
            .filter { !$0.trimmingCharacters(in: .whitespaces).uppercased().hasPrefix("TENSE:") }
            .joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? output : cleaned
    }

    /// Best-effort task for legacy History entries saved before the task was stored.
    private static func task(fromTitle title: String) -> LLMTask {
        if title.hasPrefix("Grammar")     { return .rules }
        if title.hasPrefix("Rephrasing")  { return .rephrase }
        if title.hasPrefix("Conjugation") { return .conjugate }
        if title.hasPrefix("Translation") { return .translate }
        if title.hasPrefix("Synonyms")    { return .synonyms }
        if title.hasPrefix("Antonyms")    { return .antonyms }
        return .correct
    }
}
