//
//  FeatureBoardView.swift
//  Grammatix
//
//  L'ONGLET FEATURE, VERSION MACOS.
//
//  Portée de `KVMGo/Feature/FeatureRequests.swift`, avec ce que macOS change :
//
//    • La page vit dans la fenêtre des réglages, dans `SectionPage` comme
//      toutes les autres sections. Pas de barre de navigation, pas de titre
//      redessiné : il est déjà dans la barre d'outils.
//    • Pas de tirage vers le bas pour relire : un bouton Actualiser, qui est ce
//      qu'on cherche sur un Mac.
//    • Les quatre onglets de statut ne se partagent plus la largeur de force :
//      une fenêtre de Mac en a assez pour une rangée de pastilles qui se lisent.
//    • Pas de vibration, pas de traduction par appui long : deux gestes qui
//      n'existent pas ici.
//
//  REMPLACE `UI/Settings/FeatureRequestView.swift` (retiré le 05/12), qui
//  affichait le tableau LOCAL : chacun voyait le sien, personne ne pouvait
//  voter pour l'idée d'un autre.
//

import SwiftUI

struct FeatureBoardView: View {

    @ObservedObject private var store = FeatureBoardStore.shared

    @State private var tab: FeatureStatus = .idea
    @State private var sort: FeatureSort = .top
    @State private var mineOnly = false

    @State private var composing = false
    @State private var renaming = false
    @State private var draftHandle = ""
    @State private var handleRefused = false
    @State private var handle = ""

    @State private var reporting: FeatureRequest?
    @State private var takingBack: FeatureRequest?

    // Les éditeurs de l'admin.
    @State private var answering: FeatureRequest?
    @State private var versioning: FeatureRequest?
    @State private var merging: FeatureRequest?
    @State private var draft = ""
    @State private var showingFlags = false
    @State private var opened: FeatureRequest?

    var body: some View {
        SectionPage(subtitle: bt(BoardPhrase.featureBlurb)) {
            notices
            controls
            statusTabs
            list
            footer
        }
        .onAppear { handle = BoardHandle.current }
        .task {
            await store.refresh()
            if store.isAdmin { store.markAdminSeen() }
            store.markRepliesSeen()
        }
        .sheet(isPresented: $composing) { FeatureComposerSheet() }
        .sheet(item: $opened) { request in FeatureDiscussionSheet(requestID: request.id) }
        .sheet(item: $merging) { request in FeatureMergeSheet(source: request) }
        .sheet(isPresented: $showingFlags) { FeatureFlagsSheet() }
        .alert(bt(BoardPhrase.yourName), isPresented: $renaming) {
            TextField(bt(BoardPhrase.yourName), text: $draftHandle)
            Button(bt(BoardPhrase.cancel), role: .cancel) {}
            Button(bt(BoardPhrase.save)) {
                handleRefused = !BoardHandle.rename(to: draftHandle)
                handle = BoardHandle.current
            }
        } message: {
            Text(bt(BoardPhrase.yourNameHint))
        }
        .alert(bt(BoardPhrase.nameRefused), isPresented: $handleRefused) {
            Button("OK", role: .cancel) {}
        }
        .confirmationDialog(bt(BoardPhrase.reportWhy),
                            isPresented: Binding(get: { reporting != nil },
                                                 set: { if !$0 { reporting = nil } }),
                            titleVisibility: .visible) {
            if let request = reporting {
                ForEach([BoardPhrase.reasonOffensive, BoardPhrase.reasonSpam, BoardPhrase.reasonOther],
                        id: \.en) { reason in
                    Button(bt(reason)) {
                        Task { await store.report(request, reason: reason.en) }
                        reporting = nil
                    }
                }
            }
            Button(bt(BoardPhrase.cancel), role: .cancel) { reporting = nil }
        } message: {
            Text(bt(BoardPhrase.reportHint))
        }
        .confirmationDialog(takingBack.map {
                                bt(store.canDelete($0) ? BoardPhrase.deleteAsk : BoardPhrase.unsignAsk)
                            } ?? "",
                            isPresented: Binding(get: { takingBack != nil },
                                                 set: { if !$0 { takingBack = nil } }),
                            titleVisibility: .visible) {
            if let request = takingBack {
                let outright = store.canDelete(request)
                Button(bt(outright ? BoardPhrase.deleteMine : BoardPhrase.unsignMine),
                       role: .destructive) {
                    Task { outright ? await store.delete(request) : await store.unsign(request) }
                    takingBack = nil
                }
            }
            Button(bt(BoardPhrase.cancel), role: .cancel) { takingBack = nil }
        } message: {
            if let request = takingBack {
                Text(bt(store.canDelete(request) ? BoardPhrase.deleteHint : BoardPhrase.unsignHint))
            }
        }
        .alert(bt(BoardPhrase.answer), isPresented: Binding(get: { answering != nil },
                                                            set: { if !$0 { answering = nil } })) {
            TextField(bt(BoardPhrase.answer), text: $draft)
            Button(bt(BoardPhrase.cancel), role: .cancel) { answering = nil }
            Button(bt(BoardPhrase.save)) {
                if let request = answering { Task { await store.decide(request, answer: draft) } }
                answering = nil
            }
        }
        .alert(bt(BoardPhrase.shippedIn), isPresented: Binding(get: { versioning != nil },
                                                               set: { if !$0 { versioning = nil } })) {
            TextField("1.1", text: $draft)
            Button(bt(BoardPhrase.cancel), role: .cancel) { versioning = nil }
            Button(bt(BoardPhrase.save)) {
                if let request = versioning { Task { await store.decide(request, version: draft) } }
                versioning = nil
            }
        }
    }

