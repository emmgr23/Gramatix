//
//  ProfileView.swift
//  Gramatix
//
//  LE PROFIL : CE QUE VOUS AVEZ FAIT, ET CE QUE ÇA A CHANGÉ.
//
//  Une page de statistiques échoue de deux façons. Soit elle n'affiche que des
//  totaux, et on la regarde une fois : « 4 cartes », très bien, et alors ?
//  Soit elle invente des chiffres flatteurs que rien ne mesure, et on cesse d'y
//  croire à la première incohérence.
//
//  Celle-ci ne montre que des faits comptés au moment où une carte se ferme
//  (voir `ProgressStore`), et elle les montre dans l'ordre où on se les
//  demande :
//
//    1. OÙ J'EN SUIS — niveau et expérience, sur le réseau vivant qui grandit
//       avec la pratique.
//    2. COMBIEN — quatre nombres : cartes, fautes vues, % de textes sans
//       faute (le seul qui doive monter), série de jours.
//    3. EST-CE QUE ÇA S'AMÉLIORE — trente jours d'activité et la courbe des
//       fautes par carte, la seule qui doive descendre.
//    4. DANS QUELLE LANGUE — le détail, langue par langue, avec le top des
//       fautes récurrentes : la ligne qui dit QUOI réviser.
//

import SwiftUI
import AppKit

struct ProfileView: View {
    @EnvironmentObject var services: ServiceContainer

    private var app: String { services.preferences.appLanguage }
    private var progress: ProgressStore { services.progress }

    /// Vrai tant qu'aucune carte n'a été faite. La page dit alors quoi faire au
    /// lieu d'afficher une rangée de zéros, qui ne renseigne sur rien.
    private var isEmpty: Bool { progress.totalCards == 0 }

    var body: some View {
        SectionPage {
            hero
            if isEmpty {
                startHint
            } else {
                totals
                trend
                if !progress.languages.isEmpty { byLanguage }
                if !connectionRows.isEmpty { byConnection }
            }
        }
    }

    // MARK: - 1. Où j'en suis

