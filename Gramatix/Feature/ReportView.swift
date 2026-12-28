//
//  ReportView.swift
//  Gramatix
//
//  L'ONGLET SIGNALER, VERSION MACOS.
//
//  Portée de `KVMGo/Feature/ProblemReports.swift`. Trois différences avec iOS,
//  toutes voulues :
//
//    1. LE CHAMP D'ENVOI EST EN HAUT DE LA PAGE, PAS DERRIÈRE UN BOUTON. Sur
//       iPhone, l'écran est petit et une feuille est le seul endroit possible.
//       Ici la page est large : la première chose qu'on voit est l'endroit où
//       écrire, et la liste de ses signalements vient dessous. Un signalement
//       qui demande deux clics avant la première lettre n'est pas envoyé.
//
//    2. PAS DE PHOTO D'ÉCRAN. La joindre demanderait l'autorisation
//       d'enregistrement de l'écran, une permission de plus à expliquer pour
//       une application qui en demande déjà une (l'Accessibilité).
//
//    3. LE JOURNAL S'OUVRE DANS L'ÉDITEUR DU MAC, au lieu d'être affiché dans
//       une feuille : c'est un fichier texte, et le Mac a déjà ce qu'il faut
//       pour le lire et le chercher.
//
//  CE QUI EST PRIVÉ L'EST VRAIMENT. Un journal de Gramatix porte le texte
//  corrigé dans la journée. Les droits CloudKit du type `Rapport` ne laissent
//  lire une fiche qu'à son auteur et à l'Admin, et la case du journal est
//  cochable : on peut signaler sans l'envoyer.
//

import AppKit
import SwiftUI

struct ReportView: View {

    @ObservedObject private var store = ReportStore.shared

    @State private var text = ""
    /// LE JOURNAL NE QUITTE PLUS LA MACHINE DE QUELQU'UN D'AUTRE (28/12).
    ///
    /// Il portait le texte corrigé dans la journée. La case était cochable et
    /// l'écran disait ce qu'elle envoyait, mais emm a tranché plus net : seul
    /// son propre compte peut joindre un journal. Pour tous les autres, la
    /// case n'existe pas et rien de leur activité ne part.
    ///
    /// CE QUE ÇA COÛTE, ET C'EST ASSUMÉ : un signalement sans journal dit ce
    /// que la personne a vu, pas ce que l'application a fait. Il faudra plus
    /// d'allers-retours pour réparer. C'est le prix d'une règle simple à
    /// expliquer, et une règle simple se tient dans le temps.
    @State private var attachLog = false
    @State private var justSent = false
    @State private var opened: ProblemReport?
    @State private var showingInbox = false

    private var ready: Bool {
        text.trimmingCharacters(in: .whitespacesAndNewlines).count >= 4
            && !store.sending && store.signedIn
    }

    var body: some View {
        SectionPage(subtitle: bt(BoardPhrase.reportBlurb)) {
            composer
            if store.isAdmin { scopePicker }
            listSection
            footer
        }
        .task { await store.refresh() }
        .sheet(item: $opened) { report in ReportThreadSheet(reportID: report.id) }
    }

    // MARK: Écrire un signalement

    private var composer: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeading(bt(BoardPhrase.newReport))

