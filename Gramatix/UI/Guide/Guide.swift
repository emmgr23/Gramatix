//
//  Guide.swift
//  Gramatix
//
//  LE GUIDE, ET SON MÉCANISME « MONTRE-MOI ».
//
//  Porté du guide de Vigyl, à la demande d'emm le 29 décembre : « un petit wiki
//  interactif [...] et un bouton Help, tout à droite ».
//
//  POURQUOI UN GUIDE PLUTÔT QU'UNE DOCUMENTATION. Une documentation se lit
//  ailleurs, dans un navigateur, loin de l'application, et elle décrit des
//  écrans qu'on n'a pas sous les yeux. Un guide vit DANS l'application, à côté
//  de la chose qu'il explique, et il peut faire ce qu'aucune page web ne fera
//  jamais : emmener la personne à l'endroit exact et le lui montrer.
//
//  TROIS MORCEAUX. Ce fichier tient le modèle et l'état partagé.
//  `GuideArticles` tient ce qui est écrit. `GuideView` l'affiche.
//
//  LE MÉCANISME DES REPÈRES, en deux lignes. Une vue qui compte se marque d'un
//  `.guideAnchor("api.connect")`. SwiftUI fait remonter sa position par une
//  préférence jusqu'à la racine, qui dessine un halo autour quand le guide le
//  demande. Aucune vue n'a besoin de connaître le guide, et le guide n'a besoin
//  de connaître aucune vue : il ne connaît qu'un nom.
//
//  UN REPÈRE QUI N'EXISTE PLUS NE CASSE RIEN. Si la page a changé et que le nom
//  n'est plus posé nulle part, la préférence ne contient rien, le halo ne se
//  dessine pas, et la personne arrive quand même sur la bonne page. Une aide
//  qui vieillit mal doit se dégrader doucement, pas planter.
//

import Combine
import SwiftUI

// MARK: - Le modèle

/// Une étape d'un article : ce qu'on fait, sur quelle page, et autour de quoi
/// la lumière se pose.
struct GuideStep {
    let text: String
    let section: SidebarItem?
    let anchor: String?

    init(_ text: String, section: SidebarItem? = nil, anchor: String? = nil) {
        self.text = text
        self.section = section
        self.anchor = anchor
    }
}

struct GuideArticle: Identifiable {
    let id: String
    let title: String
    /// La réponse en une ou deux phrases, avant les étapes. Qui ne lit que ça
    /// doit déjà savoir quoi faire.
    let answer: String
    let steps: [GuideStep]
    /// Ce qu'il faut savoir en plus, et qui ne tient pas dans une étape.
    let note: String?

    init(_ id: String, _ title: String, _ answer: String,
         steps: [GuideStep] = [], note: String? = nil) {
        self.id = id
        self.title = title
        self.answer = answer
        self.steps = steps
        self.note = note
    }

    /// « Montre-moi » n'apparaît que s'il y a vraiment quelque chose à montrer.
    var canShow: Bool { steps.contains { $0.section != nil } }

    /// Ce sur quoi porte la recherche. Le titre pèse plus que le corps, mais
    /// chercher « clé » doit trouver l'article qui parle de clé dans sa
    /// troisième étape, pas seulement ceux qui l'ont dans leur titre.
    var haystack: String {
        ([title, answer] + steps.map(\.text) + [note ?? ""]).joined(separator: " ").lowercased()
    }
}

struct GuideChapter: Identifiable {
    let id: String
    let title: String
    let symbol: String
    let articles: [GuideArticle]
}

// MARK: - L'état partagé

@MainActor
final class GramatixGuide: ObservableObject {

    static let shared = GramatixGuide()
    private init() {}

    enum Page: Equatable {
        case home
        case chapter(String)
        case article(String)
    }

    @Published var page: Page = .home
    /// Ce qu'on cherche. N'est jamais écrit dans le journal.
    @Published var search = ""
    /// Le repère entouré d'un halo en ce moment, s'il y en a un.
    @Published private(set) var spotlight: String?
    /// La phrase affichée en bas de l'écran pendant qu'on montre.
    @Published private(set) var showing: String?

    private var fade: Task<Void, Never>?

    static let chapters: [GuideChapter] = GuideArticles.chapters
    static var allArticles: [GuideArticle] { chapters.flatMap(\.articles) }

    static func article(_ id: String) -> GuideArticle? {
        allArticles.first { $0.id == id }
    }

    static func chapter(of articleID: String) -> GuideChapter? {
        chapters.first { $0.articles.contains { $0.id == articleID } }
    }

    /// Les articles qui répondent à la recherche, titre d'abord.
    func results() -> [GuideArticle] {
        let needle = search.trimmingCharacters(in: .whitespaces).lowercased()
        guard needle.count >= 2 else { return [] }
        let all = Self.allArticles
        let inTitle = all.filter { $0.title.lowercased().contains(needle) }
        let elsewhere = all.filter { !$0.title.lowercased().contains(needle) && $0.haystack.contains(needle) }
        return inTitle + elsewhere
    }

    // MARK: Montre-moi

    /// Emmène sur la page de l'étape et pose le halo. Les étapes s'enchaînent
    /// d'elles-mêmes, une par une, avec le temps de lire entre deux.
    func show(_ article: GuideArticle, services: ServiceContainer) {
        fade?.cancel()
        let steps = article.steps.filter { $0.section != nil }
        guard !steps.isEmpty else { return }

        fade = Task { @MainActor in
            for step in steps {
                if let section = step.section { services.pendingSidebar = section }
                showing = step.text
                // Le temps que la page se dessine avant de l'éclairer : poser
                // le halo sur une vue qui n'existe pas encore ne l'éclaire pas.
                try? await Task.sleep(for: .milliseconds(260))
                guard !Task.isCancelled else { return }
                spotlight = step.anchor

                // Assez pour lire une phrase, pas assez pour s'ennuyer.
                try? await Task.sleep(for: .seconds(2.6))
                guard !Task.isCancelled else { return }
            }
            spotlight = nil
            showing = nil
        }
    }

    func stopShowing() {
        fade?.cancel()
        fade = nil
        spotlight = nil
        showing = nil
    }
}

// MARK: - Les repères

/// La position des vues repérées, remontée jusqu'à la racine.
struct GuideAnchorKey: PreferenceKey {
    static let defaultValue: [String: Anchor<CGRect>] = [:]
    static func reduce(value: inout [String: Anchor<CGRect>],
                       nextValue: () -> [String: Anchor<CGRect>]) {
        value.merge(nextValue()) { _, new in new }
    }
}

extension View {
    /// Marque cette vue d'un nom que le guide pourra éclairer. Sans effet tant
    /// que personne ne le demande : c'est une préférence, pas une décoration.
    func guideAnchor(_ name: String) -> some View {
        anchorPreference(key: GuideAnchorKey.self, value: .bounds) { [name: $0] }
    }
}

/// LE HALO. Un trait, pas un voile : masquer le reste de l'écran empêcherait de
/// comprendre OÙ se trouve ce qu'on montre, et c'est précisément la question.
struct GuideSpotlight: View {
    let rect: CGRect

    @State private var breathing = false

    var body: some View {
        RoundedRectangle(cornerRadius: 10, style: .continuous)
            .stroke(Color.accentColor, lineWidth: 2)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.accentColor.opacity(0.10))
            )
            .frame(width: rect.width + 10, height: rect.height + 10)
            .position(x: rect.midX, y: rect.midY)
            .opacity(breathing ? 1 : 0.45)
            .animation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true), value: breathing)
            .allowsHitTesting(false)
            .onAppear { breathing = true }
    }
}