    /// LE RÉSEAU GRANDIT AVEC VOUS, ET LA COURBE EST VOLONTAIREMENT TRÈS LENTE
    /// (ralentie 5× le 2026-08-08, demande explicite : il atteignait sa taille
    /// adulte en quelques jours).
    ///
    /// `1 - e^(-x/600)` : quelques neurones les premiers jours, une petite
    /// constellation après des semaines, et le réseau dense est une récompense
    /// de LONG terme (~900 cartes pour l'approcher). Le plafond dur reste
    /// `maxNodes` (90) + 700 arêtes — mesuré aux instruments : quelle que soit
    /// la progression, le GPU ne peut pas être débordé.
    private var hero: some View {
        let p = ProgressStore.levelProgress(forXP: progress.totalXP)
        let growth = Double(p.level * 2 + progress.totalCards)
        let grown = 89.0 * (1.0 - exp(-growth / 600.0))
        let nodeCount = min(NeuralNetworkView.maxNodes, 1 + Int(grown))

        return ZStack {
            // Aucun cadre, aucun fond : les neurones flottent dans la page.
            NeuralNetworkView(nodeColors: nodeColors(total: nodeCount))
                .frame(height: 210)
                .allowsHitTesting(false)

            VStack(spacing: 10) {
                xpRing(fraction: p.span > 0 ? Double(p.intoLevel) / Double(p.span) : 0,
                       level: p.level)

                Text("\(p.intoLevel) / \(p.span) XP")
                    .font(.system(size: 12, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                // (La série de jours vit désormais dans la rangée de tuiles,
                //  avec les autres nombres — pas deux fois sur la même page.)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: 210)
    }

    /// L'anneau d'expérience. Le disque intérieur est OPAQUE : sans lui, les
    /// neurones passent derrière le chiffre et le rendent illisible.
    private func xpRing(fraction: Double, level: Int) -> some View {
        ZStack {
            Circle()
                .fill(Color(nsColor: .windowBackgroundColor).opacity(0.85))
                .frame(width: 86, height: 86)
            Circle()
                .stroke(Color.primary.opacity(0.10), lineWidth: 5)
                .frame(width: 86, height: 86)
            Circle()
                .trim(from: 0, to: max(0.001, min(1, fraction)))
                .stroke(AngularGradient(colors: [.cyan, .blue, .purple, .cyan],
                                        center: .center),
                        style: StrokeStyle(lineWidth: 5, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .frame(width: 86, height: 86)
                .animation(.easeOut(duration: 0.5), value: fraction)

            VStack(spacing: -2) {
                Text("\(level)")
                    .font(.system(size: 30, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .contentTransition(.numericText())
                Text(UIText.t("Level", in: app))
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
                    .textCase(.uppercase)
            }
        }
    }

    private var startHint: some View {
        VStack(spacing: 6) {
            Text(UIText.t("Nothing to show yet", in: app))
                .font(.system(size: 15, weight: .semibold))
            Text(UIText.t("Correct or translate some text with Gramatix — your level, statistics and progress fill in here as you go.", in: app))
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: 420)
        .frame(maxWidth: .infinity)
        .padding(.top, 4)
    }

    // MARK: - 2. Combien

    /// LES QUATRE TUILES, calées sur ce que mesurent les références du genre
    /// (2026-08-08) : le volume (cartes, mots vérifiés — la « productivité »
    /// de Grammarly), la QUALITÉ (précision : part des mots rendus sans
    /// faute, l'« accuracy » présenté en positif), et la régularité (série).
    /// Le total de traductions a disparu (une carte à quatre langues en
    /// comptait quatre d'un coup) ; le total brut de fautes aussi — il ne
    /// disait que combien on avait écrit, la précision le remplace.
    private var totals: some View {
        let precision = progress.precisionPercent
        return HStack(spacing: 12) {
            tile("\(progress.totalCards)", UIText.t("Cards", in: app), .indigo)
            tile("\(progress.totalWords)", UIText.t("Words checked", in: app), .teal)
            tile(precision.map { String(format: "%.1f%%", $0) } ?? "…",
                 UIText.t("Precision", in: app), .green)
            tile("\(progress.streak)", UIText.t("Day streak", in: app), .orange)
        }
    }

    /// Une tuile = un nombre et son étiquette. Le filet de couleur en haut est
    /// la SEULE couleur : elle relie la tuile à sa série dans la courbe, sans
    /// transformer la page en tableau de bord d'avion.
    private func tile(_ value: String, _ label: String, _ tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(value)
                .font(.system(size: 30, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .contentTransition(.numericText())
            Text(label)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 14)
        .background(.quaternary.opacity(0.35),
                    in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(alignment: .top) {
            Rectangle().fill(tint.opacity(0.8)).frame(height: 2)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
            .strokeBorder(.quaternary, lineWidth: 0.5))
    }

    // MARK: - 3. Est-ce que ça s'améliore

    private var trend: some View {
        let series = progress.recentDays(30)
        let maxCards = max(1, series.map(\.cards).max() ?? 1)
        let maxRate = max(0.5, series.map { $0.cards > 0 ? Double($0.mistakes) / Double($0.cards) : 0 }.max() ?? 1)

        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                SectionHeading(UIText.t("Last 30 days", in: app))
                Spacer()
                legend(.indigo, UIText.t("Cards", in: app))
                legend(.pink, UIText.t("Mistakes per card", in: app))
            }

            // DEUX JOURS NE FONT PAS UNE COURBE. En dessous de trois jours
            // d'activité, le tracé n'est qu'un point ou un segment perdu dans
            // un cadre vide : on rend la place et on dit où on en est.
            let activeDays = series.filter { $0.cards > 0 }.count
            if activeDays < 3 {
                NotEnoughYet(
                    symbol: "chart.line.uptrend.xyaxis",
                    title: UIText.t("Your curve starts here", in: app),
                    detail: activeDays == 0
                        ? UIText.t("Correct something today and this chart begins.", in: app)
                        : UIText.t("\(activeDays) active day(s) out of 30. The curve appears from the third.", in: app))
            } else {
            Canvas { ctx, size in
                let n = series.count
                guard n > 1 else { return }
                let stepX = size.width / CGFloat(n - 1)
                let baseline = size.height - 12

                // LES BARRES : l'activité. Volontairement pâles — c'est le
                // décor sur lequel se lit la courbe, pas l'inverse.
                let barWidth = max(2, stepX * 0.5)
                for (i, day) in series.enumerated() {
                    guard day.cards > 0 else { continue }
                    let h = baseline * CGFloat(day.cards) / CGFloat(maxCards) * 0.9
                    let x = CGFloat(i) * stepX - barWidth / 2
                    let rect = CGRect(x: x, y: baseline - h, width: barWidth, height: h)
                    ctx.fill(Path(roundedRect: rect, cornerRadius: barWidth / 2),
                             with: .color(.indigo.opacity(0.28)))
                }

                // LA COURBE : les fautes par carte. C'est la seule ligne de
                // cette page qui doit DESCENDRE, et on ne la trace qu'entre les
                // jours où il y a eu au moins une carte : relier deux points à
                // travers une semaine sans usage dessinerait une progression
                // qui n'a jamais eu lieu.
                var path = Path()
                var started = false
                for (i, day) in series.enumerated() {
                    guard day.cards > 0 else { started = false; continue }
                    let rate = Double(day.mistakes) / Double(day.cards)
                    let y = baseline - baseline * CGFloat(rate / maxRate) * 0.9
                    let pt = CGPoint(x: CGFloat(i) * stepX, y: y)
                    if started { path.addLine(to: pt) } else { path.move(to: pt); started = true }
                }
                ctx.stroke(path, with: .color(.pink.opacity(0.9)),
                           style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))

                for (i, day) in series.enumerated() where day.cards > 0 {
                    let rate = Double(day.mistakes) / Double(day.cards)
                    let y = baseline - baseline * CGFloat(rate / maxRate) * 0.9
                    let r: CGFloat = 2.5
                    ctx.fill(Path(ellipseIn: CGRect(x: CGFloat(i) * stepX - r, y: y - r,
                                                    width: r * 2, height: r * 2)),
                             with: .color(.pink))
                }

                var axis = Path()
                axis.move(to: CGPoint(x: 0, y: baseline))
                axis.addLine(to: CGPoint(x: size.width, y: baseline))
                ctx.stroke(axis, with: .color(.primary.opacity(0.12)), lineWidth: 1)
            }
            .frame(height: 150)
            .padding(.horizontal, 16).padding(.vertical, 12)
            .background(.quaternary.opacity(0.35),
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(.quaternary, lineWidth: 0.5))
            }
        }
    }

    private func legend(_ color: Color, _ text: String) -> some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(text).font(.system(size: 11)).foregroundStyle(.secondary)
        }
        .padding(.leading, 10)
    }

    // MARK: - 4. Dans quelle langue

    private var byLanguage: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeading(UIText.t("By language", in: app))

            VStack(spacing: 0) {
                // UN TABLEAU NOMME SES COLONNES UNE FOIS (29/12). Les trois
                // libellés vivaient sous CHAQUE nombre de CHAQUE ligne : avec
                // six langues, « words », « clean » et « precision » étaient
                // écrits dix-huit fois. Répété, un libellé cesse d'informer et
                // devient du bruit gris entre les chiffres qu'on vient lire.
                columnHeader
                Divider()

                let rows = progress.languages
                ForEach(Array(rows.enumerated()), id: \.element) { index, language in
                    languageRow(language)
                    if index < rows.count - 1 { Divider().padding(.leading, 44) }
                }
            }
            .background(.quaternary.opacity(0.35),
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(.quaternary, lineWidth: 0.5))
            .guideAnchor("profile.languages")
        }
    }

    /// Une ligne = drapeau, nom et part d'usage, la tendance du mois, puis les
    /// trois nombres qui comptent : mots vérifiés, % de textes sans faute, et
    /// PRÉCISION en gras (part des mots rendus sans faute — le seul chiffre
    /// comparable d'une langue à l'autre et d'un mois à l'autre). Dessous, le
    /// top des fautes récurrentes (ce qu'il faut réviser) et l'usage
    /// dictionnaire vs correcteur (mots consultés / phrases).
    ///
    /// (La barre de volume a disparu le 2026-08-08, à la demande : elle ne
    /// faisait que répéter le nombre de cartes en moins précis.)
    private func languageRow(_ language: String) -> some View {
        let cards = progress.cardsByLanguage[language] ?? 0
        let words = progress.wordsByLanguage[language] ?? 0
        let clean = progress.cleanRate(language)
        let precision = progress.precisionPercent(language)
        let topMistakes = progress.topErrorCategories(language)
        let share = progress.totalCards > 0
            ? Int((100.0 * Double(cards) / Double(progress.totalCards)).rounded()) : 0
        let delta = precisionDelta(language)
        let lookedUpWords = services.lookupStats.words(for: language)
        let lookedUpSentences = services.lookupStats.sentences(for: language)

        return VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 12) {
                Text(LanguageFlags.emoji(for: language))
                    .font(.system(size: 18))
                    .frame(width: 24)

                Text(UIText.language(language, in: app))
                    .font(.system(size: 13, weight: .medium))
                Text("· \(share)%")
                    .font(.system(size: 11))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)

                // La tendance : précision des 30 derniers jours contre les 30
                // d'avant, en points. La réponse à « est-ce que je m'améliore ».
                if let delta, abs(delta) >= 0.1 {
                    HStack(spacing: 3) {
                        Image(systemName: delta >= 0 ? "arrow.up.right" : "arrow.down.right")
                            .font(.system(size: 9, weight: .bold))
                        Text(String(format: "%+.1f", delta))
                            .font(.system(size: 10, weight: .semibold))
                            .monospacedDigit()
                    }
                    .foregroundStyle(delta >= 0 ? Color.green : Color.pink)
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(Capsule().fill((delta >= 0 ? Color.green : Color.pink).opacity(0.12)))
                }

                Spacer(minLength: 8)

                count("\(words)", UIText.t("words", in: app))
                count(clean.map { "\(Int(($0 * 100).rounded()))%" } ?? "…",
                      UIText.t("clean", in: app))
                count(precision.map { String(format: "%.1f%%", $0) } ?? "…",
                      UIText.t("precision", in: app), strong: true)
            }

            HStack(spacing: 6) {
                ForEach(Array(topMistakes.enumerated()), id: \.offset) { _, entry in
                    HStack(spacing: 4) {
                        Image(systemName: entry.category.systemImage)
                            .font(.system(size: 9, weight: .medium))
                        Text("\(UIText.t(entry.category.title, in: app)) ×\(entry.count)")
                            .font(.system(size: 11))
                            .monospacedDigit()
                    }
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(Capsule().fill(Color.primary.opacity(0.06)))
                }
                Spacer(minLength: 0)
                if lookedUpWords > 0 || lookedUpSentences > 0 {
                    // Au rang des mentions, pas à celui des pastilles : ces
                    // deux comptes se cherchent, ils ne se parcourent pas.
                    Text("\(lookedUpWords) \(UIText.t("words looked up", in: app)) · \(lookedUpSentences) \(UIText.t("sentences checked", in: app))")
                        .rowMeta()
                        .monospacedDigit()
                }
            }
            .padding(.leading, 36)
        }
        .padding(.horizontal, 16).padding(.vertical, 11)
    }

