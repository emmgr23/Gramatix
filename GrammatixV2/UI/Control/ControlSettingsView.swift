//
//  ControlSettingsView.swift
//  GrammatixV2
//
//  [CONTROL BETA] — L'ONGLET CONTROL.
//
//  Tout se règle ici, et tout se VOIT ici : l'aperçu est la vraie vue radiale
//  (le même code que l'overlay), redessinée en direct — changer le nombre de
//  boutons les ajoute sous les yeux, cliquer un emplacement le sélectionne et
//  l'inspecteur de gauche prend sa forme. Aucune surprise entre l'aperçu et le
//  menu réel.
//
//  DEUX COLONNES, ET C'EST LE SUJET DE LA PAGE (2026-08-08).
//
//  L'anneau est rond, la page est large : le composer au centre laissait deux
//  déserts sur les côtés pendant que le choix d'action se faisait dans une
//  feuille modale qui recouvrait justement ce qu'on essayait de régler. On a
//  donc arrêté de superposer et commencé à juxtaposer.
//
//    · À GAUCHE, L'INSPECTEUR du bouton sélectionné : ses onglets (Langues,
//      Actions, Personnalisé), sa recherche, puis les réglages propres à
//      l'action retenue — pour l'action personnalisée, exactement le nom et
//      l'instruction de l'éditeur des cartes.
//    · À DROITE, L'ANNEAU, à taille fixe, le bouton sélectionné cerclé d'accent.
//
//  Le lien entre les deux colonnes doit rester visible en permanence : on
//  sélectionne à droite, on règle à gauche, et l'anneau se redessine pendant
//  qu'on tape. C'est la raison d'être de la modale supprimée.
//

import SwiftUI
import AppKit

struct ControlSettingsView: View {
    @EnvironmentObject var services: ServiceContainer

    private var app: String { services.preferences.appLanguage }
    private var store: ControlMenuStore { services.controlMenu }

    /// L'emplacement dont l'inspecteur montre les réglages. Un entier, jamais
    /// nil : une colonne de 550 points vide au chargement serait une page qui
    /// ne dit pas quoi faire. Le premier bouton est sélectionné d'office.
    @State private var selectedSlot: Int = 0
    @State private var group: ControlActionGroup = .languages
    @State private var search: String = ""
    /// La règle de conjugaison dont la grille de temps est ouverte. La règle de
    /// repli n'a pas de `ConjugationSpec`, donc pas d'identifiant naturel : on
    /// lui en réserve un, plutôt que d'ajouter un second état booléen qui
    /// pourrait se retrouver vrai en même temps que celui-ci.
    @State private var tenseEditing: UUID?
    private static let defaultRuleID = UUID()

    /// LA PAGE SE MESURE POUR REMPLIR LA FENÊTRE (2026-08-08).
    ///
    /// Tout était calé sur des hauteurs fixes, donc la page s'arrêtait où le
    /// calcul s'arrêtait — en laissant, sur une grande fenêtre, deux cents
    /// points de vide sous le dernier cadre pendant que la liste des langues
    /// s'étranglait plus haut.
    ///
    /// UNE SEULE MESURE, ET ELLE NE PEUT PAS BOUCLER. C'est la hauteur du
    /// `ScrollView` de `SectionPage`, qui reçoit celle de la fenêtre quoi que
    /// contienne son contenu. Tout le reste de l'équation est composé de
    /// hauteurs que ce fichier IMPOSE — la barre du haut et la rangée de
    /// curseurs sont cadrées, pas mesurées. Mesurer un bloc dont la taille
    /// dépend, même de loin, du résultat du calcul aurait créé exactement le
    /// genre de boucle qui fait osciller une mise en page sans jamais lever
    /// d'erreur.
    @State private var pageHeight: CGFloat = 0

    /// LA LARGEUR DE L'INSPECTEUR, ET ELLE EST CALCULÉE, PAS CHOISIE AU JUGÉ.
    ///
    /// La fenêtre principale impose `minWidth: 1100` et `SectionPage` plafonne
    /// la colonne de lecture à 1040 avec 28 points de marge de chaque côté :
    /// le contenu fait donc AU PLUS 984 points, et au moins autant. Retirer
    /// 330 pour l'inspecteur et 16 d'écart laisse 638 points à la toile, plus
    /// que les 552 de sa hauteur fixe — donc `min(largeur, hauteur)` retombe
    /// toujours sur la hauteur, et les boutons ne rapetissent JAMAIS à cause de
    /// la colonne de gauche, quelle que soit la taille de la fenêtre. Élargir
    /// l'inspecteur au-delà de 400 casserait cette garantie.
    private static let inspectorWidth: CGFloat = 330

    /// La hauteur commune aux deux colonnes. Fixe, calculée pour le pire cas —
    /// voir `ControlMenuLayout.previewSide`.
    private var canvasHeight: CGFloat {
        ControlMenuLayout.previewSide(
            maxCount: ControlMenuStore.maxButtons,
            maxButtonSize: ControlMenuStore.baseButtonSize
                * ControlMenuStore.scaleRange.upperBound)
    }

    var body: some View {
        SectionPage {
            topBar
            workbench
        }
        // Le `ScrollView` de `SectionPage` occupe la fenêtre : sa hauteur EST
        // la hauteur disponible, indépendamment de ce qu'on met dedans.
        .onGeometryChange(for: CGFloat.self) { $0.size.height }
            action: { pageHeight = $0 }
    }

    // MARK: - La barre du haut