            ZStack(alignment: .topLeading) {
                if text.isEmpty {
                    Text(bt(BoardPhrase.whatHappenedHint))
                        .font(.system(size: 13))
                        .foregroundStyle(BoardStyle.faint)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 10)
                        .allowsHitTesting(false)
                }
                TextEditor(text: $text)
                    .font(.system(size: 13))
                    .scrollContentBackground(.hidden)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 6)
                    .frame(minHeight: 92)
            }
            .boardCard(10)
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(BoardStyle.hairline, lineWidth: 1))

            // DIRE CE QUI QUITTE LA MACHINE, AVANT QUE ÇA PARTE. La case
            // n'apparaît que pour le compte d'admin ; pour tout le monde
            // d'autre, aucun journal ne part et la page le dit.
            if store.isAdmin {
                Toggle(isOn: $attachLog) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(bt(BoardPhrase.attachLog)).font(.system(size: 12.5))
                        Text(bt(BoardPhrase.attachLogWhy))
                            .font(.system(size: 11.5))
                            .foregroundStyle(BoardStyle.dim)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .toggleStyle(.checkbox)
            } else {
                Label(bt(BoardPhrase.noLogSent), systemImage: "hand.raised")
                    .font(.system(size: 11.5))
                    .foregroundStyle(BoardStyle.dim)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: 10) {
                Label(bt(BoardPhrase.reportPrivate), systemImage: "lock")
                    .font(.system(size: 11.5))
                    .foregroundStyle(BoardStyle.faint)

                Spacer(minLength: 8)

                if justSent {
                    Label(bt(BoardPhrase.reportSent), systemImage: "checkmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(.green)
                }
                if store.sending { CardSpinner() }

                Button(bt(BoardPhrase.sendReport)) { send() }
                    .buttonStyle(.borderedProminent)
                    .disabled(!ready)
            }

            if !store.signedIn, !store.loading {
                Label(bt(BoardPhrase.signIn), systemImage: "icloud.slash")
                    .font(.system(size: 12))
                    .foregroundStyle(BoardStyle.dim)
            }
            if let problem = store.problem, store.signedIn {
                Label(problem, systemImage: "exclamationmark.triangle")
                    .font(.system(size: 12))
                    .foregroundStyle(BoardStyle.dim)
            }
        }
    }

    private func send() {
        let body = text
        let attach = attachLog
        Task {
            let id = await store.submit(text: body, attachLog: attach,
                                        context: ReportStore.environmentProvider())
            guard id != nil else { return }
            text = ""
            withAnimation(.easeOut(duration: 0.15)) { justSent = true }
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            withAnimation(.easeOut(duration: 0.25)) { justSent = false }
        }
    }

    // MARK: Mes signalements, et tous pour l'admin

    private var scopePicker: some View {
        Picker("", selection: $showingInbox) {
            Text(bt(BoardPhrase.myReports)).tag(false)
            Text("\(bt(BoardPhrase.allReports)) (\(store.inbox.count))").tag(true)
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .frame(maxWidth: 360)
    }

    private var shown: [ProblemReport] { showingInbox ? store.inbox : store.mine }

    @ViewBuilder
    private var listSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                SectionHeading(bt(showingInbox ? BoardPhrase.allReports : BoardPhrase.myReports))
                Spacer()
                if store.loading { CardSpinner() }
                Button {
                    Task { await store.refresh() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(.borderless)
                .help(bt(BoardPhrase.refresh))
            }

            if shown.isEmpty {
                Text(bt(BoardPhrase.noReports))
                    .font(.system(size: 13))
                    .foregroundStyle(BoardStyle.faint)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 34)
            } else {
                LazyVStack(spacing: 8) {
                    ForEach(shown) { report in row(report) }
                }
            }
        }
    }

    private func row(_ report: ProblemReport) -> some View {
        Button {
            opened = report
        } label: {
            HStack(alignment: .top, spacing: 12) {
                // La pastille d'un fil pas lu, à la place d'une couleur sur
                // tout le bloc : discrète, et on la trouve d'un coup d'oeil.
                Circle()
                    .fill(store.isUnread(report) ? Color.accentColor : .clear)
                    .frame(width: 7, height: 7)
                    .padding(.top, 5)

                VStack(alignment: .leading, spacing: 4) {
                    Text(report.title.isEmpty ? bt(BoardPhrase.reportTitle) : report.title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(BoardStyle.ink)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 7) {
                        stateBadge(report)
                        if showingInbox, !report.author.isEmpty {
                            Text(report.author)
                            Text(verbatim: "·")
                        }
                        Text(boardAge(report.last))
                        if report.messages.count > 1 {
                            Text(verbatim: "·")
                            HStack(spacing: 3) {
                                Image(systemName: "bubble.left").font(.system(size: 10))
                                Text("\(report.messages.count)").monospacedDigit()
                            }
                        }
                        if report.lastFromDev, store.isUnread(report) {
                            Text(verbatim: "·")
                            Text(bt(BoardPhrase.unread)).foregroundStyle(Color.accentColor)
                        }
                    }
                    .font(.system(size: 11.5))
                    .foregroundStyle(BoardStyle.faint)
                }

                Spacer(minLength: 0)

                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(BoardStyle.faint)
                    .padding(.top, 2)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .boardCard(12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func stateBadge(_ report: ProblemReport) -> some View {
        HStack(spacing: 4) {
            Image(systemName: report.state.symbol).font(.system(size: 9, weight: .semibold))
            Text(report.stateLabel).font(.system(size: 10.5, weight: .semibold))
        }
        .foregroundStyle(report.state.color)
        .padding(.horizontal, 7)
        .frame(height: 19)
        .background(report.state.color.opacity(0.14), in: Capsule())
    }

    private var footer: some View {
        HStack(spacing: 8) {
            Link(bt(BoardPhrase.sourceCode), destination: BoardLinks.repo)
            Text(verbatim: "·").foregroundStyle(BoardStyle.faint)
            Link(bt(BoardPhrase.licence), destination: BoardLinks.licence)
        }
        .font(.system(size: 11.5, weight: .medium))
        .foregroundStyle(BoardStyle.dim)
        .frame(maxWidth: .infinity)
        .padding(.top, 6)
    }
}

// MARK: - Le fil d'un signalement

/// UNE DISCUSSION, PAS UN ACCUSÉ DE RÉCEPTION. C'est toute la différence avec
/// le webhook Discord qu'elle remplace : la personne voit ce que son
/// signalement est devenu, et peut répondre.
struct ReportThreadSheet: View {
    let reportID: String
    @ObservedObject private var store = ReportStore.shared
    @Environment(\.dismiss) private var dismiss

    @State private var reply = ""
    @State private var attachLog = false
    @State private var versioning = false
    @State private var versionDraft = ""
    @State private var confirmingDelete = false

    private var report: ProblemReport? { store.report(reportID) }
    private var ready: Bool {
        reply.trimmingCharacters(in: .whitespacesAndNewlines).count >= 2 && !store.sending
    }

    var body: some View {
        BoardSheet(title: bt(BoardPhrase.reportTitle), width: 580, height: 620) {
            VStack(spacing: 0) {
                if let report {
                    ScrollViewReader { reader in
                        ScrollView {
                            VStack(alignment: .leading, spacing: 16) {
                                head(report)
                                Divider().overlay(BoardStyle.hairline)
                                ForEach(report.messages) { message in
                                    messageRow(message, in: report).id(message.id)
                                }
                            }
                            .padding(20)
                        }
                        .onAppear {
                            store.markSeen(report)
                            if let last = report.messages.last { reader.scrollTo(last.id, anchor: .bottom) }
                        }
                        .onChange(of: report.messages.count) { _, _ in
                            store.markSeen(report)
                            if let last = report.messages.last {
                                withAnimation(.snappy(duration: 0.22)) { reader.scrollTo(last.id, anchor: .bottom) }
                            }
                        }
                    }
                    Divider().overlay(BoardStyle.hairline)
                    composer(report)
                } else {
                    VStack(spacing: 10) {
                        Text(bt(BoardPhrase.goneAlready))
                            .font(.system(size: 13))
                            .foregroundStyle(BoardStyle.faint)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .alert(bt(BoardPhrase.shippedIn), isPresented: $versioning) {
            TextField("1.1", text: $versionDraft)
            Button(bt(BoardPhrase.cancel), role: .cancel) {}
            Button(bt(BoardPhrase.save)) {
                Task { await store.setState(reportID, .fixed, fixedIn: versionDraft) }
            }
        }
        .confirmationDialog(bt(BoardPhrase.deleteReport), isPresented: $confirmingDelete,
                            titleVisibility: .visible) {
            Button(bt(BoardPhrase.deleteReport), role: .destructive) {
                Task {
                    if await store.delete(reportID) { dismiss() }
                }
            }
            Button(bt(BoardPhrase.cancel), role: .cancel) {}
        } message: {
            Text(bt(BoardPhrase.deleteReportHint))
        }
    }

    /// L'état, la machine, et les commandes qui vont avec.
    private func head(_ report: ProblemReport) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(report.title.isEmpty ? bt(BoardPhrase.reportTitle) : report.title)
                .font(.system(size: 15, weight: .semibold))
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 8) {
                HStack(spacing: 4) {
                    Image(systemName: report.state.symbol).font(.system(size: 9, weight: .semibold))
                    Text(report.stateLabel).font(.system(size: 10.5, weight: .semibold))
                }
                .foregroundStyle(report.state.color)
                .padding(.horizontal, 7)
                .frame(height: 19)
                .background(report.state.color.opacity(0.14), in: Capsule())

                Text(report.device)
                    .font(.system(size: 11))
                    .foregroundStyle(BoardStyle.faint)
                    .lineLimit(1)

                Spacer(minLength: 8)

                if store.isAdmin {
                    Menu(bt(BoardPhrase.setState)) {
                        ForEach(ReportState.allCases) { state in
                            Button {
                                if state == .fixed {
                                    versionDraft = report.fixedIn
                                    versioning = true
                                } else {
                                    Task { await store.setState(reportID, state) }
                                }
                            } label: { Label(bt(state.title), systemImage: state.symbol) }
                        }
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    .font(.system(size: 12))
                }

                if store.canDelete(report) {
                    Button {
                        confirmingDelete = true
                    } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(.borderless)
                    .foregroundStyle(BoardStyle.faint)
                    .help(bt(BoardPhrase.deleteReport))
                }
            }

            Label(bt(BoardPhrase.reportPrivate), systemImage: "lock")
                .font(.system(size: 11))
                .foregroundStyle(BoardStyle.faint)
        }
    }

    /// Un message : qui, quand, ce qu'il dit, et le journal qu'il porte. Un
    /// changement d'état n'a pas de texte : il s'écrit en une ligne grise, au
    /// milieu du fil, là où il s'est produit.
    @ViewBuilder
    private func messageRow(_ message: ReportMessage, in report: ProblemReport) -> some View {
        if let state = message.state.flatMap({ ReportState(rawValue: $0) }) {
            HStack(spacing: 6) {
                Image(systemName: state.symbol).font(.system(size: 9.5, weight: .semibold))
                Text(bt(BoardPhrase.statusChanged)
                        .replacingOccurrences(of: "{s}", with: bt(state.title))
                     + (message.fixedIn.map { " (\($0))" } ?? ""))
                Text(verbatim: "·")
                Text(boardAge(message.date))
            }
            .font(.system(size: 11.5))
            .foregroundStyle(BoardStyle.faint)
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    if message.fromDev {
                        FeatureSeal()
                    } else {
                        Text(report.author.isEmpty ? bt(BoardPhrase.anonymous) : report.author)
                            .font(.system(size: 12, weight: .semibold))
                    }
                    Text(verbatim: "·").foregroundStyle(BoardStyle.faint)
                    Text(boardAge(message.date)).foregroundStyle(BoardStyle.faint)
                }
                .font(.system(size: 11.5))

                if !message.text.isEmpty {
                    Text(message.text)
                        .font(.system(size: 13))
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }

                if let rank = message.log, rank < report.logs.count {
                    let url = report.logs[rank]
                    Button {
                        NSWorkspace.shared.open(url)
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "doc.text").font(.system(size: 10.5))
                            Text(bt(BoardPhrase.openLog))
                            if rank == 0, report.lines > 0 {
                                Text(verbatim: "·")
                                Text(bt(BoardPhrase.logLines)
                                        .replacingOccurrences(of: "{n}", with: "\(report.lines)"))
                                if report.errors > 0 {
                                    Text(verbatim: "·")
                                    Text(bt(BoardPhrase.logErrors)
                                            .replacingOccurrences(of: "{n}", with: "\(report.errors)"))
                                }
                            }
                        }
                        .font(.system(size: 11.5, weight: .medium))
                        .padding(.horizontal, 9)
                        .frame(height: 24)
                        .boardCard(8)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(BoardStyle.dim)
                    .padding(.top, 2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func composer(_ report: ProblemReport) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if let problem = store.problem {
                Label(problem, systemImage: "exclamationmark.triangle")
                    .font(.system(size: 12))
                    .foregroundStyle(BoardStyle.dim)
            }
            HStack(alignment: .bottom, spacing: 8) {
                TextField(bt(BoardPhrase.replyPlaceholder), text: $reply, axis: .vertical)
                    .textFieldStyle(.plain)
                    .lineLimit(1...5)
                    .font(.system(size: 13))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .boardCard(10)
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(BoardStyle.hairline, lineWidth: 1))
                Button {
                    let body = reply
                    let attach = attachLog
                    Task {
                        if await store.reply(to: reportID, text: body, attachLog: attach) {
                            reply = ""
                            attachLog = false
                        }
                    }
                } label: {
                    if store.sending { CardSpinner(size: 13) }
                    else { Image(systemName: "arrow.up").font(.system(size: 12, weight: .bold)) }
                }
                .buttonStyle(.borderedProminent)
                .disabled(!ready)
                .keyboardShortcut(.defaultAction)
                .accessibilityLabel(bt(BoardPhrase.reply))
            }
            // Joindre le journal du MOMENT : un problème qui revient se
            // diagnostique sur le journal du jour où il est revenu, pas sur
            // celui du premier envoi. Réservé à l'admin, comme à l'envoi.
            if store.isAdmin {
                Toggle(bt(BoardPhrase.attachLog), isOn: $attachLog)
                    .toggleStyle(.checkbox)
                    .font(.system(size: 11.5))
                    .foregroundStyle(BoardStyle.dim)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
    }
}