    /// Écart de précision (en points de %) entre les 30 derniers jours et les
    /// 30 précédents, recalculé depuis l'Historique — le seul endroit qui
    /// garde les textes datés par langue. Nil si l'une des deux périodes n'a
    /// aucun texte vérifié dans cette langue : comparer à du vide fabriquerait
    /// une tendance qui n'existe pas.
    private func precisionDelta(_ language: String) -> Double? {
        let calendar = Calendar.current
        let now = Date()
        guard let cut = calendar.date(byAdding: .day, value: -30, to: now),
              let start = calendar.date(byAdding: .day, value: -60, to: now) else { return nil }

        func precision(_ entries: [HistoryEntry]) -> Double? {
            var words = 0, mistakes = 0
            for entry in entries where (entry.sourceLanguage ?? "Other") == language {
                guard entry.sections.contains(where: { $0.task == .correct || $0.task == .rules }) else { continue }
                words += ProgressStore.wordCount(entry.sourceText)
                mistakes += entry.sections
                    .filter { $0.task == .rules }
                    .reduce(0) { $0 + ProgressStore.mistakeCount(inRules: $1.content) }
            }
            guard words > 0 else { return nil }
            return max(0, 100 * (1 - Double(mistakes) / Double(words)))
        }

        let all = services.history.entries
        guard let recent = precision(all.filter { $0.date > cut }),
              let previous = precision(all.filter { $0.date > start && $0.date <= cut }) else { return nil }
        return recent - previous
    }

