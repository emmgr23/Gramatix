//
//  IntegrationsView.swift
//  Gramatix
//
//  Connection profiles. The user creates a profile per API/account; the most
//  recent appears on top. Exactly one profile is connected at a time: the
//  connected one shows "Disconnect", the others show "Connect". Each profile can
//  be edited or deleted. Below the list, provider templates let you add a new
//  connection (free tiers first).
//

import SwiftUI
import Charts

struct IntegrationsView: View {
    @EnvironmentObject var services: ServiceContainer
    /// Which connections have their usage graph open — PERSISTED (comma-separated
    /// profile IDs), so an open graph stays open when you leave API or relaunch, and a
    /// closed one stays closed.
    @AppStorage("expandedUsageIDs") private var expandedUsageRaw = ""
    private var expandedUsage: Set<UUID> {
        get { Set(expandedUsageRaw.split(separator: ",").compactMap { UUID(uuidString: String($0)) }) }
        nonmutating set { expandedUsageRaw = newValue.map(\.uuidString).joined(separator: ",") }
    }
    @State private var editingProfileID: UUID?          // inline editor open for this profile
    @State private var addingModule: AIModule?          // inline "new connection" editor open
    @State private var pendingConnect: APIProfile?      // awaiting the same-provider warning

    private var profiles: [APIProfile] { services.preferences.profiles }
    private var templates: [AIModule] {
        // Déjà branchée, elle n'a plus rien à faire dans « ajouter une
        // connexion » : il ne peut y en avoir qu'une, elle n'a pas de clé.
        let hasApple = services.preferences.profiles.contains { $0.backend == .apple }
        return AIModuleCatalog.all.filter { !(hasApple && $0.backend == .apple) }
    }

    /// Crée la connexion Apple et l'active, en un geste. Sans clé, sans modèle
    /// à choisir, sans rien à écrire.
    private func addApple() {
        guard AppleProvider.availability == .ready else { return }
        let profile = APIProfile(name: "Apple Intelligence", backend: .apple, model: "")
        services.preferences.upsertProfile(profile, apiKey: "")
        services.preferences.connect(profile)
    }

    // MARK: Multi-connection helpers

    /// Two profiles hit the SAME provider (same backend; for custom, same host).
    private func sameProvider(_ a: APIProfile, _ b: APIProfile) -> Bool {
        guard a.backend == b.backend else { return false }
        guard a.backend == .custom else { return true }
        let ha = URL(string: a.baseURL)?.host?.lowercased()
        let hb = URL(string: b.baseURL)?.host?.lowercased()
        return ha != nil && ha == hb
    }

    /// Connect, but if it would pool a SECOND key from the same provider, warn first.
    private func attemptConnect(_ profile: APIProfile) {
        let conflict = services.preferences.activeProfiles
            .contains { $0.id != profile.id && sameProvider($0, profile) }
        if conflict {
            pendingConnect = profile
        } else {
            services.preferences.connect(profile)
        }
    }

    // MARK: Provider grouping (only when 2+ profiles share a provider)

    private struct ConnGroup: Identifiable {
        let id: String
        let name: String
        let profiles: [APIProfile]
    }

    /// A profile's provider identity: the backend for known providers; for custom
    /// endpoints, the URL host (so two keys of the SAME custom service group, but
    /// two different custom services stay apart).
    private func groupKey(_ p: APIProfile) -> String {
        guard p.backend == .custom else { return p.backend.rawValue }
        let host = URL(string: p.baseURL)?.host?.lowercased() ?? p.baseURL.lowercased()
        return "custom:\(host)"
    }
    private func groupName(_ p: APIProfile) -> String {
        guard p.backend == .custom else { return p.backend.displayName }
        return URL(string: p.baseURL)?.host ?? "Custom"
    }

    /// Profiles grouped by provider, preserving first-appearance order.
    private var providerGroups: [ConnGroup] {
        var order: [String] = []
        var map: [String: [APIProfile]] = [:]
        for p in profiles {
            let key = groupKey(p)
            if map[key] == nil { order.append(key) }
            map[key, default: []].append(p)
        }
        return order.map { ConnGroup(id: $0, name: groupName(map[$0]!.first!), profiles: map[$0]!) }
    }

