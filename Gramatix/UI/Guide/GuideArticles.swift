//
//  GuideArticles.swift
//  Gramatix
//
//  CE QUI EST ÉCRIT DANS LE GUIDE.
//
//  UN CHAPITRE PAR PAGE DE L'APPLICATION, et dans l'ordre où l'on rencontre
//  les choses : on commence par faire marcher le geste, on corrige, puis on
//  règle. Personne n'arrive en se demandant comment fonctionne la mémoire ; on
//  arrive en se demandant pourquoi rien ne se passe.
//
//  CHAQUE ARTICLE RÉPOND D'ABORD, puis montre. La réponse tient en une ou deux
//  phrases, avant les étapes : qui ne lit que la première ligne doit déjà
//  savoir quoi faire. Les étapes sont là pour la main, pas pour la
//  compréhension.
//
//  ON N'ÉCRIT PAS CE QUE L'INTERFACE DIT DÉJÀ. Un article qui paraphrase le
//  libellé d'un bouton ne sert à rien et vieillit mal. On écrit ce qu'elle ne
//  peut pas dire : pourquoi ça existe, ce qui se passe après, et ce qui
//  surprend.
//

import Foundation

enum GuideArticles {

    static let chapters: [GuideChapter] = [

        // MARK: 1. Faire marcher le geste

        GuideChapter(id: "start", title: "Getting started", symbol: "sparkles", articles: [

            GuideArticle(
                "gesture",
                "How do I correct a text?",
                "Select the text anywhere on your Mac, then hold the right mouse button. The card appears at your cursor with the correction.",
                steps: [
                    GuideStep("Select a sentence in any app: a browser, Mail, Notes, a code editor."),
                    GuideStep("Hold the right mouse button down, without moving, until the card opens."),
                    GuideStep("The hold time is yours to set, here.", section: .general, anchor: "general.hold"),
                ],
                note: "Nothing is sent anywhere until you trigger it. Gramatix reads the selection at that moment, and only then."),

            GuideArticle(
                "nothing-happens",
                "I hold the right button and nothing happens",
                "Almost always the Accessibility permission. macOS attaches it to one exact copy of an app, so it is lost whenever the app is renamed, moved, or replaced by a different build.",
                steps: [
                    GuideStep("Check the line at the top of General: it says granted, or it does not.",
                              section: .general, anchor: "general.permissions"),
                    GuideStep("If it is missing, the button next to it opens the right pane of System Settings."),
                    GuideStep("Tick Gramatix in the list, and remove any older entry with the same name."),
                ],
                note: "Running two copies of Gramatix, one installed and one from a build folder, is the usual cause of a permission that seems to come and go."),

            GuideArticle(
                "connect",
                "Do I need to pay for an AI?",
                "No. Gramatix talks to an AI you connect with your own key, and several providers have a free tier that needs no credit card.",
                steps: [
                    GuideStep("Open the API page and look at Add a connection.",
                              section: .integrations, anchor: "api.add"),
                    GuideStep("Pick one marked Free tier, follow its link, create a key, paste it."),
                    GuideStep("Your connections at the top shows what is active.",
                              section: .integrations, anchor: "api.connections"),
                ],
                note: "The key is stored in your Mac's Keychain. It never passes through any server of mine, because there is no server of mine."),

            GuideArticle(
                "apple",
                "Do I have to connect an AI at all?",
                "No. Apple Intelligence is connected for you on first launch, on this Mac, with no key and no account. It corrects, translates, rephrases, changes tone and finds synonyms.",
                steps: [
                    GuideStep("It appears like any other connection, at the top of the list.",
                              section: .integrations, anchor: "api.connections"),
                ],
                note: "What it does not do: grammar rules, explanations, practice cards, etymology, false friends and pronunciation. A model that small does not say \"I do not know\", it invents, so those actions are simply not offered to it. Connect any AI and they come back."),

            GuideArticle(
                "tutorial",
                "Can I see the first-run guide again?",
                "Yes, at any time, from General. It walks through the permission, the connection and the gesture.",
                steps: [
                    GuideStep("The button is in the Tutorial section of General.",
                              section: .general, anchor: "general.tutorial"),
                ]),
        ]),

        // MARK: 2. La carte

        GuideChapter(id: "card", title: "The card", symbol: "rectangle.on.rectangle", articles: [

            GuideArticle(
                "replace",
                "How do I put the correction back into my text?",
                "Click the corrected text in the card. It replaces your selection where you made it, in the app you came from.",
                note: "If the app refuses to be written into, which happens in some editors, copy the text instead: the card can do that too."),

            GuideArticle(
                "sections",
                "What are the sections of the card?",
                "Each section is one action: correct, explain the rules, translate, find synonyms, rephrase. You choose which ones appear, and in what order.",
                steps: [
                    GuideStep("A card's actions are listed here, and drag to reorder them.",
                              section: .workspace, anchor: "cards.actions"),
                ]),

            GuideArticle(
                "resize",
                "Can I resize the card?",
                "Yes, by its bottom-right handle. The size is remembered for the next card, and a double-click on the handle brings it back to its usual width.",
                note: "Beyond a certain width the card stops growing and starts zooming, because past that point every extra point of width is just empty glass next to short lines."),
        ]),

        // MARK: 3. Les cartes

        GuideChapter(id: "cards", title: "Cards", symbol: "square.stack.3d.up.fill", articles: [

            GuideArticle(
                "what-card",
                "What is a card, exactly?",
                "A card is a set of actions with a name and a shortcut. One for writing, one for translating, one for a language you are learning: you switch between them instead of changing your settings.",
                steps: [
                    GuideStep("Your cards are listed at the top of the Cards page.",
                              section: .workspace, anchor: "cards.list"),
                    GuideStep("New card creates one you can shape.",
                              section: .workspace, anchor: "cards.new"),
                ]),

            GuideArticle(
                "card-shortcut",
                "How do I open one card rather than another?",
                "Give it a shortcut. The bare trigger opens your default card; a card with a shortcut opens when you hold that shortcut instead.",
                steps: [
                    GuideStep("The name and the shortcut of a card live in This card.",
                              section: .workspace, anchor: "cards.meta"),
                ]),

            GuideArticle(
                "card-look",
                "Can I change how the card looks?",
                "Yes: glass or solid, light or dark, text size, where the close button sits, and whether the card closes by itself after replacing your text.",
                steps: [
                    GuideStep("Everything about the look is in This card, under the name.",
                              section: .workspace, anchor: "cards.meta"),
                ]),
        ]),

        // MARK: 4. Apprendre

        GuideChapter(id: "learn", title: "Learning", symbol: "graduationcap.fill", articles: [

            GuideArticle(
                "rules",
                "Where do my grammar rules come from?",
                "From your own mistakes. When Gramatix corrects something, it can write the rule behind the correction, in your language, with your sentence as the example.",
                note: "Rule quality follows the model. A small free model sometimes writes a clumsy rule; any rule can be regenerated later with a better model, and nothing is lost."),

            GuideArticle(
                "precision",
                "What does Precision mean?",
                "The share of your words that came out without a mistake. It is the number to watch: it moves slowly and it means something, unlike a daily count.",
                steps: [
                    GuideStep("Per language, with the trend over the last thirty days.",
                              section: .profile, anchor: "profile.languages"),
                ],
                note: "Clean, next to it, is the share of whole sentences with no mistake at all. The two differ, and that is normal: one long sentence with one typo is almost clean by words and not clean at all by sentences."),

            GuideArticle(
                "memory",
                "What is Memory for?",
                "Things Gramatix should remember about you in a given language: your first name, how formal you want to be, words you refuse to translate.",
                steps: [
                    GuideStep("Add a language, then write what should be remembered in it.",
                              section: .memory, anchor: "memory.add"),
                ],
                note: "Memory is applied to every correction and translation in that language. It stays on your Mac."),
        ]),

        // MARK: 5. Retrouver

        GuideChapter(id: "history", title: "History", symbol: "clock.arrow.circlepath", articles: [

            GuideArticle(
                "find-again",
                "Can I find a correction I made yesterday?",
                "Yes. Everything that went through a card is kept locally, and reopening an entry brings back the card as it was.",
                steps: [
                    GuideStep("The list is here, newest first.", section: .history, anchor: "history.list"),
                ]),

            GuideArticle(
                "history-privacy",
                "Is my history sent anywhere?",
                "No. It is a file on your Mac. Nothing in Gramatix uploads it, and you can clear it whenever you like."),
        ]),

        // MARK: 6. Les connexions

        GuideChapter(id: "api", title: "Connections", symbol: "puzzlepiece.extension.fill", articles: [

            GuideArticle(
                "several",
                "Why would I connect more than one AI?",
                "For the days a provider is down or rate-limits you. Gramatix falls back to the next connection instead of failing.",
                steps: [
                    GuideStep("Each connection can be enabled, edited or removed here.",
                              section: .integrations, anchor: "api.connections"),
                ]),

            GuideArticle(
                "usage",
                "How much am I using?",
                "Per connection, as tokens and requests, with a thirty-day chart. It is an estimate when the provider does not report its own numbers.",
                note: "Reset clears the running total for that connection. It does not touch anything on the provider's side."),

            GuideArticle(
                "which-model",
                "Which model should I pick?",
                "Any of them corrects and translates well, free ones included. The difference shows in the learning content: rules, explanations and practice cards need real reasoning.",
                note: "Start free. You can regenerate your rules with a stronger model later, one click, nothing lost."),
        ]),

        // MARK: 7. Réglages et vie privée

        GuideChapter(id: "settings", title: "Settings and privacy", symbol: "gearshape.fill", articles: [

            GuideArticle(
                "trigger-change",
                "Can I use the keyboard instead of the mouse?",
                "Yes, and both at once. The keyboard trigger works alongside the mouse, and it never loses your selection.",
                steps: [
                    GuideStep("Mouse, keyboard and hold time are all in Trigger.",
                              section: .general, anchor: "general.trigger"),
                ]),

            GuideArticle(
                "what-leaves",
                "What leaves my Mac?",
                "The text you select, at the moment you trigger a card, to the AI you connected. Nothing else: no account, no telemetry, no history, no activity log.",
                note: "Gramatix has no server. There is nowhere for your text to go except the provider whose key you pasted."),

            GuideArticle(
                "dock",
                "Can I hide it from the Dock?",
                "Yes. Off, Gramatix lives in the menu bar only, which is how most people run it.",
                steps: [
                    GuideStep("Show icon in the Dock, under Appearance.",
                              section: .general, anchor: "general.appearance"),
                ]),

            GuideArticle(
                "languages",
                "How does it know which language I wrote in?",
                "It detects it. You never pick a language to correct; you only say which ones matter to you, so ties are resolved your way.",
                steps: [
                    GuideStep("My languages, in priority order.",
                              section: .general, anchor: "general.languages"),
                ]),
        ]),

        // MARK: 8. Mises à jour et aide

        GuideChapter(id: "help", title: "Updates and help", symbol: "arrow.down.circle.fill", articles: [

            GuideArticle(
                "update",
                "How do updates work?",
                "Gramatix asks GitHub once a day whether a newer version exists. When one does, the menu-bar icon pulses and a small window offers it.",
                steps: [
                    GuideStep("The same card lives in General, with the daily check you can turn off.",
                              section: .general, anchor: "general.update"),
                ],
                note: "Nothing installs by itself. An update is checked five ways, signature and notarisation included, and still waits for your click."),

            GuideArticle(
                "report",
                "Something is broken. How do I tell you?",
                "From General: a private thread between you and me, with no account to create.",
                steps: [
                    GuideStep("Report a problem, next to Feature requests.",
                              section: .general, anchor: "general.feedback"),
                ],
                note: "Your activity log stays on your Mac: a report never carries it."),

            GuideArticle(
                "feature",
                "Can I ask for a feature?",
                "Yes, and vote on what others asked for. The list is public, the answers are mine.",
                steps: [
                    GuideStep("Feature requests, in General.",
                              section: .general, anchor: "general.feedback"),
                ]),

            GuideArticle(
                "open-source",
                "Is Gramatix really free?",
                "Yes, and open source. The whole code is on GitHub under its licence; you bring your own AI key, and that is the only thing that could ever cost you anything."),
        ]),
    ]
}