    /// Les trois noms de colonnes, à la largeur exacte des nombres qu'ils
    /// surplombent. `columnWidth` est partagé pour que rien ne dérive le jour
    /// où l'un des deux changera.
    private static let columnWidth: CGFloat = 66

    private var columnHeader: some View {
        HStack(spacing: 12) {
            Spacer(minLength: 8)
            ForEach([UIText.t("words", in: app),
                     UIText.t("clean", in: app),
                     UIText.t("precision", in: app)], id: \.self) { title in
                Text(title)
                    .rowMeta()
                    .frame(width: Self.columnWidth, alignment: .trailing)
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 10)
        .padding(.bottom, 7)
    }

    private func count(_ value: String, _ label: String, strong: Bool = false) -> some View {
        Text(value)
            .font(.system(size: 13, weight: strong ? .semibold : .medium))
            .monospacedDigit()
            .foregroundStyle(strong ? Color.primary : Color.secondary)
            .frame(width: Self.columnWidth, alignment: .trailing)
            .accessibilityLabel("\(label) \(value)")
    }

    // MARK: - 5. Quelle connexion sert le mieux

    /// LA COURONNE RÉPOND À « QUELLE API EST LA MEILLEURE ? » (2026-08-08).
    ///
    /// Chaque connexion reçoit un score sur 100 : fiabilité 45 % (appels
    /// aboutis), qualité 35 % (incidents attrapés par nos propres garde-fous :
    /// filet orthographique, gardes de cohérence, sections malformées),
    /// vitesse 20 % (premier mot). L'usage — requêtes, tokens — est affiché
    /// mais ne note pas : utiliser beaucoup une API ne la rend pas bonne.
    /// Tri du meilleur au moins bon, couronne sur le premier noté.
    private struct ConnectionRow: Identifiable {
        let id: String
        let name: String
        let subtitle: String
        let score: Int?
        let requests: Int
        let tokens: Int
        let avgFirstWord: Double?
        let reliability: Double?
        let incidents: Int
    }

    private var connectionRows: [ConnectionRow] {
        services.preferences.profiles
            .map { profile in
                let id = profile.id.uuidString
                return ConnectionRow(
                    id: id,
                    name: profile.name,
                    subtitle: profile.subtitle,
                    score: services.apiStats.score(id),
                    requests: services.usage.requestTotal(profileID: id),
                    tokens: services.usage.total(profileID: id),
                    avgFirstWord: services.apiStats.averageFirstWord(id),
                    reliability: services.apiStats.reliability(id),
                    incidents: services.apiStats.qualityIncidents(id))
            }
            .filter { $0.requests > 0 || $0.score != nil }
            .sorted { a, b in
                switch (a.score, b.score) {
                case let (x?, y?): return x != y ? x > y : a.requests > b.requests
                case (.some, .none): return true
                case (.none, .some): return false
                default: return a.requests > b.requests
                }
            }
    }

    private var byConnection: some View {
        let rows = connectionRows
        return VStack(alignment: .leading, spacing: 10) {
            SectionHeading(UIText.t("Connections", in: app))

            VStack(spacing: 0) {
                ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                    connectionRow(row, isBest: index == 0 && row.score != nil && rows.count > 1)
                    if index < rows.count - 1 { Divider().padding(.leading, 16) }
                }
            }
            .background(.quaternary.opacity(0.35),
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(.quaternary, lineWidth: 0.5))
        }
    }