    /// The header shown above a provider that holds 2+ profiles.
    private func providerHeader(_ group: ConnGroup) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "square.stack.3d.up.fill").foregroundStyle(.orange)
            Text(group.name).font(.subheadline.weight(.semibold))
            Text("\(group.profiles.count) profiles").rowHint()
            Spacer()
            Label("Same provider — pooling both risks a ban", systemImage: "exclamationmark.triangle.fill")
                .font(.caption2).foregroundStyle(.orange)
        }
        .padding(.top, 6)
    }

    /// One connection: the card plus its inline editor / usage expansions.
    @ViewBuilder
    private func profileRow(_ profile: APIProfile) -> some View {
        VStack(spacing: 0) {
            ProfileCard(
                profile: profile,
                isActive: services.preferences.isConnected(profile.id),
                isUsageOpen: expandedUsage.contains(profile.id),
                priorityIndex: services.preferences.activeProfileIDs.firstIndex(of: profile.id),
                activeCount: services.preferences.activeProfileIDs.count,
                maxActive: services.preferences.maxActiveConnections,
                onConnect: { attemptConnect(profile) },
                onDisconnect: { services.preferences.disconnect(profile) },
                onDelete: { services.preferences.deleteProfile(profile.id) },
                onToggleUsage: {
                    var open = expandedUsage
                    if open.contains(profile.id) { open.remove(profile.id) }
                    else { open.insert(profile.id) }
                    expandedUsage = open   // persisted via @AppStorage
                },
                onSetPriority: { services.preferences.setActivePriority(profile, to: $0) },
                isEditing: editingProfileID == profile.id,
                onEdit: { editingProfileID = (editingProfileID == profile.id) ? nil : profile.id }
            )
            if editingProfileID == profile.id {
                InlineProfileEditor(profile: profile) { editingProfileID = nil }
                    .padding(.top, 8)
            }
            if expandedUsage.contains(profile.id) {
                ConnectionUsageView(profileID: profile.id, appLanguage: services.preferences.appLanguage)
                    .padding(.top, 8)
            }
        }
    }

    var body: some View {
        NavigationStack {
            // LE SOUS-TITRE D'UNE PAGE DIT À QUOI ELLE SERT, pas quel est son
            // état du moment. « Connected: Alter » flottait seul en haut, en
            // petit, et répétait la pastille verte posée trois lignes plus bas
            // sur la ligne d'Alter. Quand RIEN n'est connecté, en revanche,
            // l'état est la chose la plus utile à dire, et il reste.
            SectionPage(subtitle: services.preferences.activeProfile == nil
                        ? UIText.t("No engine connected yet. Pick one below, paste your key, and Gramatix is ready.",
                                   in: services.preferences.appLanguage)
                        : UIText.t("Gramatix talks to the AI you connect here. Your key stays in your Mac's Keychain, and nothing passes through me.",
                                   in: services.preferences.appLanguage)) {
                noticesBanner
                connectionsSection.guideAnchor("api.connections")
                Divider()
                addSection.guideAnchor("api.add")
            }
            .navigationDestination(for: APIProfile.self) { ProfileEditorView(editing: $0) }
            .navigationDestination(for: AIModule.self) { ProfileEditorView(newFrom: $0) }
            .onAppear { services.notices.markAllRead() }   // opening API clears the badge
        }
        .alert("Two keys from the same provider?", isPresented: Binding(
            get: { pendingConnect != nil },
            set: { if !$0 { pendingConnect = nil } }
        ), presenting: pendingConnect) { profile in
            Button("Connect anyway") {
                services.preferences.connect(profile)
                pendingConnect = nil
            }
            Button("Cancel", role: .cancel) { pendingConnect = nil }
        } message: { _ in
            Text("You're pooling a second key from the same provider. Gramatix can use both (it spaces the calls), but some providers forbid running multiple free accounts from the same IP — you could get rate-limited or banned. Use different providers when you can. Continue at your own risk.")
        }
    }

    // MARK: Notifications (model down, rate-limited, key invalid…)

    @ViewBuilder
    private var noticesBanner: some View {
        let notices = services.notices.notices
        if !notices.isEmpty {
            VStack(spacing: 8) {
                ForEach(notices.prefix(4)) { notice in
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: notice.kind.systemImage).foregroundStyle(notice.kind.color)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(notice.kind.title).font(.subheadline.weight(.semibold))
                            Text(notice.message).rowHint()
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 8)
                        Button { services.notices.dismiss(notice.id) } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(12)
                    .background(notice.kind.color.opacity(0.10), in: RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(notice.kind.color.opacity(0.35)))
                }
                if notices.count > 1 {
                    HStack {
                        Spacer()
                        Button("Clear all") { services.notices.clear() }
                            .buttonStyle(.plain).rowHint()
                    }
                }
            }
        }
    }

    // MARK: Your connections

    @ViewBuilder
    private var connectionsSection: some View {
        Text("Your connections").font(.headline)
        if profiles.isEmpty {
            Text("No connection yet. Add one below — the free tiers need only a free API key.")
                .rowHint()
        }
        if services.preferences.activeProfileIDs.count >= 2 {
            Text("\(services.preferences.activeProfileIDs.count) connections pooled — if one fails or hits its free limit, Gramatix falls back to the next (top = highest priority).")
                .rowHint()
        }
        ForEach(providerGroups) { group in
            if group.profiles.count >= 2 {
                // Same-provider cluster: a header + the profiles nested under it,
                // so it's clear (and a warning) that one provider holds 2+ keys.
                VStack(alignment: .leading, spacing: 10) {
                    providerHeader(group)
                    ForEach(group.profiles) { profileRow($0) }
                }
                .padding(12)
                .background(Color.orange.opacity(0.05), in: RoundedRectangle(cornerRadius: 14))
                .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Color.orange.opacity(0.25)))
            } else if let only = group.profiles.first {
                profileRow(only)
            }
        }
    }


    // MARK: Add a connection

    @ViewBuilder
    private var addSection: some View {
        Text("Add a connection").font(.headline)
        ModelQualityNote()
        ForEach(templates) { module in
            VStack(spacing: 0) {
                Button {
                    // APPLE N'A RIEN À REMPLIR. Ouvrir un éditeur de clé pour
                    // une connexion qui n'en a pas serait absurde : le bouton
                    // la crée directement, et c'est tout l'intérêt de cette
                    // entrée. Un seul geste entre l'installation et la première
                    // phrase corrigée.
                    if module.backend == .apple {
                        addApple()
                    } else {
                        addingModule = (addingModule?.id == module.id) ? nil : module
                    }
                } label: {
                    AddConnectionRow(module: module, isOpen: addingModule?.id == module.id)
                }
                .buttonStyle(.plain)
                .disabled(module.backend == .apple && AppleProvider.availability != .ready)

                // Pourquoi elle est grisée, quand elle l'est. Une entrée
                // inactive sans explication est une impasse.
                if module.backend == .apple, AppleProvider.availability != .ready {
                    Label(bt(AppleProvider.availability.explanation), systemImage: "exclamationmark.circle")
                        .rowHint()
                        .padding(.top, 6)
                        .padding(.horizontal, 4)
                }

                if addingModule?.id == module.id, module.backend != .apple {
                    // Same inline editor as Edit, but creating a NEW connection —
                    // opens right under the provider, no separate screen.
                    InlineProfileEditor(newFrom: module) { addingModule = nil }
                        .padding(.top, 8)
                }
            }
        }
    }
}

