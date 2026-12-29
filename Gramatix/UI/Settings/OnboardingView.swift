//
//  OnboardingView.swift
//  Gramatix
//
//  First-run wizard. The biggest friction for a bring-your-own-key app is the
//  setup, so this walks the user through it in a few guided steps: grant
//  Accessibility, connect a FREE AI (with a "get a key" link), a word on
//  languages, then done. Shown once (gated by @AppStorage "onboardingCompleted").
//

import SwiftUI

struct OnboardingView: View {
    @EnvironmentObject var services: ServiceContainer
    let onFinish: () -> Void

    @State private var step = 0
    private let lastStep = 4

    // Connect step
    @State private var chosenModule: AIModule?
    @State private var apiKey = ""
    @State private var reveal = false
    @State private var connecting = false

    private var freeModules: [AIModule] { AIModuleCatalog.all.filter { $0.backend.hasFreeTier } }

    var body: some View {
        VStack(spacing: 0) {
            // Progress dots
            HStack(spacing: 8) {
                ForEach(0...lastStep, id: \.self) { i in
                    Circle()
                        .fill(i == step ? Color.accentColor : Color.primary.opacity(0.15))
                        .frame(width: 7, height: 7)
                }
            }
            .padding(.top, 22)

            ScrollView { content.padding(28) }
                .frame(maxHeight: .infinity)

            Divider()
            footer.padding(16)
        }
        .frame(width: 580, height: 600)
    }

    @ViewBuilder private var content: some View {
        switch step {
        case 0: welcome
        case 1: accessibility
        case 2: connect
        case 3: languages
        default: done
        }
    }

    // MARK: Steps

    private var welcome: some View {
        VStack(spacing: 16) {
            Image(systemName: "pencil.and.scribble")
                .font(.system(size: 52)).foregroundStyle(Color.accentColor)
            Text("Welcome to Gramatix").font(.largeTitle.weight(.bold))
            Text("Select any text anywhere on your Mac, hold right-click, and get an instant correction, translation, grammar explanation and more — in a floating card. Let's set it up in a minute.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
    }

    private var accessibility: some View {
        VStack(alignment: .leading, spacing: 16) {
            stepHeader("Allow Accessibility", "Gramatix needs macOS Accessibility to read the text you select and to place the correction back. Nothing is recorded — it's used only at the moment you trigger it.")
            HStack(spacing: 10) {
                Image(systemName: services.permissions.isTrusted ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                    .foregroundStyle(services.permissions.isTrusted ? .green : .orange)
                Text(services.permissions.isTrusted ? "Accessibility is granted." : "Not granted yet.")
                Spacer()
                if !services.permissions.isTrusted {
                    Button("Open System Settings") { services.permissions.openSystemSettings() }
                        .buttonStyle(.borderedProminent)
                }
            }
            .padding(12)
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))
            Text("You can grant it now or later — the app will keep reminding you until it's on.")
                .rowHint()
        }
    }

    private var connect: some View {
        VStack(alignment: .leading, spacing: 16) {

            // CE QUI MARCHE DÉJÀ, AVANT CE QU'IL FAUDRAIT FAIRE. Cet écran
            // ouvrait sur « connecte une IA » : une tâche, avant même d'avoir
            // montré que l'application fonctionne. Depuis qu'Apple est branché
            // tout seul, la vérité est plus simple : ça marche déjà, et une clé
            // ajoute quelque chose. Il faut le dire dans cet ordre.
            if services.preferences.profiles.contains(where: { $0.backend == .apple }) {
                appleAlready
            }

            stepHeader(services.preferences.profiles.isEmpty
                       ? "Connect a free AI"
                       : "Want everything? Connect an AI",
                       services.preferences.profiles.isEmpty
                       ? "Gramatix uses an AI model you connect with your own key. The free tiers are plenty for everyday use and need no credit card. Pick one:"
                       : "Optional, and free: the tiers below need no credit card. They unlock the grammar rules, the explanations and the practice cards, which need more reasoning than a small on-device model can give.")

            if services.preferences.activeProfile != nil {
                Label("Connected: \(services.preferences.activeProfile!.name)", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
            }

            if let module = chosenModule {
                // Key entry for the chosen provider.
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Button { chosenModule = nil; apiKey = "" } label: {
                            Label(module.name, systemImage: "chevron.left")
                        }
                        .buttonStyle(.plain).font(.subheadline.weight(.semibold))
                        Spacer()
                        if module.backend.apiKeyURL != nil {
                            Link(destination: module.backend.apiKeyURL!) {
                                Label("Get a free key", systemImage: "arrow.up.right.square")
                            }.font(.caption)
                        }
                    }
                    HStack(spacing: 8) {
                        Group {
                            if reveal { TextField("Paste your API key", text: $apiKey) }
                            else { SecureField("Paste your API key", text: $apiKey) }
                        }.textFieldStyle(.roundedBorder)
                        Button { reveal.toggle() } label: { Image(systemName: reveal ? "eye.slash" : "eye") }
                            .buttonStyle(.plain).foregroundStyle(.secondary)
                    }
                    Button {
                        connectChosen(module)
                    } label: {
                        if connecting { CardSpinner() }
                        else { Text("Connect \(module.name)") }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(apiKey.trimmingCharacters(in: .whitespaces).isEmpty || connecting)
                }
                .padding(12)
                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))
            } else {
                ForEach(freeModules) { module in
                    Button { chosenModule = module } label: {
                        HStack(spacing: 12) {
                            Image(systemName: module.iconSystem)
                                .font(.title3).frame(width: 30, height: 30)
                                .foregroundStyle(.tint).background(.tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(module.name).font(.subheadline.weight(.semibold))
                                Text(module.summary).rowHint()
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer()
                            Image(systemName: "chevron.right").foregroundStyle(.tertiary)
                        }
                        .padding(12)
                        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    /// Ce que la personne a DÉJÀ, sans rien avoir fait, et ce qui lui manque.
    /// Dit dans cet ordre : d'abord ce qui marche, ensuite ce qui s'ajoute.
    private var appleAlready: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 9) {
                Image(systemName: "checkmark.seal.fill")
                    .foregroundStyle(.green)
                Text("Apple Intelligence is already connected")
                    .font(.system(size: 13.5, weight: .semibold))
            }

            Text("Nothing to set up, nothing to pay, and nothing leaves your Mac. It corrects, translates, rephrases, changes tone, and finds synonyms, right now.")
                .rowHint()

            // LA LIMITE EST DITE ICI, PAS DÉCOUVERTE PLUS TARD. Un petit modèle
            // ne répond jamais « je ne sais pas » : il invente. Les actions qui
            // demandent de la connaissance ne lui sont donc pas confiées, et il
            // vaut mieux l'apprendre maintenant que devant une étymologie
            // fausse.
            Text("What it does not do: grammar rules, explanations, practice cards, etymology, false friends and pronunciation. Those need a connected AI.")
                .rowHint()
        }
        .padding(13)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.green.opacity(0.07), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.green.opacity(0.25)))
    }