    private func connectionRow(_ row: ConnectionRow, isBest: Bool) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 10) {
                if isBest {
                    Image(systemName: "crown.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(.yellow)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(row.name)
                        .font(.system(size: 13, weight: .medium))
                    Text(row.subtitle)
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                if let score = row.score {
                    HStack(alignment: .firstTextBaseline, spacing: 2) {
                        Text("\(score)")
                            .font(.system(size: 18, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                        Text("/100")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                    }
                } else {
                    // Pas encore trois appels mesurés : on n'invente pas de note.
                    Text(UIText.t("measuring…", in: app))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }

            HStack(spacing: 0) {
                Spacer(minLength: 0)
                count("\(row.requests)", UIText.t("requests", in: app))
                count("\(row.tokens)", UIText.t("tokens", in: app))
                count(row.avgFirstWord.map { String(format: "%.1fs", $0) } ?? "…",
                      UIText.t("first word", in: app))
                count(row.reliability.map { "\(Int(($0 * 100).rounded()))%" } ?? "…",
                      UIText.t("success", in: app))
                count("\(row.incidents)", UIText.t("incidents", in: app),
                      strong: row.incidents > 0)
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 11)
    }

    // MARK: - Les couleurs du réseau

    /// L'arc-en-ciel, en teintes : rouge, orange, jaune, vert, bleu, violet.
    private static let rainbowStops: [Double] = [0.0, 0.08, 0.16, 0.33, 0.58, 0.80]

    private static func rainbowHue(rank: Int, of n: Int) -> Double {
        guard n > 1 else { return rainbowStops[0] }
        let t = Double(rank) / Double(n - 1)
        let f = t * Double(rainbowStops.count - 1)
        let i = min(Int(f), rainbowStops.count - 2)
        return rainbowStops[i] + (rainbowStops[i + 1] - rainbowStops[i]) * (f - Double(i))
    }

    /// LES NEURONES SONT UN ARC-EN-CIEL DÉCORATIF (2026-08-08, choix assumé).
    ///
    /// Ils ont d'abord porté la couleur des catégories de fautes (V1), puis
    /// celle des langues en proportion. Avec deux langues, l'étalement par
    /// rang ne laissait que les deux bouts du spectre — un réseau rouge et
    /// violet, tout le reste éteint. Le fond redevient donc une pure
    /// décoration : le spectre entier, réparti sur tous les nœuds. Comme les
    /// nœuds sont posés à l'angle d'or, deux indices voisins atterrissent loin
    /// l'un de l'autre : les couleurs se mélangent au lieu de former des
    /// bandes. La lecture des langues, elle, vit dans la section « Par
    /// langue », où elle est exacte au lieu d'être suggérée.
    private func nodeColors(total: Int) -> [Color] {
        guard total > 0 else { return [] }
        return (0..<total).map { i in
            Color(hue: Self.rainbowHue(rank: i, of: total),
                  saturation: 0.80, brightness: 0.92)
        }
    }
}

// MARK: - Le réseau

/// Le réseau de neurones qui dérive derrière le niveau. Repris tel quel de la
/// version 1 : ses plafonds ne sont pas décoratifs, ils ont été mesurés dans les
/// jauges de Xcode. Construire les dégradés par arête est le vrai coût par
/// image ; 90 nœuds et 700 arêtes gardent un réseau adulte parfaitement fluide.
private struct NeuralNetworkView: View {
    static let maxNodes = 90
    static let maxEdges = 700

    /// Une couleur par nœud. Le nombre de couleurs EST le nombre de nœuds.
    let nodeColors: [Color]
    private var nodeCount: Int { nodeColors.count }

    private struct Edge { let a: CGPoint; let b: CGPoint; let w: Double; let ca: Color; let cb: Color }

    /// L'animation s'arrête quand la fenêtre perd le focus : une décoration ne
    /// doit jamais consommer de batterie en arrière-plan.
    @Environment(\.controlActiveState) private var activeState

    var body: some View {
        // 30 images par seconde, pas les 120 Hz de l'écran : cette dérive lente
        // est identique à 30, et la passe de halo est payée à CHAQUE image.
        TimelineView(.animation(minimumInterval: 1.0 / 30.0,
                                paused: activeState == .inactive)) { timeline in
            Canvas { ctx, size in
                guard nodeCount > 0 else { return }
                let t = timeline.date.timeIntervalSinceReferenceDate
                let nodes = Self.positions(count: nodeCount, size: size, t: t)
                // Le rayon de connexion GRANDIT avec le nombre de neurones :
                // un réseau plus fourni est aussi plus câblé. Plafonné, sinon
                // un grand réseau devient une bouillie opaque.
                let radiusFactor = min(0.30, 0.14 + 0.0016 * Double(nodeCount))
                let connectDist = max(70, size.width * radiusFactor)

                var edges: [Edge] = []
                outer: for i in 0..<nodes.count {
                    for j in (i + 1)..<nodes.count {
                        let a = nodes[i], b = nodes[j]
                        let dx = a.x - b.x, dy = a.y - b.y
                        let dist = (dx * dx + dy * dy).squareRoot()
                        guard dist < connectDist else { continue }
                        let base = 1 - dist / connectDist
                        let flicker = 0.6 + 0.4 * sin(t * 1.6 + Double(i + j))
                        edges.append(Edge(a: a, b: b, w: base * flicker,
                                          ca: nodeColors[i], cb: nodeColors[j]))
                        if edges.count >= Self.maxEdges { break outer }
                    }
                }
                let pulses = nodes.indices.map { 0.5 + 0.5 * sin(t * 2.2 + Double($0) * 0.7) }

                // Une liaison est un DÉGRADÉ entre les couleurs des deux nœuds
                // qu'elle relie : c'est ce qui fait respirer l'ensemble.
                func linkShading(_ e: Edge, _ opacity: Double) -> GraphicsContext.Shading {
                    .linearGradient(Gradient(colors: [e.ca.opacity(e.w * opacity),
                                                      e.cb.opacity(e.w * opacity)]),
                                    startPoint: e.a, endPoint: e.b)
                }

                // Passe de HALO, sur les nœuds seulement. Les arêtes y passaient
                // aussi autrefois : cela doublait le nombre de tracés par image
                // et c'était le point chaud mesuré.
                ctx.drawLayer { glow in
                    glow.addFilter(.blur(radius: 6))
                    for (k, c) in nodes.enumerated() {
                        let r = (1.6 + 2.0 * pulses[k]) * 1.9
                        glow.fill(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r,
                                                         width: r * 2, height: r * 2)),
                                  with: .color(nodeColors[k].opacity(0.45)))
                    }
                }

                for e in edges {
                    var p = Path(); p.move(to: e.a); p.addLine(to: e.b)
                    ctx.stroke(p, with: linkShading(e, 0.60), lineWidth: 1.3)
                }
                for (k, c) in nodes.enumerated() {
                    let r = 1.6 + 2.0 * pulses[k]
                    ctx.fill(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r,
                                                    width: r * 2, height: r * 2)),
                             with: .color(nodeColors[k].opacity(0.5 + 0.3 * pulses[k])))
                }
            }
        }
    }

    /// Répartition déterministe (angle d'or) plus une dérive douce par nœud.
    /// L'amplitude verticale occupe presque toute la toile, pour que la zone
    /// haute soit habitée et non survolée.
    static func positions(count: Int, size: CGSize, t: Double) -> [CGPoint] {
        (0..<count).map { i in
            let s = Double(i) * 2.3999632   // angle d'or
            let bx = 0.5 + 0.42 * cos(s)
            let by = 0.5 + 0.46 * sin(s * 1.7)
            let dx = 0.018 * sin(t * 0.5 + s)
            let dy = 0.018 * cos(t * 0.43 + s * 1.3)
            return CGPoint(x: (bx + dx) * size.width, y: (by + dy) * size.height)
        }
    }
}