// MARK: - Model quality note

/// Sets honest expectations at the moment the user picks a provider: every model
/// corrects well, but the LEARNING content (rules, explanations) scales with the
/// model's reasoning ability. Calm and factual — no scare tactics.
struct ModelQualityNote: View {

    /// REPLIÉ PAR DÉFAUT (29/12). Trois paragraphes, cent dix mots, toujours
    /// dépliés, en tête de « Add a connection » : c'était le bloc le plus lourd
    /// de la page, et il se tenait entre la personne et la seule chose qu'elle
    /// était venue faire, choisir une connexion.
    ///
    /// RIEN N'EST SUPPRIMÉ, et c'est la condition. Ce texte dit une vérité
    /// inconfortable sur les petits modèles, et la cacher serait malhonnête.
    /// La ligne qui rassure reste visible, les deux paragraphes qui nuancent
    /// attendent d'être demandés. On ne gagne pas en clarté en retirant ce qui
    /// gêne, on y gagne en le rangeant.
    @State private var expanded = false

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "graduationcap.fill")
                .font(.callout)
                .foregroundStyle(.tint)
                .padding(.top, 1)

            VStack(alignment: .leading, spacing: 5) {
                Text("Model quality and your grammar rules")
                    .font(.subheadline.weight(.semibold))

                Text("Correction, translation and rephrasing work well on every supported model, including the free tiers.")
                    .rowHint()

                if expanded {
                    Text("The learning content is more demanding. Grammar rules, explanations and practice cards require real reasoning, so their quality scales with the model: a small free model can occasionally produce an imprecise or clumsy rule. Gramatix compensates automatically (focused examples, a fact-check pass) and every rule can be regenerated in one click.")
                        .rowHint()
                    Text("For the clearest, most reliable explanations, use a top-tier model (Claude, GPT-4 class). You can start free and regenerate your rules with a better model at any time, nothing is lost.")
                        .rowHint()
                }

                Button {
                    withAnimation(.easeInOut(duration: 0.22)) { expanded.toggle() }
                } label: {
                    HStack(spacing: 4) {
                        Text(expanded ? "Show less" : "What this means for the free models")
                        Image(systemName: "chevron.down")
                            .font(.system(size: 9, weight: .semibold))
                            .rotationEffect(.degrees(expanded ? 180 : 0))
                    }
                    .font(.caption)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.tint)
                .padding(.top, 1)
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(Color.accentColor.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10)
            .strokeBorder(Color.accentColor.opacity(0.18)))
    }
}

// MARK: - Profile card

struct ProfileCard: View {
    @EnvironmentObject var services: ServiceContainer
    let profile: APIProfile
    let isActive: Bool
    var isUsageOpen: Bool = false
    var priorityIndex: Int? = nil    // position in the active pool (0 = highest)
    var activeCount: Int = 0
    var maxActive: Int = 3
    let onConnect: () -> Void
    let onDisconnect: () -> Void
    let onDelete: () -> Void
    var onToggleUsage: () -> Void = {}
    /// Set this connection's priority to a chosen slot (0 = highest).
    var onSetPriority: (Int) -> Void = { _ in }
    var isEditing: Bool = false
    var onEdit: () -> Void = {}

