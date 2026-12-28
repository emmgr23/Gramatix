//
//  UpdateCard.swift
//  Gramatix
//
//  LE BLOC DE MISE À JOUR, DANS LES RÉGLAGES GÉNÉRAUX.
//
//  Portée de la carte de Vigyl. Elle a quatre visages, et un seul à la fois :
//
//    AU REPOS     le numéro de version, un bouton pour chercher maintenant, et
//                 l'interrupteur de la recherche quotidienne.
//    UNE VERSION  son numéro, ses notes de version, et le bouton qui installe.
//    EN COURS     ce qui se passe, une barre, et Annuler tant que le
//                 remplacement n'a pas commencé.
//    ÉCHEC        ce qui a bloqué, en une phrase, et de quoi réessayer.
//
//  POURQUOI LA PHRASE D'ÉCHEC EST ENTIÈRE ET PAS « une erreur est survenue ».
//  Les raisons d'arrêt de `AppUpdate` sont toutes écrites pour être lues par
//  quelqu'un : « le fichier reçu n'est pas celui que GitHub annonce »,
//  « macOS refuserait de lancer la nouvelle version ». Les masquer derrière un
//  message générique obligerait à ouvrir le journal pour savoir si c'est le
//  réseau, la signature ou le disque.
//

import SwiftUI

struct UpdateCard: View {

    @ObservedObject private var update = AppUpdate.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            switch update.state {
            case .idle, .failed:
                atRest
            case .ready(let release):
                available(release)
            case .running(let step):
                running(step)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: Au repos

    private var atRest: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Text(bt(BoardPhrase.updateCurrent)
                        .replacingOccurrences(of: "{v}", with: AppUpdate.version))
                    .font(.system(size: 13))
                Spacer(minLength: 8)
                if update.checking { CardSpinner() }
                Button(bt(BoardPhrase.updateCheckNow)) { update.checkNow() }
                    .disabled(update.checking)
            }

            if case .failed(let why) = update.state {
                Label(why, systemImage: "exclamationmark.triangle")
                    .font(.system(size: 12))
                    .foregroundStyle(BoardStyle.dim)
                    .fixedSize(horizontal: false, vertical: true)
            } else if let answer = update.answer {
                Text(answer)
                    .font(.system(size: 12))
                    .foregroundStyle(BoardStyle.dim)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Toggle(isOn: $update.daily) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(bt(BoardPhrase.updateDaily)).font(.system(size: 12.5))
                    Text(bt(BoardPhrase.updateDailyWhy))
                        .font(.system(size: 11.5))
                        .foregroundStyle(BoardStyle.dim)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .toggleStyle(.checkbox)
        }
    }

    // MARK: Une version attend

    private func available(_ release: AppUpdate.Release) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "arrow.down.circle.fill")
                    .foregroundStyle(Color.accentColor)
                Text(bt(BoardPhrase.updateReady)
                        .replacingOccurrences(of: "{v}", with: release.version))
                    .font(.system(size: 13.5, weight: .semibold))
                Spacer(minLength: 8)
                Link(bt(BoardPhrase.updateNotesPage), destination: release.page)
                    .font(.system(size: 12))
                Button(bt(BoardPhrase.updateInstall)) { update.install() }
                    .buttonStyle(.borderedProminent)
            }

            if !release.notes.isEmpty {
                ScrollView {
                    Text(release.notes)
                        .font(.system(size: 12))
                        .foregroundStyle(BoardStyle.dim)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                        .padding(10)
                }
                // 140 points : quelques lignes de notes, et au delà on défile
                // plutôt que de pousser le reste des réglages hors de l'écran.
                .frame(maxHeight: 140)
                .boardCard(10)
            }

            Text(bt(BoardPhrase.updateHow))
                .font(.system(size: 11.5))
                .foregroundStyle(BoardStyle.faint)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: Pendant

    private func running(_ step: AppUpdate.Step) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                CardSpinner()
                Text(bt(label(step))).font(.system(size: 13))
                Spacer(minLength: 8)
                if step != .replacing {
                    Button(bt(BoardPhrase.cancel)) { update.cancel() }
                }
            }
            ProgressView(value: update.progress)
                .progressViewStyle(.linear)
        }
    }

    private func label(_ step: AppUpdate.Step) -> BoardText {
        switch step {
        case .downloading: return BoardPhrase.updateDownloading
        case .checking:    return BoardPhrase.updateChecking
        case .replacing:   return BoardPhrase.updateReplacing
        }
    }
}