    /// LE TITRE ET SON INTERRUPTEUR À GAUCHE, LES RÉGLAGES CONTRE LE BORD DROIT.
    ///
    /// Ces deux réglages étaient enfermés dans un cadre pleine largeur, avec
    /// leurs intitulés collés au bord gauche et leurs contrôles rejetés au bord
    /// droit — un désert au milieu, et un segmenté trop large pour la place
    /// qu'on lui avait allouée, qui finissait par recouvrir son propre intitulé.
    ///
    /// Le cadre a disparu : deux réglages ne font pas un groupe qui mérite une
    /// boîte. Ils s'alignent sur le BORD DROIT, celui de la toile, ce qui donne
    /// à la page une seule ligne de fuite verticale au lieu de deux.
    private var topBar: some View {
        VStack(spacing: Self.topBarSpacing) {
            HStack(spacing: 12) {
                // `SectionHeading` s'étire par construction : sans `fixedSize`,
                // il mangerait toute la rangée et pousserait l'interrupteur au
                // bord droit, là où on attend le raccourci.
                SectionHeading(UIText.t("Control menu", in: app))
                    .fixedSize()
                Toggle("", isOn: binding(\.enabled))
                    .toggleStyle(.switch)
                    .labelsHidden()
                Spacer(minLength: 24)
                inlineSetting(UIText.t("Shortcut", in: app)) {
                    ControlShortcutRecorder(
                        app: app,
                        modifiersRaw: binding(\.modifiersRaw),
                        keyCode: binding(\.keyCode))
                }
            }
            .frame(height: Self.topBarRowHeight)
            HStack(spacing: 0) {
                Spacer(minLength: 0)
                inlineSetting(UIText.t("Behaviour", in: app)) {
                    Picker("", selection: binding(\.toggleMode)) {
                        Text(UIText.t("Hold to show, release to pick", in: app)).tag(false)
                        Text(UIText.t("Press to show, press again to hide", in: app)).tag(true)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    // AUCUNE LARGEUR IMPOSÉE. Une largeur fixe plus courte que
                    // le texte des segments ne rétrécit pas le contrôle : elle
                    // le laisse déborder par la gauche, sur son intitulé. On
                    // laisse donc le segmenté prendre sa taille, et c'est
                    // l'alignement à droite qui tient la mise en page.
                    .fixedSize()
                }
            }
            .frame(height: Self.topBarRowHeight)
        }
    }

    /// Un intitulé et son contrôle, côte à côte, indissociables.
    private func inlineSetting<Control: View>(_ title: String,
                                              @ViewBuilder control: () -> Control) -> some View {
        HStack(spacing: 10) {
            Text(title)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            control()
        }
    }

    // MARK: - L'établi : la liste à gauche, la toile et les réglages à droite

    /// TROIS CADRES, ET CHACUN NE FAIT QU'UNE CHOSE.
    ///
    /// La liste a d'abord hébergé les réglages de l'action retenue, dépliés
    /// sous leur ligne. C'était mieux qu'un volet permanent, mais ça restait un
    /// compromis : une liste qui s'ouvre en son milieu perd sa régularité, et
    /// les champs de saisie y étaient à l'étroit dans trois cent trente points
    /// de large alors que la page en offre presque mille.
    ///
    /// La liste est donc redevenue une liste, définitivement, et les réglages
    /// ont leur propre cadre sous la toile — plus large, donc lisible, et assez
    /// loin de la liste pour qu'on n'ait plus jamais à se demander si ce qu'on
    /// lit appartient au catalogue ou au bouton.
    private var workbench: some View {
        // ALIGNEMENT PAR LE BAS, ET C'EST VOLONTAIRE. La colonne de droite
        // porte une rangée de curseurs au-dessus de la toile ; aligner par le
        // haut collerait la liste aux curseurs. Par le bas, la liste et la
        // colonne se terminent ensemble, donc la liste commence exactement sous
        // les curseurs — sans avoir à recopier leur hauteur nulle part.
        HStack(alignment: .bottom, spacing: 16) {
            inspector
            VStack(alignment: .leading, spacing: Self.columnSpacing) {
                sliders
                canvas
                settingsFrame
            }
        }
    }

    /// L'écart vertical entre les blocs de la colonne de droite. Nommé, parce
    /// que le calcul de hauteur ci-dessous doit s'appuyer sur la MÊME valeur que
    /// la mise en page — deux nombres identiques écrits à deux endroits finissent
    /// toujours par diverger.
    private static let columnSpacing: CGFloat = 10

    /// LES DEUX BLOCS DU HAUT SONT CADRÉS, DONC CONNUS. Ces hauteurs ne
    /// décrivent pas ce que SwiftUI a décidé : elles le lui imposent, juste en
    /// dessous, et c'est ce qui rend le calcul de `settingsHeight` exact sans
    /// rien mesurer d'autre que la fenêtre.
    private static let topBarRowHeight: CGFloat = 28
    private static let topBarSpacing: CGFloat = 10
    private static var topBarHeight: CGFloat { topBarRowHeight * 2 + topBarSpacing }
    private static let slidersHeight: CGFloat = 38

    /// Le cadre de réglages ne descend jamais sous cette hauteur, même dans une
    /// fenêtre écrasée : en dessous, l'instruction n'a plus de quoi s'écrire.
    private static let minSettingsHeight: CGFloat = 196

    /// LE CADRE DE RÉGLAGES MANGE TOUT LE VIDE DU BAS.
    ///
    /// Sa hauteur est ce qui reste de la fenêtre une fois retiré ce qui le
    /// précède : les marges de `SectionPage`, la barre du haut, les curseurs et
    /// la toile. Toutes ces valeurs sont soit mesurées, soit des constantes
    /// qu'on possède — aucune n'est estimée à l'œil, et aucune ne dépend du
    /// résultat.
    private var settingsHeight: CGFloat {
        let chrome = SectionPage<EmptyView>.topInset
            + Self.topBarHeight
            + SectionPage<EmptyView>.blockSpacing
            + Self.slidersHeight
            + Self.columnSpacing
            + canvasHeight
            + Self.columnSpacing
            + SectionPage<EmptyView>.bottomInset
        return max(Self.minSettingsHeight, pageHeight - chrome)
    }

    /// LA LISTE FAIT LA HAUTEUR DE TOUTE LA COLONNE DE DROITE. C'est ce qui la
    /// mène jusqu'en bas de la fenêtre, et ce qui fait que les deux colonnes
    /// commencent et se terminent exactement à la même ligne.
    private var inspectorHeight: CGFloat {
        canvasHeight + Self.columnSpacing + settingsHeight
    }

    /// LES QUATRE CURSEURS D'APPARENCE, appliqués en direct à l'aperçu ET au
    /// menu réel : écartement, taille, puis le verre (teinte sombre → claire,
    /// et opacité), bornés par le store.
    private var sliders: some View {
        HStack(alignment: .top, spacing: 18) {
            styleSlider(UIText.t("Spacing", in: app),
                        binding(\.ringSpread), ControlMenuStore.spreadRange)
            styleSlider(UIText.t("Button size", in: app),
                        binding(\.buttonScale), ControlMenuStore.scaleRange)
            styleSlider(UIText.t("Glass shade", in: app),
                        binding(\.glassShade), ControlMenuStore.shadeRange)
            styleSlider(UIText.t("Glass opacity", in: app),
                        binding(\.glassOpacity), ControlMenuStore.opacityRange)
        }
        .frame(height: Self.slidersHeight, alignment: .top)
    }

    /// Un petit curseur étiqueté, borné par sa plage. Les quatre se partagent
    /// la largeur de la toile à parts égales : c'est ce partage qui les fait
    /// lire comme une rangée, et non comme quatre contrôles posés côte à côte.
    private func styleSlider(_ title: String, _ value: Binding<Double>,
                             _ range: ClosedRange<Double>) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
            Slider(value: value, in: range)
                .controlSize(.small)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - La toile

    private var canvas: some View {
        ControlMenuView(
            slots: store.slots,
            appLanguage: app,
            style: store.style,
            isPreview: true,
            selectedIndex: slot,
            onSlotTap: { index in select(index) }
        )
        // LA TOILE NE BOUGE PAS. Sa hauteur est calculée une fois pour le pire
        // cas (le maximum de boutons à la taille maximale), donc ni le curseur
        // de taille ni le nombre de boutons ne la font respirer : seuls les
        // boutons changent à l'intérieur. Voir `previewSide` pour le
        // raisonnement complet.
        .frame(height: canvasHeight)
        .frame(maxWidth: CGFloat.infinity)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color(nsColor: .underPageBackgroundColor).opacity(0.6))
        )
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
            .strokeBorder(.quaternary, lineWidth: 0.5))
        .overlay(alignment: .topTrailing) {
            buttonCounter.padding(14)
        }
    }

    /// LE COMPTEUR DE BOUTONS VIT SUR LA TOILE, SANS INTITULÉ.
    ///
    /// Il occupait une ligne de réglages qui disait « Boutons sur l'anneau »
    /// pendant qu'un anneau de boutons se dessinait juste en dessous. Deux
    /// chevrons et un chiffre posés dans l'angle de cette toile disent la même
    /// chose sans un mot, et le geste tombe là où le résultat se voit : on
    /// pousse à droite, un bouton apparaît sous le doigt.
    ///
    /// L'angle n'est pas choisi au hasard. Les boutons vivent sur un cercle
    /// inscrit dans la toile ; les quatre coins sont, par construction
    /// géométrique, les seules zones qu'aucun bouton ne peut atteindre, quel
    /// que soit leur nombre ou leur taille.
    private var buttonCounter: some View {
        stepperPill(value: store.settings.buttonCount,
                    range: 1...ControlMenuStore.maxButtons) { setButtonCount($0) }
    }

    /// UN SEUL COMPTEUR POUR TOUTE LA PAGE. Celui de l'anneau et celui du
    /// nombre de synonymes font le même geste et doivent donc avoir la même
    /// forme : deux chevrons encadrant un chiffre, dans une pastille. Les
    /// bornes sont tenues ici, une fois, plutôt que redites à chaque appel.
    private func stepperPill(value: Int, range: ClosedRange<Int>,
                             set: @escaping (Int) -> Void) -> some View {
        HStack(spacing: 4) {
            counterChevron("chevron.left", enabled: value > range.lowerBound) {
                set(max(range.lowerBound, value - 1))
            }
            Text("\(value)")
                .font(.system(size: 13, weight: .semibold))
                .monospacedDigit()
                .frame(width: 18)
            counterChevron("chevron.right", enabled: value < range.upperBound) {
                set(min(range.upperBound, value + 1))
            }
        }
        .padding(.horizontal, 6).padding(.vertical, 5)
        .background(Capsule().fill(Color.primary.opacity(0.07)))
        .overlay(Capsule().strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.5))
    }

    private func counterChevron(_ symbol: String, enabled: Bool,
                                _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .semibold))
                .frame(width: 20, height: 18)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(enabled ? .secondary : .tertiary)
        .disabled(!enabled)
    }

    /// Les bornes sont tenues ICI, pas par la vue : un compteur qui laisserait
    /// descendre à zéro rendrait `slots` vide et la sélection sans objet.
    private func setButtonCount(_ value: Int) {
        services.controlMenu.settings.buttonCount =
            min(max(value, 1), ControlMenuStore.maxButtons)
    }

    // MARK: - L'inspecteur du bouton sélectionné

    /// L'emplacement effectivement réglé. Baisser le nombre de boutons peut
    /// laisser la sélection hors du tableau : on la ramène ici plutôt que de
    /// laisser chaque lecture se protéger dans son coin.
    private var slot: Int {
        min(max(selectedSlot, 0), max(0, store.slots.count - 1))
    }

    private var currentAction: ControlAction? {
        let slots = store.slots
        return slots.indices.contains(slot) ? slots[slot] : nil
    }

    private var inspector: some View {
        VStack(alignment: .leading, spacing: 0) {
            inspectorHeader
            Divider()
            actionChooser
        }
        .frame(width: Self.inspectorWidth, height: inspectorHeight, alignment: .top)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color(nsColor: .underPageBackgroundColor).opacity(0.6))
        )
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
            .strokeBorder(.quaternary, lineWidth: 0.5))
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        // À l'ouverture, l'onglet doit déjà être celui du bouton sélectionné,
        // sinon la première chose qu'on voit est une liste de langues sans
        // coche alors que le bouton porte une action.
        .onAppear { select(slot) }
    }

    private var inspectorHeader: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text("\(UIText.t("Button", in: app)) \(slot + 1)")
                    .font(.system(size: 13, weight: .semibold))
                Text(currentAction.map { $0.title(in: app) }
                     ?? UIText.t("Empty slot", in: app))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            if currentAction != nil {
                Button(UIText.t("Clear", in: app)) { assign(nil) }
                    .buttonStyle(.plain)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
    }

    /// TOUTE ACTION POSÉE SUR UN BOUTON A AU MOINS UN RÉGLAGE : la copie
    /// automatique dans le presse-papiers, qui vaut pour les quatre-vingts
    /// langues comme pour les quinze tâches. Seul un emplacement VIDE n'a rien
    /// à régler, et c'est le seul cas où le cadre du bas se montre nu.

    /// LES ONGLETS, LA RECHERCHE ET LA LISTE. RIEN D'AUTRE, JAMAIS.
    ///
    /// Aucune ligne ne se déplie, aucune ne se comporte autrement que ses
    /// voisines : une liste dont certaines lignes cachent un second état se
    /// parcourt deux fois moins vite, parce qu'il faut lire pour savoir ce que
    /// chacune fera. Ce qui se règle vit désormais sous la toile.
    private var actionChooser: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("", selection: $group) {
                ForEach(ControlActionGroup.allCases) { g in
                    Text(UIText.t(g.title, in: app)).tag(g)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .onChange(of: group) { _, _ in search = "" }

            searchField

            ScrollView {
                VStack(spacing: 2) {
                    ForEach(entries) { entry in
                        catalogRow(entry)
                    }
                    if entries.isEmpty {
                        Text(UIText.t("Nothing matches that search.", in: app))
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.top, 8)
                    }
                }
                .padding(.bottom, 6)
            }
            // L'ASCENSEUR EST MASQUÉ, PAS LE DÉFILEMENT. macOS le fait
            // apparaître au survol quand il y a de quoi défiler ; le laisser en
            // permanence sur une liste qui occupe déjà toute la hauteur, c'est
            // une barre grise et quelques points de largeur pris aux noms de
            // langues pour dire ce que la molette apprend en un geste.
            .scrollIndicators(.hidden)
            .frame(maxHeight: CGFloat.infinity)

            // POURQUOI LA LISTE EST COURTE, DIT AVANT QU'ON SE LE DEMANDE.
            // L'app compte quinze tâches et l'onglet n'en montre que cinq :
            // sans un mot, on croit à un oubli et on cherche « Définition »
            // pendant une minute.
            if group == .actions {
                Text(UIText.t("Control replaces the selected text. The actions that explain it live on the cards.", in: app))
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(maxHeight: CGFloat.infinity)
    }

    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            TextField(UIText.t(group.searchPlaceholder, in: app), text: $search)
                .textFieldStyle(.plain)
                .font(.system(size: 12))
            if !search.isEmpty {
                Button {
                    search = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 8).padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
            .fill(Color.primary.opacity(0.06)))
    }

    private var entries: [ControlAction] {
        store.catalogEntries(group: group, search: search,
                             priorityLanguages: services.preferences.priorityLanguages,
                             app: app)
    }

    private func catalogRow(_ entry: ControlAction) -> some View {
        let isSelected = currentAction?.matchesCatalogEntry(entry) ?? false
        return Button {
            pick(entry)
        } label: {
            HStack(spacing: 10) {
                if let language = entry.flagLanguage {
                    LanguageFlags.view(for: language, size: 15)
                        .frame(width: 22)
                } else {
                    // LA COULEUR DE LA TÂCHE, LA MÊME QUE SUR UNE CARTE. Elle
                    // ne signale pas la sélection — la coche s'en charge — elle
                    // signale l'IDENTITÉ de l'action, et c'est ce qui permet de
                    // la retrouver d'un coup d'œil ici comme dans l'anneau.
                    Image(systemName: entry.systemImage)
                        .font(.system(size: 13, weight: .medium))
                        .symbolRenderingMode(.monochrome)
                        .frame(width: 22)
                        .foregroundStyle(entry.tint)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(entry.title(in: app))
                        .font(.system(size: 12))
                        .lineLimit(1)
                    if let note = rowNote(entry) {
                        Text(note)
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 4)
                if isSelected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                }
            }
            .padding(.horizontal, 8).padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(isSelected ? Color.accentColor.opacity(0.12) : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// La ligne secondaire d'une entrée. Pour une langue, son nom anglais quand
    /// il diffère du nom affiché — c'est la clé réellement stockée, et celle
    /// qu'on retrouve dans le journal. Pour une tâche, ce qu'elle fait, et le
    /// rappel qu'elle ne vaut que sur un mot seul quand c'est le cas.
    private func rowNote(_ entry: ControlAction) -> String? {
        if let language = entry.flagLanguage {
            let translated = UIText.language(language, in: app)
            return translated == language ? nil : language
        }
        return UIText.t(entry.kind.subtitle, in: app)
    }

    // MARK: - Le cadre de réglages, sous la toile

    /// LE CADRE RESTE EN PLACE MÊME QUAND IL N'A RIEN À MONTRER.
    ///
    /// Le faire apparaître et disparaître au gré de l'action retenue faisait
    /// bondir la hauteur de la liste d'un clic à l'autre : on cherchait une
    /// langue dans une liste haute, on effleurait un autre bouton, la liste se
    /// rétractait de deux cents points et la ligne qu'on visait était ailleurs.
    /// Une mise en page qui bouge sous le doigt coûte plus cher que quelques
    /// points de vide, d'autant que ce vide se remplira : d'autres actions
    /// auront leurs propres réglages.
    @ViewBuilder
    private var settingsFrame: some View {
        if let action = currentAction {
            settingsBox(for: action, at: slot)
        } else {
            emptySettingsBox
        }
    }

    /// L'état vide dit ce qui manque, pas seulement qu'il manque quelque chose :
    /// un cadre gris sans un mot laisserait croire à un défaut d'affichage.
    private var emptySettingsBox: some View {
        VStack(spacing: 4) {
            Text(UIText.t("Empty slot", in: app))
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)
            Text(UIText.t("Pick an action in the list to set this button up.", in: app))
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
        }
        .frame(maxWidth: .infinity)
        .frame(height: settingsHeight)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color(nsColor: .underPageBackgroundColor).opacity(0.6))
        )
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
            .strokeBorder(.quaternary, lineWidth: 0.5))
    }

    /// L'EMPLACEMENT VISÉ EST FIGÉ À LA CONSTRUCTION, et c'est indispensable.
    ///
    /// L'éditeur amortit ses écritures de 400 ms et rejoue en plus ce qui reste
    /// en attente au moment de disparaître. Or il disparaît précisément quand on
    /// change de bouton sélectionné : une écriture qui viserait « le bouton
    /// courant » recopierait alors le texte du bouton qu'on vient de quitter
    /// dans celui qu'on vient d'ouvrir. On vise donc l'index capturé ici, jamais
    /// la sélection du moment.
    private func settingsBox(for action: ControlAction, at target: Int) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            settingsHeader(action, at: target)
            Divider().opacity(0.5)
            settingsBody(action, at: target)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: settingsHeight)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color(nsColor: .underPageBackgroundColor).opacity(0.6))
        )
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
            .strokeBorder(.quaternary, lineWidth: 0.5))
    }

    /// L'EN-TÊTE DIT DE QUEL BOUTON IL S'AGIT, et porte le seul réglage commun
    /// à toutes les actions. Le cadre vit loin de la liste et de l'anneau : sans
    /// ce rappel, on réglerait un bouton sans plus savoir lequel.
    private func settingsHeader(_ action: ControlAction, at target: Int) -> some View {
        HStack(spacing: 8) {
            if let language = action.flagLanguage {
                LanguageFlags.view(for: language, size: 15)
            } else {
                Image(systemName: action.systemImage)
                    .font(.system(size: 14, weight: .medium))
                    .symbolRenderingMode(.monochrome)
                    .foregroundStyle(action.tint)
            }
            Text(action.title(in: app))
                .font(.system(size: 12, weight: .semibold))
                .lineLimit(1)
            Text("· \(UIText.t("Button", in: app)) \(target + 1)")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)

            Spacer(minLength: 12)

            // LA COPIE AUTOMATIQUE, POUR TOUTE ACTION SANS EXCEPTION. Le bouton
            // remplace la sélection par son résultat ; garder ce résultat sous
            // la main pour le coller ailleurs est un besoin distinct, et pas
            // moins fréquent sur une traduction que sur une reformulation.
            Toggle(isOn: Binding(
                get: { action.copyToClipboard ?? false },
                set: { on in update(at: target) { $0.copyToClipboard = on } })
            ) {
                Text(UIText.t("Copy to clipboard", in: app))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            .toggleStyle(.switch)
            .controlSize(.mini)
        }
    }

    /// Ce qui reste dépend de la tâche : l'action personnalisée a son éditeur,
    /// les listes ont leur longueur, les autres n'ont rien de plus à dire — et
    /// le disent, plutôt que de laisser un blanc.
    @ViewBuilder
    private func settingsBody(_ action: ControlAction, at target: Int) -> some View {
        switch action.kind {
        case .custom:
            VStack(alignment: .leading, spacing: 10) {
                ControlCustomActionEditor(
                    name: action.customName ?? "",
                    prompt: action.customPrompt ?? "",
                    app: app
                ) { name, prompt in
                    update(at: target) { $0.customName = name; $0.customPrompt = prompt }
                }
                .id(target)

                Toggle(isOn: Binding(
                    get: { action.customCopyable ?? true },
                    set: { on in update(at: target) { $0.customCopyable = on } })
                ) {
                    Text(UIText.t("Copyable result", in: app))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                .toggleStyle(.switch)
                .controlSize(.mini)
            }

        case .conjugate:
            conjugationSettings(action, at: target)

        case .tone:
            toneSettings(action, at: target)

        default:
            Text(UIText.t("This action has no other setting.", in: app))
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    // MARK: Ton

    /// UN BOUTON DE TON PORTE UN SEUL TON, ET C'EST VOULU.
    ///
    /// Sur une carte, l'action Ton produit autant de sections que de tons
    /// cochés : on les compare, on choisit. Dans l'anneau, le geste ne laisse
    /// pas le temps de comparer — on presse « Concis » parce qu'on veut du
    /// concis. Un bouton, un ton. Qui veut le choix en pose plusieurs sur
    /// l'anneau, ce qui est exactement ce que l'anneau sait faire.
    @ViewBuilder
    private func toneSettings(_ action: ControlAction, at target: Int) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(ToneCatalog.groups, id: \.name) { group in
                    VStack(alignment: .leading, spacing: 5) {
                        Text(UIText.t(group.name, in: app))
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.secondary)
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 116), spacing: 6)],
                                  alignment: .leading, spacing: 6) {
                            ForEach(group.tones, id: \.self) { tone in
                                toneChip(tone, action: action, at: target)
                            }
                        }
                    }
                }
            }
            .padding(.bottom, 4)
        }
        .scrollIndicators(.hidden)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func toneChip(_ tone: String, action: ControlAction, at target: Int) -> some View {
        let isOn = action.resolvedTone == tone
        return Button {
            update(at: target) { $0.tone = tone }
        } label: {
            Text(UIText.t(tone, in: app))
                .font(.system(size: 11, weight: isOn ? .semibold : .regular))
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 8).padding(.vertical, 5)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(isOn ? action.tint.opacity(0.16) : Color.primary.opacity(0.04)))
                .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(isOn ? action.tint.opacity(0.45) : .clear, lineWidth: 1))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: Conjugaison

    /// LA CONJUGAISON EST LE SEUL RÉGLAGE QUI DÉPEND D'UN TEXTE QU'ON N'A PAS
    /// ENCORE, et c'est ce qui la rend intéressante à traiter.
    ///
    /// Deux difficultés, pas une. D'abord les temps ne sont pas les mêmes d'une
    /// langue à l'autre : le subjonctif imparfait français n'a pas d'équivalent
    /// anglais, le present perfect anglais n'en a pas de propre en français.
    /// Ensuite, et surtout, un bouton du menu circulaire ne sait pas sur quoi il
    /// tombera — on le presse sur ce qui est sous le curseur.
    ///
    /// LA RÉPONSE TIENT EN DEUX ÉTAGES.
    ///
    ///   1. Les noms de temps sont UNIVERSELS. On ne coche pas des temps
    ///      français ou anglais, on coche des cases grammaticales ; le modèle
    ///      fait la correspondance vers la langue réelle au moment de répondre,
    ///      et répond « (not used in X) » pour celles que la langue n'a pas.
    ///      Cette liste existait déjà dans l'app, on ne l'a pas réécrite.
    ///
    ///   2. On écrit UNE RÈGLE PAR LANGUE. La langue est reconnue dans la
    ///      sélection au moment du geste, et la règle correspondante décide des
    ///      temps. Un même bouton conjugue donc à l'imparfait sur du français et
    ///      au present perfect sur de l'anglais, sans qu'on y retouche.
    ///
    /// Une langue sans règle retombe sur les temps par défaut. Ce repli n'est
    /// pas un ornement : sans lui, le bouton deviendrait muet dès qu'on
    /// l'utilise sur une langue qu'on n'avait pas prévue — ce qui arrive
    /// précisément quand on ne s'y attend pas.
    @ViewBuilder
    private func conjugationSettings(_ action: ControlAction, at target: Int) -> some View {
        let rules = action.resolvedConjugations
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Text(UIText.t("Conjugations by language", in: app))
                    .font(.system(size: 12))
                Text(UIText.t("The language is detected in the selection.", in: app))
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 12)
                addConjugationMenu(action, at: target)
            }

            ScrollView {
                VStack(spacing: 4) {
                    ForEach(rules) { rule in
                        conjugationRow(rule, action: action, at: target)
                    }
                    defaultConjugationRow(action, at: target)
                }
                .padding(.bottom, 4)
            }
            .scrollIndicators(.hidden)

            // CE QUE LE COLLAGE DONNERA, DIT LÀ OÙ ON LE DÉCIDE. Un seul temps
            // par langue produit la phrase seule ; plusieurs produisent un
            // tableau étiqueté, parce que les étiquettes sont alors la seule
            // chose qui distingue les lignes entre elles.
            Text(UIText.t("One tense pastes the sentence alone; several paste a labelled table.", in: app))
                .font(.system(size: 10))
                .foregroundStyle(.tertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    /// Le menu n'offre QUE les langues sans règle : proposer d'ajouter une
    /// seconde règle française, qui écraserait la première ou serait ignorée
    /// selon l'ordre de lecture, serait un piège gratuit.
    private func addConjugationMenu(_ action: ControlAction, at target: Int) -> some View {
        let taken = Set(action.resolvedConjugations.map { $0.language.lowercased() })
        let available = store.languageCatalog(priority: services.preferences.priorityLanguages)
            .filter { !taken.contains($0.lowercased()) }
        return Menu {
            ForEach(available, id: \.self) { language in
                Button(UIText.language(language, in: app)) {
                    update(at: target) {
                        var list = $0.conjugations ?? []
                        // AUCUN TEMPS PRÉSÉLECTIONNÉ. Une règle neuve pré-cochée
                        // oblige à décocher avant de cocher, et laisse croire
                        // qu'on a choisi ce qu'on n'a fait que subir.
                        list.append(ConjugationSpec(language: language, tenses: []))
                        $0.conjugations = list
                    }
                }
            }
        } label: {
            Label(UIText.t("Add a language", in: app), systemImage: "plus")
                .font(.system(size: 11))
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .disabled(available.isEmpty)
    }

    /// Une règle : la langue, ses temps en clair, et de quoi la modifier ou la
    /// retirer. Le résumé est écrit en toutes lettres plutôt que compté — « 5
    /// temps » oblige à ouvrir pour savoir lesquels.
    private func conjugationRow(_ rule: ConjugationSpec, action: ControlAction,
                                at target: Int) -> some View {
        HStack(spacing: 10) {
            LanguageFlags.view(for: rule.language, size: 14)
            Text(UIText.language(rule.language, in: app))
                .font(.system(size: 12, weight: .semibold))
                .frame(width: 96, alignment: .leading)
                .lineLimit(1)
            Text(tenseSummary(rule.tenses, language: rule.language))
                .font(.system(size: 11))
                .foregroundStyle(isUnfinished(rule.tenses) ? Color.orange : Color.secondary)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 8)
            Button(UIText.t("Choose tenses", in: app)) { tenseEditing = rule.id }
                .buttonStyle(.plain)
                .font(.system(size: 11))
                .foregroundStyle(Color.accentColor)
                .popover(isPresented: Binding(get: { tenseEditing == rule.id },
                                              set: { if !$0 { tenseEditing = nil } }),
                         arrowEdge: .bottom) {
                    tensePicker(title: UIText.language(rule.language, in: app),
                                language: rule.language,
                                selected: ControlAction.sanitizedTenses(rule.tenses),
                                tint: action.tint) { newTenses in
                        update(at: target) {
                            var list = $0.conjugations ?? []
                            if let i = list.firstIndex(where: { $0.id == rule.id }) {
                                list[i].tenses = newTenses
                            }
                            $0.conjugations = list
                        }
                    }
                }
            Button {
                update(at: target) {
                    $0.conjugations = ($0.conjugations ?? []).filter { $0.id != rule.id }
                }
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 8).padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 7, style: .continuous)
            .fill(Color.primary.opacity(0.04)))
    }

    /// LA RÈGLE DE REPLI EST UNE LIGNE COMME LES AUTRES, et pas une note en bas
    /// de cadre : c'est elle qui s'applique la plupart du temps au début, quand
    /// aucune langue n'a encore sa règle. La cacher reviendrait à laisser croire
    /// qu'un bouton sans règle ne fait rien.
    private func defaultConjugationRow(_ action: ControlAction, at target: Int) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "globe")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .frame(width: 19)
            Text(UIText.t("Any other language", in: app))
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 96, alignment: .leading)
                .lineLimit(1)
            Text(tenseSummary(action.resolvedTenses))
                .font(.system(size: 11))
                .foregroundStyle(isUnfinished(action.resolvedTenses)
                                 ? Color.orange : Color.secondary)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 8)
            Button(UIText.t("Choose tenses", in: app)) { tenseEditing = Self.defaultRuleID }
                .buttonStyle(.plain)
                .font(.system(size: 11))
                .foregroundStyle(Color.accentColor)
                .popover(isPresented: Binding(get: { tenseEditing == Self.defaultRuleID },
                                              set: { if !$0 { tenseEditing = nil } }),
                         arrowEdge: .bottom) {
                    tensePicker(title: UIText.t("Any other language", in: app),
                                language: nil,
                                selected: action.resolvedTenses,
                                tint: action.tint) { newTenses in
                        update(at: target) { $0.tenses = newTenses }
                    }
                }
        }
        .padding(.horizontal, 8).padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 7, style: .continuous)
            .strokeBorder(Color.primary.opacity(0.08), style: StrokeStyle(lineWidth: 1, dash: [3, 3])))
    }

    /// Les temps en toutes lettres, tronqués par la vue et non par le texte :
    /// une largeur de fenêtre plus grande en montre plus, sans code en plus.
    /// LE RÉSUMÉ D'UNE RÈGLE, AVEC L'ÉQUIVALENT ENTRE PARENTHÈSES quand on le
    /// connaît pour cette langue. « Past continuous (imparfait) » se lit d'un
    /// coup ; « Past continuous » seul oblige à ouvrir la grille pour deviner ce
    /// qu'on obtiendra vraiment.
    private func tenseSummary(_ tenses: [String], language: String? = nil) -> String {
        let kept = ControlAction.sanitizedTenses(tenses)
        guard !kept.isEmpty else { return UIText.t("No tense chosen", in: app) }
        return kept.map { tense in
            let universal = UIText.t(tense, in: app)
            guard let native = ConjugationEquivalents.name(for: tense, in: language)
            else { return universal }
            return "\(universal) (\(native))"
        }.joined(separator: ", ")
    }

    /// Une règle sans temps n'est pas cassée, elle est inachevée : elle retombe
    /// sur la règle générale. On la signale en orange plutôt que de la laisser
    /// se confondre avec une règle remplie.
    private func isUnfinished(_ tenses: [String]) -> Bool {
        ControlAction.sanitizedTenses(tenses).isEmpty
    }

    /// LE CHOIX DES TEMPS SE FAIT EN SURVOL, PAS EN PLACE. Déplier la grille
    /// dans le cadre pousserait les règles voisines hors de vue au moment
    /// précis où l'on veut les comparer. Une popover se pose au-dessus, se
    /// referme d'un clic ailleurs, et ne déplace rien.
    private func tensePicker(title: String, language: String?, selected: [String],
                             tint: Color,
                             commit: @escaping ([String]) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                // ON DIT CE QU'EST LA SECONDE LIGNE, sans quoi on la prend pour
                // la traduction du nom au-dessus alors que c'est le temps qu'on
                // obtiendra réellement.
                if ConjugationEquivalents.isCovered(language) {
                    Text(UIText.t("Likely equivalent in this language.", in: app))
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 168), spacing: 6)],
                      alignment: .leading, spacing: 6) {
                ForEach(ConjugationCatalog.universalTenses, id: \.self) { tense in
                    let isOn = selected.contains(tense)
                    Button {
                        var next = Set(selected)
                        if isOn { next.remove(tense) } else { next.insert(tense) }
                        // Tout peut se décocher, y compris le dernier : c'est
                        // ainsi qu'on repart de zéro. La garantie qu'au moins un
                        // temps sera demandé est tenue par `tenseSelection(for:)`
                        // au moment de construire la requête, pas ici.
                        commit(ControlAction.sanitizedTenses(Array(next)))
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
                                .font(.system(size: 11))
                                .foregroundStyle(isOn ? tint : Color.secondary.opacity(0.6))
                            // DEUX LIGNES PLUTÔT QUE DES PARENTHÈSES : dans une
                            // pastille de cent soixante points, « Conditional
                            // perfect (conditionnel passé) » se ferait tronquer
                            // au milieu et ne dirait plus rien. Empilés, les
                            // deux noms tiennent et se lisent.
                            VStack(alignment: .leading, spacing: 1) {
                                Text(UIText.t(tense, in: app))
                                    .font(.system(size: 11))
                                    .lineLimit(1)
                                if let native = ConjugationEquivalents.name(for: tense, in: language) {
                                    Text(native)
                                        .font(.system(size: 10))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 8).padding(.vertical, 5)
                        .background(RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(isOn ? tint.opacity(0.12) : Color.primary.opacity(0.04)))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(14)
        .frame(width: 420)
    }

    /// Modifier l'action posée sur un emplacement précis, en RELISANT d'abord
    /// ce qui s'y trouve : on ne réécrit jamais une copie capturée au rendu, qui
    /// écraserait en silence un réglage voisin changé entre-temps.
    private func update(at target: Int, _ change: (inout ControlAction) -> Void) {
        let slots = store.slots
        guard slots.indices.contains(target), var action = slots[target] else { return }
        change(&action)
        store.setAction(action, at: target)
    }

    // MARK: - Plomberie

    private func select(_ index: Int) {
        selectedSlot = index
        // L'ONGLET SUIT LE BOUTON. Sélectionner un bouton de reformulation pour
        // atterrir sur la liste des langues obligerait à un clic de plus à
        // chaque fois, et à comprendre pourquoi la coche est invisible.
        let slots = store.slots
        if slots.indices.contains(index), let action = slots[index] {
            group = action.kind == .translate ? .languages : .actions
        }
        search = ""
    }

    /// Poser l'entrée choisie sur le bouton sélectionné. L'action personnalisée
    /// GARDE ce qui était déjà écrit : recliquer sur « Personnalisé » ne doit
    /// pas effacer un nom et une instruction qu'on vient de rédiger.
    private func pick(_ entry: ControlAction) {
        var action = entry
        // Reposer une action déjà en place ne doit rien effacer : ni le nom et
        // l'instruction d'une action personnalisée, ni le ton choisi, ni les
        // règles de conjugaison écrites langue par langue.
        if let existing = currentAction, existing.kind == entry.kind, entry.kind != .translate {
            action = existing
        }
        assign(action)
    }

    private func assign(_ action: ControlAction?) {
        store.setAction(action, at: slot)
    }

    /// Un Binding vers un champ des réglages, qui passe par le store (donc par
    /// sa sauvegarde) à chaque écriture.
    private func binding<T>(_ keyPath: WritableKeyPath<ControlMenuSettings, T>) -> Binding<T> {
        Binding(
            get: { services.controlMenu.settings[keyPath: keyPath] },
            set: { services.controlMenu.settings[keyPath: keyPath] = $0 }
        )
    }
}

// MARK: - L'éditeur d'action personnalisée

/// LE MÊME ÉDITEUR QUE SUR UNE CARTE, ET LE MÊME AMORTISSEUR.
///
/// `commit` ré-encode et persiste tous les réglages du menu. Le faire à CHAQUE
/// frappe multiplierait les écritures disque pour rien ; 400 ms après la
/// dernière frappe suffisent, et la sortie de vue committe immédiatement ce qui
/// reste en attente. C'est la leçon déjà apprise sur `CustomActionEditor` : on
/// ne la réapprend pas ici.
///
/// DEUX COLONNES, PARCE QUE LE CADRE EST LARGE. Le nom fait quelques mots et
/// n'a jamais eu besoin de six cents points ; l'instruction est une phrase
/// entière et n'en a jamais assez. Les empiler donnerait un champ court sur
/// toute la largeur au-dessus d'un champ long tout aussi large : deux fois le
/// mauvais compromis. Côte à côte, chacun reçoit ce qu'il demande.
private struct ControlCustomActionEditor: View {
    let app: String
    let commit: (String, String) -> Void

    @State private var localName: String
    @State private var localPrompt: String
    @State private var pendingCommit: Task<Void, Never>?

    /// La largeur de la colonne du nom. Un intitulé d'action tient en trois ou
    /// quatre mots ; tout ce qui dépasse est pris à l'instruction, qui en a
    /// l'usage.
    private static let nameColumnWidth: CGFloat = 220

    init(name: String, prompt: String, app: String,
         commit: @escaping (String, String) -> Void) {
        self.app = app
        self.commit = commit
        _localName = State(initialValue: name)
        _localPrompt = State(initialValue: prompt)
    }

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                fieldLabel(UIText.t("Name", in: app))
                TextField(UIText.t("e.g. Reply draft", in: app), text: $localName)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12))
                if localPrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text(UIText.t("Without an instruction, this button would produce an empty section.", in: app))
                        .font(.system(size: 10))
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .frame(width: Self.nameColumnWidth)

            VStack(alignment: .leading, spacing: 6) {
                fieldLabel(UIText.t("Instruction", in: app))
                promptEditor
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onChange(of: localName) { _, _ in scheduleCommit() }
        .onChange(of: localPrompt) { _, _ in scheduleCommit() }
        .onDisappear { pendingCommit?.cancel(); commit(localName, localPrompt) }
    }

    private func fieldLabel(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
    }

    /// UN `TextEditor`, PAS UN `TextField` QUI S'ALLONGE.
    ///
    /// Un `TextField(axis: .vertical)` grandit avec son contenu jusqu'à sa
    /// limite de lignes, puis s'arrête, et sa zone de saisie reste alors plus
    /// courte que ce qu'on lui a réservé. Le `TextEditor` occupe exactement la
    /// hauteur qu'on lui donne et fait défiler au-delà — au prix du texte
    /// d'invite, qu'il n'a pas et qu'on repose donc en surimpression.
    private var promptEditor: some View {
        TextEditor(text: $localPrompt)
            .font(.system(size: 12))
            .scrollContentBackground(.hidden)
            .padding(.horizontal, 5).padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(Color.primary.opacity(0.05)))
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(.quaternary, lineWidth: 0.5))
            .overlay(alignment: .topLeading) {
                if localPrompt.isEmpty {
                    Text(UIText.t("What should this do with the selected text? e.g. Explain it simply, or turn it into a bullet list.", in: app))
                        .font(.system(size: 12))
                        .foregroundStyle(.tertiary)
                        .padding(.horizontal, 10).padding(.vertical, 10)
                        .allowsHitTesting(false)
                }
            }
            .frame(maxHeight: .infinity)
    }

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