    private var atCap: Bool { !isActive && activeCount >= maxActive }

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: isActive ? "bolt.circle.fill" : "circle")
                .font(.title2)
                .foregroundStyle(isActive ? Color.green : .secondary)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(profile.name).font(.headline)
                    if profile.backend.hasFreeTier { TagChip(text: "Free", color: .green) }
                    if isActive { TagChip(text: "Connected", color: .accentColor) }
                    if let p = priorityIndex, activeCount > 1 {
                        // Tap the orange chip → choose a priority slot directly.
                        // Picking "Priority 1" here slides whatever was #1 down.
                        Menu {
                            ForEach(0..<activeCount, id: \.self) { i in
                                Button {
                                    if i != p { onSetPriority(i) }
                                } label: {
                                    if i == p { Label("Priority \(i + 1)", systemImage: "checkmark") }
                                    else { Text("Priority \(i + 1)") }
                                }
                            }
                        } label: {
                            HStack(spacing: 3) {
                                Text("Priority \(p + 1)")
                                Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold))
                            }
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.orange)
                            .padding(.horizontal, 8).padding(.vertical, 3)
                            .background(Color.orange.opacity(0.15), in: Capsule())
                        }
                        .menuStyle(.borderlessButton)
                        .menuIndicator(.hidden)
                        .fixedSize()
                        .help("Change this connection's priority")
                    }
                }
                Text(profile.subtitle).rowHint()
            }
            Spacer(minLength: 8)

            // Per-connection token usage (expands the meter below the card).
            Button(action: onToggleUsage) {
                Image(systemName: "chart.bar.xaxis")
                    .foregroundStyle(isUsageOpen ? Color.accentColor : .secondary)
            }
            .buttonStyle(.plain).help("Token usage")

            // Fixed width so "Connect" and "Disconnect" occupy the same space —
            // otherwise the wider "Disconnect" shifts the usage icon out of line
            // with the other rows.
            Group {
                if isActive {
                    Button("Disconnect", action: onDisconnect)
                        .controlSize(.small)
                } else {
                    Button("Connect", action: onConnect)
                        .buttonStyle(.borderedProminent).controlSize(.small)
                        .disabled(atCap)
                        .help(atCap ? "Up to \(maxActive) connections can be active at once. Disconnect one first." : "")
                }
            }
            .frame(width: 96)
            Button(action: onEdit) {
                Image(systemName: isEditing ? "chevron.up" : "pencil")
                    .foregroundStyle(isEditing ? Color.accentColor : .secondary)
            }
            .buttonStyle(.plain).help("Edit")
            Button(role: .destructive, action: onDelete) {
                Image(systemName: "trash").foregroundStyle(.secondary)
            }
            .buttonStyle(.plain).help("Delete")
        }
        .padding(14)
        .background(
            (isActive
                ? AnyShapeStyle(Color.green.opacity(0.10))
                : (services.preferences.liquidGlassWindow
                    ? AnyShapeStyle(.ultraThinMaterial)
                    : AnyShapeStyle(Color(nsColor: .controlBackgroundColor)))),
            in: RoundedRectangle(cornerRadius: 12)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(isActive ? Color.green.opacity(0.35) : Color(nsColor: .separatorColor))
        )
    }
}

// MARK: - Per-connection token usage

/// The estimated token meter for ONE connection: a running counter (resettable)
/// plus a 30-day chart. Shown when the card's usage button is toggled.
struct ConnectionUsageView: View {
    @EnvironmentObject var services: ServiceContainer
    let profileID: UUID
    let appLanguage: String

    private var usage: UsageStore { services.usage }
    private var pid: String { profileID.uuidString }
    private func L(_ s: String) -> String { UIText.t(s, in: appLanguage) }

    /// The day whose bar the user tapped. nil = show the whole-month total.
    @State private var selectedDay: Date?

    private var days: [UsageDay] { usage.recentDays(30, profileID: pid) }