    // MARK: Ce qu'il faut savoir avant de lire

    @ViewBuilder
    private var notices: some View {
        if !store.canPost || store.problem != nil || (store.isAdmin && !store.flags.isEmpty) {
            VStack(alignment: .leading, spacing: 8) {
                if !store.canPost, !store.loading {
                    Label(bt(BoardPhrase.signIn), systemImage: "icloud.slash")
                }
                if let problem = store.problem {
                    Label(problem, systemImage: "exclamationmark.triangle")
                }
                if store.isAdmin, !store.flags.isEmpty {
                    Button {
                        showingFlags = true
                    } label: {
                        Label("\(bt(BoardPhrase.reportsInbox)) (\(store.flags.count))", systemImage: "flag")
                    }
                }
            }
            .font(.system(size: 12.5))
            .foregroundStyle(BoardStyle.dim)
        }
    }

    // MARK: Le pseudo, l'ordre, et le bouton qui compte

    private var controls: some View {
        HStack(spacing: 14) {
            Button {
                draftHandle = handle
                renaming = true
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "person.crop.circle")
                    Text(bt(BoardPhrase.postingAs))
                        .foregroundStyle(BoardStyle.dim)
                    Text(handle).fontWeight(.semibold)
                    Image(systemName: "pencil").font(.system(size: 9))
                }
                .font(.system(size: 12))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(BoardStyle.dim)
            .help(bt(BoardPhrase.yourNameHint))

            Spacer(minLength: 8)

            if store.loading { CardSpinner() }

            Button {
                Task { await store.refresh() }
            } label: {
                Image(systemName: "arrow.clockwise")
            }
            .buttonStyle(.borderless)
            .help(bt(BoardPhrase.refresh))

            Button {
                composing = true
            } label: {
                Label(bt(BoardPhrase.suggest), systemImage: "plus")
            }
            .buttonStyle(.borderedProminent)
            .disabled(!store.canPost)
        }
    }

    // MARK: Les quatre onglets, puis l'ordre

    private var statusTabs: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                ForEach(FeatureStatus.allCases) { status in
                    chip(status)
                }
                Spacer(minLength: 0)
            }

            HStack(spacing: 16) {
                ForEach(FeatureSort.allCases) { option in
                    word(bt(option.title), on: sort == option && !mineOnly) {
                        sort = option
                        mineOnly = false
                    }
                }
                word(bt(BoardPhrase.mine), on: mineOnly) { mineOnly.toggle() }
                Spacer(minLength: 0)
            }
        }
    }

    private func word(_ title: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button {
            withAnimation(.snappy(duration: 0.18)) { action() }
        } label: {
            Text(title)
                .font(.system(size: 12.5, weight: on ? .semibold : .regular))
                .foregroundStyle(on ? BoardStyle.ink : BoardStyle.faint)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func chip(_ status: FeatureStatus) -> some View {
        let on = tab == status
        return Button {
            withAnimation(.snappy(duration: 0.18)) { tab = status }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: status.symbol).font(.system(size: 10.5, weight: .medium))
                Text(bt(status.tab)).font(.system(size: 12, weight: on ? .semibold : .regular))
                Text("\(store.count(status))")
                    .font(.system(size: 11, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(on ? status.tint : BoardStyle.faint)
            }
            .foregroundStyle(on ? BoardStyle.ink : BoardStyle.dim)
            .padding(.horizontal, 11)
            .frame(height: 28)
            .background(on ? status.tint.opacity(0.16) : Color.primary.opacity(0.05), in: Capsule())
            .overlay(Capsule().stroke(on ? status.tint.opacity(0.45) : .clear, lineWidth: 1))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(bt(status.tab)), \(store.count(status))")
    }

    // MARK: La liste

    @ViewBuilder
    private var list: some View {
        let rows = store.list(sort: sort, status: tab, mineOnly: mineOnly)
        if rows.isEmpty {
            empty
        } else {
            LazyVStack(spacing: 10) {
                ForEach(rows) { request in card(request) }
            }
        }
    }

    private var empty: some View {
        VStack(spacing: 8) {
            Image(systemName: tab.symbol)
                .font(.system(size: 22, weight: .medium))
                .foregroundStyle(BoardStyle.faint)
            Text(bt(tab == .idea ? BoardPhrase.none : BoardPhrase.noneHere))
                .font(.system(size: 13))
                .foregroundStyle(BoardStyle.faint)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 54)
    }

    /// Le code source et la licence : sur une application libre, c'est le vrai
    /// contact, et il dit plus qu'une page de conditions.
    private var footer: some View {
        HStack(spacing: 8) {
            Link(bt(BoardPhrase.sourceCode), destination: BoardLinks.repo)
            Text(verbatim: "·").foregroundStyle(BoardStyle.faint)
            Link(bt(BoardPhrase.licence), destination: BoardLinks.licence)
        }
        .font(.system(size: 11.5, weight: .medium))
        .foregroundStyle(BoardStyle.dim)
        .frame(maxWidth: .infinity)
        .padding(.top, 10)
    }

    private func card(_ request: FeatureRequest) -> some View {
        HStack(alignment: .top, spacing: 14) {
            voteColumn(request)

            Button {
                opened = request
            } label: {
                VStack(alignment: .leading, spacing: 5) {
                    Text(request.title)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(BoardStyle.ink)
                        .fixedSize(horizontal: false, vertical: true)

                    if !request.detail.isEmpty {
                        Text(request.detail)
                            .font(.system(size: 12.5))
                            .foregroundStyle(BoardStyle.dim)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    // La réponse d'Emm, mise à part par un filet plutôt que par
                    // une couleur : elle n'a pas à crier pour se distinguer.
                    if !request.answer.isEmpty {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(bt(BoardPhrase.grammatixSays))
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(BoardStyle.dim)
                            Text(request.answer)
                                .font(.system(size: 12.5))
                                .foregroundStyle(BoardStyle.ink)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(.leading, 10)
                        .overlay(alignment: .leading) {
                            Rectangle().fill(BoardStyle.hairline).frame(width: 2)
                        }
                        .padding(.top, 2)
                    }

                    HStack(spacing: 7) {
                        if request.pinned > 0 {
                            Image(systemName: "pin.fill")
                                .font(.system(size: 9, weight: .semibold))
                                .rotationEffect(.degrees(45))
                                .foregroundStyle(BoardStyle.dim)
                                .accessibilityLabel(bt(BoardPhrase.pinnedLabel))
                        }
                        badge(request)
                        Text(request.author.isEmpty ? bt(BoardPhrase.anonymous) : request.author)
                            .lineLimit(1)
                        if request.isOfficial { FeatureSeal() }
                        Text(verbatim: "·")
                        Text(boardAge(request.posted))
                        if request.comments > 0 {
                            Text(verbatim: "·")
                            HStack(spacing: 3) {
                                Image(systemName: "bubble.left").font(.system(size: 10))
                                Text("\(request.comments)").monospacedDigit()
                            }
                        }
                    }
                    .font(.system(size: 11.5))
                    .foregroundStyle(BoardStyle.faint)
                    .padding(.top, 2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            menu(request)
        }
        .padding(14)
        .boardCard(16)
        .contextMenu { menuItems(request) }
    }

    /// Le compte au dessus de la flèche plutôt qu'à côté : la colonne garde la
    /// même largeur à un vote et à trois chiffres, et les cartes un bord gauche.
    private func voteColumn(_ request: FeatureRequest) -> some View {
        Button {
            Task { await store.vote(request) }
        } label: {
            VStack(spacing: 1) {
                Image(systemName: "chevron.up")
                    .font(.system(size: 11, weight: .bold))
                Text("\(request.votes)")
                    .font(.system(size: 14, weight: .bold))
                    .monospacedDigit()
                    .contentTransition(.numericText(value: Double(request.votes)))
            }
            .foregroundStyle(request.voted ? Color.accentColor : BoardStyle.dim)
            .frame(width: 42)
            .frame(maxHeight: .infinity)
            .background(request.voted ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.05),
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(request.voted ? Color.accentColor.opacity(0.35) : .clear, lineWidth: 1))
            .contentShape(Rectangle())
            .animation(.snappy(duration: 0.18), value: request.voted)
        }
        .buttonStyle(.plain)
        .disabled(!store.canPost)
        .help(request.voted ? bt(BoardPhrase.removeVote) : bt(BoardPhrase.voteThis))
        .accessibilityLabel("\(request.votes) \(bt(BoardPhrase.votes))")
    }

    /// Sur un Mac, un menu se voit : trois points au bord de la carte, et le
    /// même contenu au clic droit.
    private func menu(_ request: FeatureRequest) -> some View {
        Menu {
            menuItems(request)
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(BoardStyle.faint)
                .frame(width: 24, height: 24)
                .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
    }

    @ViewBuilder
    private func menuItems(_ request: FeatureRequest) -> some View {
        Button {
            opened = request
        } label: { Label(bt(BoardPhrase.discussion), systemImage: "bubble.left.and.bubble.right") }

        if request.isMine {
            if store.canDelete(request) || !request.author.isEmpty {
                Button(role: .destructive) {
                    takingBack = request
                } label: {
                    Label(bt(store.canDelete(request) ? BoardPhrase.deleteMine : BoardPhrase.unsignMine),
                          systemImage: store.canDelete(request) ? "trash" : "person.crop.circle.badge.minus")
                }
            }
        } else {
            Button { reporting = request } label: {
                Label(bt(BoardPhrase.reportIt), systemImage: "flag")
            }
            Button { store.block(request) } label: {
                Label(bt(BoardPhrase.block), systemImage: "person.crop.circle.badge.xmark")
            }
        }

        if store.isAdmin {
            Divider()
            Menu(bt(BoardPhrase.setStatus)) {
                ForEach(FeatureStatus.allCases) { status in
                    Button {
                        Task { await store.decide(request, status: status) }
                    } label: { Label(bt(status.badge), systemImage: status.symbol) }
                }
            }
            Button {
                draft = request.answer
                answering = request
            } label: { Label(bt(BoardPhrase.answer), systemImage: "text.bubble") }
            Button {
                draft = request.version
                versioning = request
            } label: { Label(bt(BoardPhrase.shippedIn), systemImage: "shippingbox") }
            Button {
                Task { await store.decide(request, pin: request.pinned == 0) }
            } label: {
                Label(bt(request.pinned == 0 ? BoardPhrase.pinForAll : BoardPhrase.unpinForAll),
                      systemImage: request.pinned == 0 ? "pin" : "pin.slash")
            }
            Button { merging = request } label: {
                Label(bt(BoardPhrase.merge), systemImage: "arrow.triangle.merge")
            }
            Button(role: .destructive) {
                Task { await store.remove(request) }
            } label: { Label(bt(BoardPhrase.removeForAll), systemImage: "trash") }
        }
    }

    /// Le statut, et où elle est arrivée une fois faite.
    private func badge(_ request: FeatureRequest) -> some View {
        HStack(spacing: 4) {
            Image(systemName: request.status.symbol).font(.system(size: 9, weight: .semibold))
            Text(request.status == .done && !request.version.isEmpty
                 ? bt(BoardPhrase.arrivedIn).replacingOccurrences(of: "{v}", with: request.version)
                 : bt(request.status.badge))
                .font(.system(size: 10.5, weight: .semibold))
        }
        .foregroundStyle(request.status.tint)
        .padding(.horizontal, 7)
        .frame(height: 19)
        .background(request.status.tint.opacity(0.14), in: Capsule())
    }
}

/// Le sceau de Grammatix, à côté de ce que le compte d'Emm a écrit.
struct FeatureSeal: View {
    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: "checkmark.seal.fill").font(.system(size: 9.5, weight: .semibold))
            Text(verbatim: "Grammatix").font(.system(size: 10.5, weight: .semibold))
        }
        .foregroundStyle(BoardStyle.ink)
        .accessibilityLabel(bt(BoardPhrase.officialLabel))
    }
}

// MARK: - Le gabarit des feuilles

/// Toutes les feuilles de ces deux onglets ont le même cadre : un titre, une
/// croix, une largeur. Une seule structure, pour qu'elles ne divergent jamais.
struct BoardSheet<Content: View>: View {
    let title: String
    var width: CGFloat = 520
    var height: CGFloat = 520
    @ViewBuilder var content: () -> Content
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(title).font(.system(size: 15, weight: .semibold))
                Spacer()
                Button { dismiss() } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(BoardStyle.dim)
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.cancelAction)
                .accessibilityLabel(bt(BoardPhrase.close))
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
            Divider().overlay(BoardStyle.hairline)
            content()
        }
        .frame(width: width, height: height)
    }
}