    private var languages: some View {
        VStack(alignment: .leading, spacing: 16) {
            stepHeader("Your languages", "Nothing to set here — Gramatix detects the language of whatever you correct. The first time it sees a new language, it asks (from the Profile tab) whether to learn its grammar. Correction and translation always work for every language.")
            Label("Grammar learning is opt-in, per language, whenever you want it.", systemImage: "graduationcap.fill")
                .font(.callout).foregroundStyle(.secondary)
        }
    }

    /// LE DERNIER ÉCRAN ENSEIGNE LE GESTE, il ne l'évoque plus. Il disait
    /// « HOLD right-click for about a second » : une phrase grise, à l'endroit
    /// où l'on a cessé de lire, et une durée fausse par-dessus le marché, le
    /// réglage d'usine étant à 0,3 s. Voir OnboardingGesture.
    private var done: some View {
        VStack(spacing: 20) {
            VStack(spacing: 6) {
                Text("You're all set").font(.title2.weight(.bold))
                Text("There is only one gesture to learn.")
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)

            OnboardingGesture(holdSeconds: services.preferences.triggerHoldSeconds)
        }
    }

    private func stepHeader(_ title: String, _ subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.title2.weight(.bold))
            Text(subtitle).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: Footer nav

    private var footer: some View {
        HStack {
            if step > 0 {
                Button("Back") { step -= 1 }
            }
            Spacer()
            // Un seul bouton de sortie par écran. Le dernier en portait deux,
            // « Finish » et « Start using Gramatix », qui faisaient la même
            // chose : deux fois le même choix n'est pas un choix.
            if step < lastStep {
                Button("Skip setup") { onFinish() }
                    .buttonStyle(.plain).foregroundStyle(.secondary)
                Button("Next") { step += 1 }
                    .buttonStyle(.borderedProminent)
            } else {
                Button("Start using Gramatix") { onFinish() }
                    .buttonStyle(.borderedProminent)
            }
        }
    }

    private func connectChosen(_ module: AIModule) {
        connecting = true
        let profile = APIProfile(name: module.name, backend: module.backend, model: "")
        services.preferences.upsertProfile(profile, apiKey: apiKey)
        services.preferences.connect(profile)
        connecting = false
        step = 3   // advance to languages after connecting
    }
}