    // The interactive figures: one tapped day, or the 30-day total.
    private var shownTokens: Int {
        if let d = selectedDay { return usage.tokens(on: d, profileID: pid) }
        return usage.total(lastDays: 30, profileID: pid)
    }
    private var shownRequests: Int {
        if let d = selectedDay { return usage.requests(on: d, profileID: pid) }
        return usage.requests(lastDays: 30, profileID: pid)
    }
    private var shownLabel: String {
        if let d = selectedDay { return d.formatted(date: .long, time: .omitted) }
        return L("Last 30 days")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    // UN GRAND ZÉRO QUI CONTREDISAIT SON VOISIN (29/12). La
                    // carte annonçait « 0 · Last 30 days · 0 requests » et, à
                    // trois centimètres de là, « 95 requests · 482854 tokens
                    // since 7 Aug 2026 ». Les deux chiffres étaient justes, ils
                    // ne mesurent pas la même chose : l'un la fenêtre de trente
                    // jours, l'autre le total depuis la remise à zéro. Mais
                    // personne ne peut deviner ça, et le lecteur conclut que
                    // l'application compte mal.
                    //
                    // Quand les trente jours sont vides et que le total ne
                    // l'est pas, c'est le total qui devient le grand chiffre :
                    // c'est le seul qui a quelque chose à dire. Le zéro
                    // disparaît, et le bloc en dessous explique le reste.
                    if selectedDay == nil && shownTokens == 0 && usage.total(profileID: pid) > 0 {
                        Text("\(usage.total(profileID: pid))")
                            .font(.system(size: 28, weight: .bold)).monospacedDigit()
                        Text(L("tokens") + " " + L("since") + " "
                             + usage.resetDate(profileID: pid).formatted(date: .abbreviated, time: .omitted))
                            .rowHint()
                        HStack(spacing: 6) {
                            Image(systemName: "arrow.up.arrow.down")
                            Text("\(usage.requestTotal(profileID: pid)) \(L("requests"))")
                                .monospacedDigit()
                        }
                        .rowHint()
                        .padding(.top, 2)
                    } else {
                        // Big figure = the tapped day, or the 30-day total when nothing
                        // is selected. Tap a bar for a day; tap empty space for the month.
                        Text("\(shownTokens)")
                            .font(.system(size: 28, weight: .bold)).monospacedDigit()
                        Text(shownLabel)
                            .rowHint()
                        HStack(spacing: 6) {
                            Image(systemName: "arrow.up.arrow.down")
                            Text("\(shownRequests) \(L("requests"))")
                                .monospacedDigit()
                        }
                        .font(.caption).foregroundStyle(selectedDay == nil ? .secondary : .primary)
                        .padding(.top, 2)
                    }
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 4) {
                    Button(role: .destructive) {
                        usage.reset(profileID: pid); selectedDay = nil
                    } label: {
                        Label(L("Reset"), systemImage: "arrow.counterclockwise")
                    }
                    .controlSize(.small)
                    // Le compteur depuis la remise à zéro, que Reset efface.
                    // Masqué quand il est DEVENU le grand chiffre à gauche :
                    // la même mesure deux fois sur une carte, c'est une de
                    // trop.
                    if !(selectedDay == nil && shownTokens == 0 && usage.total(profileID: pid) > 0) {
                    Text("\(usage.requestTotal(profileID: pid)) \(L("requests")) · \(usage.total(profileID: pid)) \(L("tokens")) \(L("since")) "
                         + usage.resetDate(profileID: pid).formatted(date: .abbreviated, time: .omitted))
                        .font(.caption2).foregroundStyle(.secondary).monospacedDigit()
                        .multilineTextAlignment(.trailing)
                    }
                }
            }

            // RIEN À TRACER, RIEN À DESSINER (29/12). Tant qu'aucun jour ne
            // porte de jeton, ce graphique n'était qu'un axe et trois cents
            // points de vide sous un grand zéro. C'est l'écran que voit celui
            // qui vient de brancher sa clé, donc celui qui décide de ce qu'il
            // pense de l'application.
            if days.allSatisfy({ $0.tokens == 0 }) {
                NotEnoughYet(
                    symbol: "chart.bar.xaxis",
                    title: L("No usage recorded yet"),
                    detail: L("Correct a sentence with this connection and its usage appears here, day by day."))
            } else {
            Chart(days) { day in
                BarMark(x: .value("Day", day.date, unit: .day),
                        y: .value("Tokens", day.tokens))
                    .foregroundStyle(barColor(day.date))
            }
            .chartXAxis {
                AxisMarks(values: .stride(by: .day, count: 7)) { _ in
                    AxisValueLabel(format: .dateTime.day().month(.abbreviated))
                }
            }
            .frame(height: 120)
            .chartOverlay { proxy in
                GeometryReader { geo in
                    Rectangle().fill(.clear).contentShape(Rectangle())
                        .onTapGesture(coordinateSpace: .local) { location in
                            // `plotFrame` remplace `plotAreaFrame`, déprécié
                            // depuis macOS 14. Il est OPTIONNEL : le graphe peut
                            // être interrogé avant d'avoir été disposé, et dans
                            // ce cas il n'y a aucune zone à convertir. On sort.
                            guard let anchor = proxy.plotFrame else { return }
                            let plot = geo[anchor]
                            let x = location.x - plot.origin.x
                            guard let date: Date = proxy.value(atX: x) else { selectedDay = nil; return }
                            let day = Calendar.current.startOfDay(for: date)
                            // Tapped a real bar → show that day; tapped empty space
                            // (a zero day) → clear back to the month total.
                            selectedDay = usage.tokens(on: day, profileID: pid) > 0 ? day : nil
                        }
                }
            }
            }

            // La consigne de lecture n'a de sens que s'il y a des barres à
            // toucher : sans elles, elle demandait un geste impossible.
            if !days.allSatisfy({ $0.tokens == 0 }) {
                HStack(alignment: .firstTextBaseline) {
                    Text(selectedDay == nil
                         ? L("Tap a bar for that day · exact when the provider reports usage, estimated otherwise.")
                         : L("Tap empty space to go back to the month total."))
                        .font(.caption2).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                }
            }
        }
        .padding(14)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.primary.opacity(0.08)))
    }

    /// Highlight the selected day's bar; dim the rest.
    private func barColor(_ date: Date) -> AnyShapeStyle {
        guard let sel = selectedDay else { return AnyShapeStyle(Color.accentColor.gradient) }
        return Calendar.current.isDate(date, inSameDayAs: sel)
            ? AnyShapeStyle(Color.accentColor)
            : AnyShapeStyle(Color.accentColor.opacity(0.3))
    }
}

// MARK: - Add-connection row (provider template)