// MARK: - En écrire une

struct FeatureComposerSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var store = FeatureBoardStore.shared

    @State private var title = ""
    @State private var detail = ""
    @State private var sending = false
    @State private var refusal: String?
    @State private var agreed = BoardRules.accepted

    private var ready: Bool {
        title.trimmingCharacters(in: .whitespacesAndNewlines).count >= 4 && !sending
    }

    var body: some View {
        BoardSheet(title: bt(BoardPhrase.suggest), width: 540, height: 560) {
            if agreed { form } else { rules }
        }
    }

    /// Les règles, acceptées une fois, avant la première demande. Un tableau
    /// partagé le demande, et le dire après coup ne vaut rien.
    private var rules: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(bt(BoardPhrase.rulesTitle))
                .font(.system(size: 15, weight: .semibold))
            Text(bt(BoardPhrase.rulesBody))
                .font(.system(size: 13))
                .foregroundStyle(BoardStyle.dim)
                .fixedSize(horizontal: false, vertical: true)
            Link(bt(BoardPhrase.licence), destination: BoardLinks.licence)
                .font(.system(size: 12.5, weight: .medium))
            Spacer(minLength: 0)
            HStack {
                Spacer()
                Button(bt(BoardPhrase.agree)) {
                    BoardRules.accepted = true
                    withAnimation(.snappy(duration: 0.18)) { agreed = true }
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
    }

    private var form: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    field(bt(BoardPhrase.oneLine)) {
                        TextField(bt(BoardPhrase.titlePlaceholder), text: $title, axis: .vertical)
                            .lineLimit(1...3)
                    }

                    // Avant qu'un second exemplaire du même souhait parte : ceux
                    // qui sont déjà là, avec un vote à un clic.
                    let alike = store.similar(to: title)
                    if !alike.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(bt(BoardPhrase.alreadyAsked).uppercased())
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(BoardStyle.faint)
                            ForEach(alike) { request in
                                HStack(spacing: 10) {
                                    Text(request.title)
                                        .font(.system(size: 12.5))
                                        .lineLimit(2)
                                    Spacer(minLength: 8)
                                    Button(request.voted ? bt(BoardPhrase.voted) : bt(BoardPhrase.voteThis)) {
                                        if !request.voted { Task { await store.vote(request) } }
                                        dismiss()
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                }
                            }
                        }
                    }

                    field(bt(BoardPhrase.whyLabel)) {
                        TextField(bt(BoardPhrase.detailPlaceholder), text: $detail, axis: .vertical)
                            .lineLimit(3...8)
                    }

                    if let refusal {
                        Label(refusal, systemImage: "exclamationmark.triangle")
                            .font(.system(size: 12))
                            .foregroundStyle(BoardStyle.dim)
                    }

                    Text(bt(BoardPhrase.composerHint))
                        .font(.system(size: 11.5))
                        .foregroundStyle(BoardStyle.faint)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(20)
            }
            Divider().overlay(BoardStyle.hairline)
            HStack {
                if sending { CardSpinner() }
                Spacer()
                Button(bt(BoardPhrase.cancel)) { dismiss() }
                Button(bt(BoardPhrase.post)) {
                    sending = true
                    Task {
                        let why = await store.submit(title: title, detail: detail)
                        sending = false
                        if let why { refusal = why } else { dismiss() }
                    }
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(!ready)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
        }
    }

    private func field<Content: View>(_ label: String,
                                      @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label.uppercased())
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(BoardStyle.faint)
            content()
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .padding(.horizontal, 10)
                .padding(.vertical, 9)
                .boardCard(10)
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(BoardStyle.hairline, lineWidth: 1))
        }
    }
}