// MARK: - L'enregistreur de raccourci

/// ON N'OFFRE PLUS CINQ CASES, ON ÉCOUTE CE QUE LES DOIGTS FONT.
///
/// Le raccourci se cochait parmi cinq modificateurs. Court à programmer,
/// pauvre à l'usage : cinq touches sur cent dix, aucune combinaison qui ne
/// risque pas d'exister déjà ailleurs, et une interface qui apprend à
/// l'utilisateur ce qu'il n'a PAS le droit de faire. Ce champ fait l'inverse :
/// on clique, on presse ce qu'on veut, c'est enregistré.
///
/// DEUX FORMES SORTENT D'ICI, et la distinction se fait toute seule :
///
///   · UNE TOUCHE ORDINAIRE est pressée → on enregistre modificateurs + touche
///     dès son appui, parce qu'à cet instant le geste est complet.
///   · SEULS DES MODIFICATEURS sont pressés → on ne peut rien conclure tant
///     qu'ils descendent (fn peut devenir fn⇧). On accumule donc le plus grand
///     ensemble tenu, et on enregistre au RELÂCHEMENT COMPLET, quand on sait
///     que l'utilisateur a fini de composer.
///
/// Échap annule sans rien changer. Le moniteur est local : la fenêtre de
/// réglages est au premier plan pendant qu'on enregistre, et surveiller le
/// clavier de tout le système pour remplir un champ serait indéfendable.
private struct ControlShortcutRecorder: View {
    let app: String
    @Binding var modifiersRaw: UInt
    @Binding var keyCode: Int