struct AddConnectionRow: View {
    @EnvironmentObject var services: ServiceContainer
    let module: AIModule
    var isOpen: Bool = false

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: module.iconSystem)
                .font(.title3)
                .frame(width: 32, height: 32)
                .foregroundStyle(.tint)
                .background(.tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(module.name).font(.subheadline.weight(.semibold))
                    if module.backend.hasFreeTier {
                        TagChip(text: "Free tier", color: .green)
                    }
                }
                Text(module.summary)
                    .rowHint()
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            Image(systemName: isOpen ? "chevron.up" : "plus.circle")
                .foregroundStyle(isOpen ? Color.accentColor : Color.secondary)
        }
        .padding(12)
        .background(services.preferences.liquidGlassWindow
            ? AnyShapeStyle(.ultraThinMaterial)
            : AnyShapeStyle(Color(nsColor: .controlBackgroundColor)),
            in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10)
            .strokeBorder(isOpen ? Color.accentColor.opacity(0.4) : Color(nsColor: .separatorColor)))
    }
}

// MARK: - Profile editor (create / edit)

struct ProfileEditorView: View {
    @EnvironmentObject var services: ServiceContainer
    @Environment(\.dismiss) private var dismiss

    let backend: LLMBackend
    let existing: APIProfile?

    @State private var name: String
    @State private var model: String
    @State private var baseURL: String
    @State private var apiKey: String

    @State private var fetchedModels: [String] = []
    @State private var fetchPhase: FetchPhase = .idle
    @State private var fetchTask: Task<Void, Never>?
    @State private var revealKey = false

    enum FetchPhase: Equatable { case idle, loading, loaded(Int), failed(String) }

    init(newFrom module: AIModule) {
        self.backend = module.backend
        self.existing = nil
        _name = State(initialValue: module.backend == .custom ? "" : module.name)
        _model = State(initialValue: "")     // "" = Automatic
        _baseURL = State(initialValue: "")
        _apiKey = State(initialValue: "")
    }

    init(editing profile: APIProfile) {
        self.backend = profile.backend
        self.existing = profile
        _name = State(initialValue: profile.name)
        _model = State(initialValue: profile.model)
        _baseURL = State(initialValue: profile.baseURL)
        _apiKey = State(initialValue: KeychainService.loadSecret(account: profile.keychainAccount) ?? "")
    }

    private var suggestions: [String] { AIModuleCatalog.suggestedModels(for: backend) }
    private var modelOptions: [String] { fetchedModels.isEmpty ? suggestions : fetchedModels }

    /// A short, provider-specific tip on which model to pick for good corrections.
    private var modelRecommendation: String? {
        switch backend {
        case .groq:
            return "For accurate corrections and grammar rules, pick openai/gpt-oss-120b. On Groq's free tier that's about 80–100 corrections a day at no cost — plenty for everyday use. If you ever hit the limit, qwen/qwen3.6-27b is a faster, lighter alternative."
        case .cerebras:
            return "Pick gpt-oss-120b or qwen-3-235b for accuracy (llama-3.3-70b was retired in Feb 2026 — don't use it). Cerebras is extremely fast with a generous free tier — a strong, fully independent failover next to Groq or Gemini."
        case .gemini:
            return "gemini-3-flash is the best free pick: strong reasoning, 1,500 requests a day. Avoid the -pro models (tiny free limits) and flash-lite (weaker on hard cases)."
        default:
            return nil
        }
    }

    /// The OpenAI-compatible base URL to fetch models from (nil if unavailable).
    private var fetchBaseURL: String? {
        if backend == .custom { return baseURL.isEmpty ? nil : baseURL }
        return backend.apiBaseURL?.absoluteString
    }
    private var canFetch: Bool { !apiKey.isEmpty && fetchBaseURL != nil }
    private var canSave: Bool {
        guard !apiKey.isEmpty else { return false }
        if backend == .custom {
            return !baseURL.isEmpty && (!model.isEmpty || !fetchedModels.isEmpty)
        }
        return true   // "" = Automatic is valid for known providers
    }