// MARK: - La discussion d'une demande

/// UNE DEMANDE OUVERTE, ET CE QU'ON EN DIT. La demande en haut, telle que sur
/// sa carte, avec son vote ; dessous les commentaires du plus ancien au plus
/// récent, comme une conversation se lit ; en bas le champ d'écriture.
struct FeatureDiscussionSheet: View {
    let requestID: String
    @ObservedObject private var store = FeatureBoardStore.shared

    @State private var text = ""
    @State private var sending = false
    @State private var refusal: String?
    @State private var agreed = BoardRules.accepted
    @State private var reporting: FeatureComment?

    private var request: FeatureRequest? { store.requests.first { $0.id == requestID } }
    private var said: [FeatureComment] { store.comments[requestID] ?? [] }
    private var ready: Bool {
        text.trimmingCharacters(in: .whitespacesAndNewlines).count >= 2 && !sending && store.canPost
    }

    var body: some View {
        BoardSheet(title: bt(BoardPhrase.discussion), width: 560, height: 600) {
            VStack(spacing: 0) {
                ScrollViewReader { reader in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 18) {
                            if let request { head(request) } else {
                                Text(bt(BoardPhrase.goneAlready))
                                    .font(.system(size: 13))
                                    .foregroundStyle(BoardStyle.faint)
                            }
                            Divider().overlay(BoardStyle.hairline)
                            if said.isEmpty {
                                Text(bt(BoardPhrase.noComments))
                                    .font(.system(size: 13))
                                    .foregroundStyle(BoardStyle.faint)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 24)
                            } else {
                                VStack(alignment: .leading, spacing: 16) {
                                    ForEach(said) { c in row(c).id(c.id) }
                                }
                            }
                        }
                        .padding(20)
                    }
                    .onChange(of: said.count) { _, _ in
                        if let last = said.last {
                            withAnimation(.snappy(duration: 0.22)) { reader.scrollTo(last.id, anchor: .bottom) }
                        }
                    }
                }
                Divider().overlay(BoardStyle.hairline)
                composer
            }
        }
        .confirmationDialog(bt(BoardPhrase.reportCommentWhy),
                            isPresented: Binding(get: { reporting != nil },
                                                 set: { if !$0 { reporting = nil } }),
                            titleVisibility: .visible) {
            if let c = reporting {
                ForEach([BoardPhrase.reasonOffensive, BoardPhrase.reasonSpam, BoardPhrase.reasonOther],
                        id: \.en) { reason in
                    Button(bt(reason)) {
                        Task { await store.report(c, reason: reason.en) }
                        reporting = nil
                    }
                }
            }
            Button(bt(BoardPhrase.cancel), role: .cancel) { reporting = nil }
        } message: {
            Text(bt(BoardPhrase.reportHint))
        }
    }

    private func head(_ request: FeatureRequest) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(request.title)
                .font(.system(size: 16, weight: .semibold))
                .fixedSize(horizontal: false, vertical: true)
            if !request.detail.isEmpty {
                Text(request.detail)
                    .font(.system(size: 13))
                    .foregroundStyle(BoardStyle.dim)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !request.answer.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    Text(bt(BoardPhrase.grammatixSays))
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(BoardStyle.dim)
                    Text(request.answer)
                        .font(.system(size: 13))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.leading, 10)
                .overlay(alignment: .leading) {
                    Rectangle().fill(BoardStyle.hairline).frame(width: 2)
                }
            }
            HStack(spacing: 7) {
                Text(request.author.isEmpty ? bt(BoardPhrase.anonymous) : request.author)
                if request.isOfficial { FeatureSeal() }
                Text(verbatim: "·")
                Text(boardAge(request.posted))
                Spacer(minLength: 8)
                Button {
                    Task { await store.vote(request) }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.up").font(.system(size: 10, weight: .bold))
                        Text("\(request.votes)").font(.system(size: 12, weight: .semibold)).monospacedDigit()
                    }
                    .foregroundStyle(request.voted ? Color.accentColor : BoardStyle.dim)
                    .padding(.horizontal, 10)
                    .frame(height: 24)
                    .background(request.voted ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.05),
                                in: Capsule())
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .disabled(!store.canPost)
            }
            .font(.system(size: 11.5))
            .foregroundStyle(BoardStyle.faint)
        }
    }

    /// Un commentaire : qui, quand, puis ce qu'il dit. Pas de bulle : un fil se
    /// lit mieux en texte posé.
    private func row(_ c: FeatureComment) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Text(c.author.isEmpty ? bt(BoardPhrase.anonymous) : c.author)
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1)
                if c.isOfficial { FeatureSeal() }
                Text(verbatim: "·").foregroundStyle(BoardStyle.faint)
                Text(boardAge(c.posted)).foregroundStyle(BoardStyle.faint)
                Spacer(minLength: 8)
                Menu {
                    if c.isMine {
                        Button(role: .destructive) {
                            Task { await store.removeComment(c) }
                        } label: { Label(bt(BoardPhrase.deleteComment), systemImage: "trash") }
                    } else {
                        Button { reporting = c } label: {
                            Label(bt(BoardPhrase.reportIt), systemImage: "flag")
                        }
                        Button { store.block(c) } label: {
                            Label(bt(BoardPhrase.blockPerson), systemImage: "person.crop.circle.badge.xmark")
                        }
                        if store.isAdmin {
                            Divider()
                            Button(role: .destructive) {
                                Task { await store.removeComment(c) }
                            } label: { Label(bt(BoardPhrase.removeComment), systemImage: "trash") }
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(BoardStyle.faint)
                        .frame(width: 20, height: 18)
                        .contentShape(Rectangle())
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
            }
            .font(.system(size: 11.5))
            Text(c.text)
                .font(.system(size: 13))
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var composer: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let refusal {
                Label(refusal, systemImage: "exclamationmark.triangle")
                    .font(.system(size: 12))
                    .foregroundStyle(BoardStyle.dim)
            }
            if !store.canPost {
                Label(bt(BoardPhrase.signIn), systemImage: "icloud.slash")
                    .font(.system(size: 12))
                    .foregroundStyle(BoardStyle.dim)
            } else if !agreed {
                VStack(alignment: .leading, spacing: 8) {
                    Text(bt(BoardPhrase.rulesBody))
                        .font(.system(size: 11.5))
                        .foregroundStyle(BoardStyle.dim)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack {
                        Link(bt(BoardPhrase.licence), destination: BoardLinks.licence)
                            .font(.system(size: 12))
                        Spacer()
                        Button(bt(BoardPhrase.agree)) {
                            BoardRules.accepted = true
                            withAnimation(.snappy(duration: 0.18)) { agreed = true }
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    }
                }
            } else {
                HStack(alignment: .bottom, spacing: 8) {
                    TextField(bt(BoardPhrase.commentPlaceholder), text: $text, axis: .vertical)
                        .textFieldStyle(.plain)
                        .lineLimit(1...5)
                        .font(.system(size: 13))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .boardCard(10)
                        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .stroke(BoardStyle.hairline, lineWidth: 1))
                    Button {
                        sending = true
                        guard let request else { sending = false; return }
                        Task {
                            let why = await store.comment(on: request, text: text)
                            sending = false
                            withAnimation(.snappy(duration: 0.18)) { refusal = why }
                            if why == nil { text = "" }
                        }
                    } label: {
                        if sending { CardSpinner(size: 13) }
                        else { Image(systemName: "arrow.up").font(.system(size: 12, weight: .bold)) }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(!ready)
                    .keyboardShortcut(.defaultAction)
                    .accessibilityLabel(bt(BoardPhrase.post))
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
    }
}

// MARK: - Les écrans de l'admin

/// Où part un doublon : toutes les autres demandes, la plus voulue d'abord. Le
/// doublon quitte le tableau et ses votes rejoignent celle choisie.
struct FeatureMergeSheet: View {
    let source: FeatureRequest
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var store = FeatureBoardStore.shared

    var body: some View {
        BoardSheet(title: bt(BoardPhrase.merge), width: 520, height: 460) {
            ScrollView {
                VStack(spacing: 6) {
                    ForEach(store.requests.filter { $0.id != source.id }
                        .sorted { $0.votes > $1.votes }) { target in
                        Button {
                            Task { await store.decide(source, mergeInto: target.id) }
                            dismiss()
                        } label: {
                            HStack {
                                Text(target.title).font(.system(size: 13)).lineLimit(2)
                                Spacer(minLength: 8)
                                Text("\(target.votes)")
                                    .font(.system(size: 12)).monospacedDigit()
                                    .foregroundStyle(BoardStyle.faint)
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .boardCard(10)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(20)
            }
        }
    }
}

/// Ce que les gens ont signalé : retirer la demande pour tout le monde, ou la
/// garder et laisser partir le signalement.
struct FeatureFlagsSheet: View {
    @ObservedObject private var store = FeatureBoardStore.shared

    var body: some View {
        BoardSheet(title: bt(BoardPhrase.reportsInbox), width: 560, height: 500) {
            ScrollView {
                VStack(spacing: 10) {
                    ForEach(store.flags) { flag in
                        let request = store.requests.first { $0.id == flag.request }
                        let comment = flag.comment.isEmpty ? nil
                            : store.comments[flag.request]?.first { $0.id == flag.comment }
                        VStack(alignment: .leading, spacing: 6) {
                            Text(request?.title ?? bt(BoardPhrase.goneAlready))
                                .font(.system(size: 13, weight: .semibold))
                            if !flag.comment.isEmpty {
                                Text(comment.map { "\(bt(BoardPhrase.commentWord)) : « \($0.text) »" }
                                     ?? bt(BoardPhrase.commentGone))
                                    .font(.system(size: 12))
                                    .foregroundStyle(BoardStyle.dim)
                                    .lineLimit(4)
                            } else if let detail = request?.detail, !detail.isEmpty {
                                Text(detail)
                                    .font(.system(size: 12))
                                    .foregroundStyle(BoardStyle.faint)
                                    .lineLimit(4)
                            }
                            Text("\(flag.reason) · \(flag.sent.formatted(date: .abbreviated, time: .shortened))")
                                .font(.system(size: 11))
                                .foregroundStyle(BoardStyle.faint)
                            HStack(spacing: 10) {
                                if let comment {
                                    Button(bt(BoardPhrase.removeComment), role: .destructive) {
                                        Task { await store.removeComment(comment) }
                                    }
                                } else if flag.comment.isEmpty, let request {
                                    Button(bt(BoardPhrase.removeForAll), role: .destructive) {
                                        Task { await store.remove(request) }
                                    }
                                }
                                Button(bt(BoardPhrase.keepIt)) {
                                    Task { await store.dismiss(flag) }
                                }
                            }
                            .controlSize(.small)
                            .padding(.top, 2)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(14)
                        .boardCard(12)
                    }
                }
                .padding(20)
            }
        }
    }
}