    @State private var recording = false
    @State private var monitor: Any?
    /// Le plus grand ensemble de modificateurs tenu depuis le début de la
    /// prise. Voir plus haut : c'est lui qu'on enregistre au relâchement.
    @State private var held: NSEvent.ModifierFlags = []
    /// Une touche ordinaire a été pressée sans modificateur. Voir `commit`.
    @State private var warning = false

    var body: some View {
        HStack(spacing: 8) {
            Button(action: toggle) {
                HStack(spacing: 7) {
                    Image(systemName: recording ? "record.circle.fill" : "keyboard")
                        .font(.system(size: 11))
                        .foregroundStyle(recording ? Color.red : .secondary)
                    Text(label)
                        .font(.system(size: 12, weight: recording ? .regular : .semibold))
                        .foregroundStyle(recording ? .secondary : .primary)
                        .lineLimit(1)
                }
                .frame(width: 168, height: 24)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(recording ? Color.red.opacity(0.10) : Color.primary.opacity(0.06)))
                .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous)
                    // `.quaternary` est un style HIÉRARCHIQUE, pas une couleur :
                    // il ne peut pas cohabiter avec un `Color` dans un ternaire,
                    // qui exige un seul et même type. La bordure de repos est
                    // donc écrite en couleur, comme celle de la prise.
                    .strokeBorder(recording ? Color.red.opacity(0.5)
                                            : Color.primary.opacity(0.12),
                                  lineWidth: 1))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            // Vider ne se propose que s'il y a quelque chose à vider, et jamais
            // pendant la prise : un bouton qui bouge sous le doigt au moment où
            // l'on presse des touches est une occasion de se tromper.
            if !recording && !isEmpty {
                Button { clear() } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
                .help(UIText.t("Clear shortcut", in: app))
            }