    var body: some View {
        Form {
            Section("Profile") {
                TextField("Profile name", text: $name)
                if backend == .custom {
                    TextField("Base URL (e.g. https://api.example.com/v1)", text: $baseURL)
                }
            }

            Section("API key") {
                if backend.hasFreeTier {
                    Label("Free tier — no credit card required", systemImage: "gift.fill")
                        .font(.caption).foregroundStyle(.green)
                }
                if let url = backend.apiKeyURL {
                    Link(destination: url) {
                        Label(backend.hasFreeTier ? "Get a free API key" : "Get an API key",
                              systemImage: "arrow.up.right.square")
                    }
                    .font(.caption)
                }
                HStack(spacing: 8) {
                    Group {
                        if revealKey {
                            TextField("\(backend.displayName) API key", text: $apiKey)
                        } else {
                            SecureField("\(backend.displayName) API key", text: $apiKey)
                        }
                    }
                    Button { revealKey.toggle() } label: {
                        Image(systemName: revealKey ? "eye.slash" : "eye")
                    }
                    .buttonStyle(.plain).foregroundStyle(.secondary)
                    .help(revealKey ? "Hide key" : "Show key")
                }
            }

            Section("Model") {
                if canFetch {
                    HStack(spacing: 10) {
                        Button { fetchModels() } label: {
                            Label("Fetch available models", systemImage: "arrow.triangle.2.circlepath")
                        }
                        .disabled(fetchPhase == .loading)
                        fetchStatus
                        Spacer()
                    }
                }
                Picker("Model", selection: $model) {
                    Text("Automatic").tag("")
                    ForEach(modelOptions, id: \.self) { Text($0).tag($0) }
                    if !model.isEmpty && !modelOptions.contains(model) {
                        Text(model).tag(model)
                    }
                }
                .pickerStyle(.menu)
                TextField("Or type a model id", text: $model)
                if model.isEmpty {
                    Text("Automatic: uses the provider's default model.")
                        .rowHint()
                }
                if let rec = modelRecommendation {
                    Label { Text(rec) } icon: { Image(systemName: "sparkles") }
                        .rowHint()
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Section {
                HStack {
                    Button("Save") { save(connect: false) }
                        .disabled(!canSave)
                    Spacer()
                    Button("Save & Connect") { save(connect: true) }
                        .buttonStyle(.borderedProminent)
                        .disabled(!canSave)
                }
            }
        }
        .formStyle(.grouped)
        .onAppear { if canFetch && fetchedModels.isEmpty { fetchModels() } }
        .onDisappear { fetchTask?.cancel() }
    }

    @ViewBuilder
    private var fetchStatus: some View {
        switch fetchPhase {
        case .idle:
            EmptyView()
        case .loading:
            HStack(spacing: 6) {
                CardSpinner()
                Text("Loading…").rowHint()
            }
        case .loaded(let n):
            Label("\(n) models", systemImage: "checkmark.circle.fill")
                .font(.caption).foregroundStyle(.green)
        case .failed(let message):
            Label(message, systemImage: "exclamationmark.triangle")
                .font(.caption).foregroundStyle(.orange)
        }
    }

    private func fetchModels() {
        guard let urlString = fetchBaseURL else { return }
        fetchTask?.cancel()
        fetchPhase = .loading
        let key = apiKey
        fetchTask = Task {
            do {
                let ids = try await ModelListFetcher.fetchModels(baseURLString: urlString, apiKey: key)
                if Task.isCancelled { return }
                fetchedModels = ids
                fetchPhase = .loaded(ids.count)
            } catch {
                if Task.isCancelled { return }
                fetchPhase = .failed((error as? LLMError)?.errorDescription ?? error.localizedDescription)
            }
        }
    }

    private func save(connect: Bool) {
        // Resolve "Automatic" for a custom endpoint to the first fetched model
        // (known providers resolve "" to their default at call time).
        var finalModel = model
        if finalModel.isEmpty && backend == .custom { finalModel = fetchedModels.first ?? "" }

        var profile = existing ?? APIProfile(name: name, backend: backend, model: finalModel, baseURL: baseURL)
        profile.name = name.isEmpty ? backend.displayName : name
        profile.model = finalModel
        profile.baseURL = baseURL
        services.preferences.upsertProfile(profile, apiKey: apiKey)
        if connect { services.preferences.connect(profile) }
        dismiss()
    }
}

// MARK: - Inline profile editor (expands under a connection card)

/// A compact editor shown BELOW a connection card (chevron disclosure) so the user
/// tweaks a profile — usually just the model — without leaving the page. Cancel
/// closes it with no change; Save (or Save & Connect) applies and closes.
struct InlineProfileEditor: View {
    @EnvironmentObject var services: ServiceContainer
    let backend: LLMBackend
    let existing: APIProfile?          // nil = creating a new connection
    let onDone: () -> Void

    @State private var name: String
    @State private var model: String
    @State private var baseURL: String
    @State private var apiKey: String
    @State private var fetchedModels: [String] = []
    @State private var fetchPhase: ProfileEditorView.FetchPhase = .idle
    @State private var fetchTask: Task<Void, Never>?
    @State private var revealKey = false

    /// Edit an existing connection.
    init(profile: APIProfile, onDone: @escaping () -> Void) {
        self.backend = profile.backend
        self.existing = profile
        self.onDone = onDone
        _name = State(initialValue: profile.name)
        _model = State(initialValue: profile.model)
        _baseURL = State(initialValue: profile.baseURL)
        _apiKey = State(initialValue: KeychainService.loadSecret(account: profile.keychainAccount) ?? "")
    }

    /// Create a NEW connection from a provider template.
    init(newFrom module: AIModule, onDone: @escaping () -> Void) {
        self.backend = module.backend
        self.existing = nil
        self.onDone = onDone
        _name = State(initialValue: module.backend == .custom ? "" : module.name)
        _model = State(initialValue: "")
        _baseURL = State(initialValue: "")
        _apiKey = State(initialValue: "")
    }
    private var suggestions: [String] { AIModuleCatalog.suggestedModels(for: backend) }
    private var modelOptions: [String] { fetchedModels.isEmpty ? suggestions : fetchedModels }
    private var fetchBaseURL: String? {
        backend == .custom ? (baseURL.isEmpty ? nil : baseURL) : backend.apiBaseURL?.absoluteString
    }
    private var canFetch: Bool { !apiKey.isEmpty && fetchBaseURL != nil }
    private var canSave: Bool {
        guard !apiKey.isEmpty else { return false }
        if backend == .custom { return !baseURL.isEmpty && (!model.isEmpty || !fetchedModels.isEmpty) }
        return true
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            labeled("Profile name") {
                TextField("", text: $name).textFieldStyle(.roundedBorder)
            }
            if backend == .custom {
                labeled("Base URL") {
                    TextField("https://api.example.com/v1", text: $baseURL).textFieldStyle(.roundedBorder)
                }
            }
            labeled("API key") {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Group {
                            if revealKey {
                                TextField("\(backend.displayName) API key", text: $apiKey)
                            } else {
                                SecureField("\(backend.displayName) API key", text: $apiKey)
                            }
                        }
                        .textFieldStyle(.roundedBorder)
                        Button { revealKey.toggle() } label: {
                            Image(systemName: revealKey ? "eye.slash" : "eye")
                        }
                        .buttonStyle(.plain).foregroundStyle(.secondary)
                        .help(revealKey ? "Hide key" : "Show key")
                    }
                    if let url = backend.apiKeyURL {
                        Link(destination: url) {
                            Label(backend.hasFreeTier ? "Get a free API key" : "Get an API key",
                                  systemImage: "arrow.up.right.square")
                        }.font(.caption)
                    }
                }
            }
            labeled("Model") {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 10) {
                        if canFetch {
                            Button { fetchModels() } label: {
                                Label("Fetch models", systemImage: "arrow.triangle.2.circlepath")
                            }
                            .controlSize(.small).disabled(fetchPhase == .loading)
                        }
                        fetchStatus
                        Spacer()
                    }
                    Picker("", selection: $model) {
                        Text("Automatic").tag("")
                        ForEach(modelOptions, id: \.self) { Text($0).tag($0) }
                        if !model.isEmpty && !modelOptions.contains(model) { Text(model).tag(model) }
                    }
                    .labelsHidden().pickerStyle(.menu)
                    TextField("Or type a model id", text: $model).textFieldStyle(.roundedBorder)
                }
            }
            HStack {
                Button("Cancel") { onDone() }
                Spacer()
                Button("Save") { save(connect: false) }.disabled(!canSave)
                Button("Save & Connect") { save(connect: true) }
                    .buttonStyle(.borderedProminent).disabled(!canSave)
            }
            .padding(.top, 2)
        }
        .padding(14)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.accentColor.opacity(0.25)))
        .onAppear { if canFetch && fetchedModels.isEmpty { fetchModels() } }
        .onDisappear { fetchTask?.cancel() }
    }

    private func labeled<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            content()
        }
    }

    @ViewBuilder private var fetchStatus: some View {
        switch fetchPhase {
        case .idle: EmptyView()
        case .loading:
            HStack(spacing: 6) { CardSpinner(); Text("Loading…").rowHint() }
        case .loaded(let n):
            Label("\(n) models", systemImage: "checkmark.circle.fill").font(.caption).foregroundStyle(.green)
        case .failed(let m):
            Label(m, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.orange)
        }
    }

    private func fetchModels() {
        guard let urlString = fetchBaseURL else { return }
        fetchTask?.cancel()
        fetchPhase = .loading
        let key = apiKey
        fetchTask = Task {
            do {
                let ids = try await ModelListFetcher.fetchModels(baseURLString: urlString, apiKey: key)
                if Task.isCancelled { return }
                fetchedModels = ids
                fetchPhase = .loaded(ids.count)
            } catch {
                if Task.isCancelled { return }
                fetchPhase = .failed((error as? LLMError)?.errorDescription ?? error.localizedDescription)
            }
        }
    }

    private func save(connect: Bool) {
        var finalModel = model
        if finalModel.isEmpty && backend == .custom { finalModel = fetchedModels.first ?? "" }
        var updated = existing ?? APIProfile(name: name, backend: backend, model: finalModel, baseURL: baseURL)
        updated.name = name.isEmpty ? backend.displayName : name
        updated.model = finalModel
        updated.baseURL = baseURL
        // Aucun matériel de clé dans les logs (persistés en clair + joints aux
        // rapports de bug) : on ne note que la présence d'une clé.
        GramatixLog.log("api", "editForm save(connect: \(connect)): existing=\(existing.map { String($0.id.uuidString.prefix(8)) } ?? "nil (NEW)") → id=\(updated.id.uuidString.prefix(8)) model=\(finalModel) key=\(apiKey.isEmpty ? "empty" : "provided")")
        services.preferences.upsertProfile(updated, apiKey: apiKey)
        if connect { services.preferences.connect(updated) }
        onDone()
    }
}

// MARK: - Small tag chip (shared)

struct TagChip: View {
    let text: String
    var color: Color = .secondary
    var body: some View {
        Text(text)
            .font(.caption2.weight(.medium))
            .padding(.horizontal, 7).padding(.vertical, 2)
            .background(color.opacity(0.15), in: Capsule())
            .foregroundStyle(color)
    }
}
