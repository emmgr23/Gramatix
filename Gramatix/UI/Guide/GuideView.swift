//
//  GuideView.swift
//  Gramatix
//
//  LA PAGE AIDE.
//
//  Deux colonnes : à gauche les chapitres, un par domaine de l'application, à
//  droite ce qu'on lit. C'est la forme d'un sommaire, et un sommaire se lit
//  plus vite qu'une liste à plat de vingt-quatre questions.
//
//  LA RECHERCHE NE DEMANDE RIEN À UNE IA. Elle cherche dans le titre d'abord,
//  puis dans le corps, et c'est tout. Une aide qui aurait besoin d'une clé API
//  pour répondre à « comment je branche ma clé API » serait une mauvaise
//  plaisanterie.
//
//  « MONTRE-MOI » EST LE CŒUR. Un article qui a des étapes posées sur de vraies
//  pages peut les jouer : l'application change de page, un halo se pose sur le
//  bon réglage, une phrase explique, et on passe au suivant. C'est la seule
//  chose qu'une documentation en ligne ne fera jamais.
//

import SwiftUI

struct GuideView: View {

    @EnvironmentObject var services: ServiceContainer
    @ObservedObject private var guide = GramatixGuide.shared
    @State private var chapterID: String = GramatixGuide.chapters.first?.id ?? ""

    var body: some View {
        HStack(spacing: 0) {
            chapters
            Divider()
            reading
        }
    }

    // MARK: La colonne des chapitres

    private var chapters: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(GramatixGuide.chapters) { chapter in
                    Button {
                        guide.search = ""
                        guide.page = .chapter(chapter.id)
                        chapterID = chapter.id
                    } label: {
                        HStack(spacing: 9) {
                            Image(systemName: chapter.symbol)
                                .font(.system(size: 12))
                                .frame(width: 18)
                                .foregroundStyle(chapterID == chapter.id ? Color.accentColor : BoardStyle.dim)
                            Text(chapter.title)
                                .rowLabel()
                                .foregroundStyle(chapterID == chapter.id ? Color.primary : BoardStyle.dim)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background {
                            if chapterID == chapter.id {
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .fill(Color.primary.opacity(0.07))
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(12)
        }
        .frame(width: 212)
    }

    // MARK: La colonne de lecture

    private var reading: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                searchField

                if !guide.results().isEmpty {
                    results
                } else if case .article(let id) = guide.page, let article = GramatixGuide.article(id) {
                    detail(article)
                } else if guide.search.trimmingCharacters(in: .whitespaces).count >= 2 {
                    nothingFound
                } else {
                    list
                }
            }
            .padding(.horizontal, 26)
            .padding(.vertical, 20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(BoardStyle.dim)
            TextField("Search the guide", text: $guide.search)
                .textFieldStyle(.plain)
                .rowLabel()
            if !guide.search.isEmpty {
                Button { guide.search = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(BoardStyle.faint)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 8)
        .boardCard(9)
    }

    private var list: some View {
        let chapter = GramatixGuide.chapters.first { $0.id == chapterID }
        return VStack(alignment: .leading, spacing: 10) {
            if let chapter {
                Text(chapter.title)
                    .font(.system(size: 17, weight: .semibold))
                ForEach(chapter.articles) { article in
                    row(article)
                }
            }
        }
    }

    private var results: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("\(guide.results().count) answers")
                .rowMeta()
            ForEach(guide.results()) { article in
                row(article, showChapter: true)
            }
        }
    }

    private var nothingFound: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("Nothing in the guide about that")
                .font(.system(size: 14, weight: .medium))
            Text("Try a word you would see on screen. If it really is missing, Report a problem in General reaches me directly.")
                .rowHint()
        }
        .padding(.top, 8)
    }

    private func row(_ article: GuideArticle, showChapter: Bool = false) -> some View {
        Button {
            guide.page = .article(article.id)
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                if showChapter, let chapter = GramatixGuide.chapter(of: article.id) {
                    Text(chapter.title).rowMeta()
                }
                HStack(spacing: 8) {
                    Text(article.title).rowLabel()
                    Spacer(minLength: 8)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(BoardStyle.faint)
                }
                Text(article.answer)
                    .rowHint()
                    .lineLimit(2)
            }
            .padding(13)
            .frame(maxWidth: .infinity, alignment: .leading)
            .boardCard(10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: Un article

    private func detail(_ article: GuideArticle) -> some View {
        VStack(alignment: .leading, spacing: 15) {
            Button {
                guide.page = .chapter(chapterID)
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "chevron.left").font(.system(size: 10, weight: .semibold))
                    Text(GramatixGuide.chapter(of: article.id)?.title ?? "Back")
                }
                .rowMeta()
            }
            .buttonStyle(.plain)

            Text(article.title)
                .font(.system(size: 18, weight: .semibold))
                .fixedSize(horizontal: false, vertical: true)

            Text(article.answer)
                .font(.system(size: 13))
                .fixedSize(horizontal: false, vertical: true)

            if !article.steps.isEmpty {
                VStack(alignment: .leading, spacing: 9) {
                    ForEach(Array(article.steps.enumerated()), id: \.offset) { index, step in
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            Text("\(index + 1)")
                                .font(.system(size: 10.5, weight: .bold, design: .rounded))
                                .foregroundStyle(BoardStyle.dim)
                                .frame(width: 17, height: 17)
                                .background(Circle().fill(Color.primary.opacity(0.07)))
                            Text(step.text)
                                .font(.system(size: 12.5))
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 0)
                        }
                    }
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .boardCard(10)
            }

            if let note = article.note {
                HStack(alignment: .top, spacing: 9) {
                    Image(systemName: "info.circle")
                        .font(.system(size: 11))
                        .foregroundStyle(BoardStyle.faint)
                        .padding(.top, 1)
                    Text(note).rowHint()
                }
            }

            if article.canShow {
                Button {
                    guide.show(article, services: services)
                } label: {
                    Label("Show me", systemImage: "hand.point.up.left.fill")
                }
                .buttonStyle(.borderedProminent)
                .padding(.top, 2)
            }
        }
    }
}