            if recording && warning {
                Text(UIText.t("Add a modifier key.", in: app))
                    .font(.system(size: 10))
                    .foregroundStyle(.orange)
                    .lineLimit(1)
            }
        }
        .onDisappear(perform: stopRecording)
    }

    private var modifiers: NSEvent.ModifierFlags {
        NSEvent.ModifierFlags(rawValue: modifiersRaw)
    }

    private var isEmpty: Bool {
        ControlShortcut.isEmpty(modifiers, key: keyCode)
    }

    private var label: String {
        if recording {
            return held.isEmpty
                ? UIText.t("Press your keys…", in: app)
                : ControlShortcut.describe(held, key: -1)
        }
        return isEmpty ? UIText.t("No shortcut", in: app)
                       : ControlShortcut.describe(modifiers, key: keyCode)
    }

    // MARK: La prise

    private func toggle() {
        recording ? stopRecording() : startRecording()
    }

    private func startRecording() {
        stopRecording()
        held = []
        warning = false
        recording = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { event in
            let mods = event.modifierFlags.intersection(ControlShortcut.relevantModifiers)
            switch event.type {
            case .keyDown:
                if event.keyCode == 53 {          // Échap : on annule
                    stopRecording()
                    return nil
                }
                commit(mods, key: Int(event.keyCode))
                return nil                        // la frappe ne sort pas d'ici

            case .flagsChanged:
                if mods.isEmpty {
                    // Tout est relâché : si quelque chose a été tenu, c'est le
                    // raccourci. Sinon on continue d'attendre.
                    if !held.isEmpty { commit(held, key: -1) }
                } else {
                    held.formUnion(mods)
                }
                return nil

            default:
                return event
            }
        }
    }

    /// UNE TOUCHE ORDINAIRE SANS MODIFICATEUR EST REFUSÉE, et ce refus vaut la
    /// peine d'être expliqué. Le déclencheur écoute le clavier de TOUT le
    /// système : enregistrer « G » tout seul ferait surgir l'anneau à chaque
    /// fois que l'utilisateur écrit le mot « grand », dans n'importe quelle
    /// application. Ce n'est pas une restriction de confort, c'est la seule
    /// chose qui empêche le réglage de rendre la machine inutilisable.
    ///
    /// On ne coupe pas la prise pour autant : le champ reste en écoute et le
    /// dit, plutôt que de se refermer sur un échec silencieux.
    private func commit(_ mods: NSEvent.ModifierFlags, key: Int) {
        let cleaned = mods.intersection(ControlShortcut.relevantModifiers)
        if key >= 0, cleaned.isEmpty {
            warning = true
            held = []
            return
        }
        guard !ControlShortcut.isEmpty(cleaned, key: key) else {
            stopRecording()
            return
        }
        modifiersRaw = cleaned.rawValue
        keyCode = key
        stopRecording()
    }

    private func stopRecording() {
        if let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
        recording = false
        held = []
        warning = false
    }

    private func clear() {
        modifiersRaw = 0
        keyCode = -1
    }
}
