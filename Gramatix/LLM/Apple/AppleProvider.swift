//
//  AppleProvider.swift
//  Gramatix
//
//  LE MODÈLE D'APPLE, SUR CE MAC, SANS CLÉ.
//
//  Demandé par emm le 29 décembre : « j'aimerais l'implémenter que si jamais
//  les gens ne veulent pas mettre d'API, qu'ils aient quand même le choix
//  d'avoir un minimum avec Apple Intelligence ».
//
//  CE QUE ÇA CHANGE VRAIMENT. Jusqu'ici, la toute première chose que Gramatix
//  demandait à quelqu'un qui venait de l'installer était d'aller se créer un
//  compte ailleurs, d'y fabriquer une clé, et de la coller. C'est un mur avant
//  la première phrase corrigée, et beaucoup de gens s'arrêtent là. Avec ce
//  fournisseur, l'application fonctionne à l'instant où on l'ouvre, et la clé
//  devient ce qu'elle aurait toujours dû être : un choix qu'on fait quand on
//  veut la partie apprentissage.
//
//  CE N'EST PAS UNE AUTRE VERSION DE L'APPLICATION, c'est une connexion de
//  plus dans la liste. Deux versions voudraient dire deux bases de code, deux
//  séries de bugs et deux publications à chaque correction.
//
//  ON DIT CE QU'IL NE SAIT PAS FAIRE. Le modèle embarqué fait trois milliards
//  de paramètres : il corrige, reformule et trouve des synonymes très bien,
//  parce que ce sont des tâches de FORME sur un texte qu'on lui donne. Il est
//  mauvais sur l'étymologie, les faux amis et la prononciation en API, parce
//  que ce sont des tâches de CONNAISSANCE, et qu'un petit modèle ne répond
//  jamais « je ne sais pas » : il invente. Une étymologie inventée est pire
//  qu'une étymologie absente, parce qu'on la croit. Ces actions-là ne sont donc
//  pas proposées du tout quand c'est ce fournisseur qui répond.
//
//  LA FENÊTRE EST PETITE, 4096 jetons sur macOS 26, et elle compte tout :
//  instructions, texte, et réponse. Apple précise qu'en japonais, chinois et
//  coréen c'est environ UN caractère par jeton, contre trois ou quatre en
//  alphabet latin. Le texte trop long est donc refusé avec un message clair
//  plutôt que tronqué en silence : une correction amputée au milieu d'une
//  phrase est pire qu'un refus.
//

import Foundation

#if canImport(FoundationModels)
import FoundationModels
#endif

/// Le fournisseur embarqué. Aucune clé, aucun réseau, rien ne quitte le Mac.
struct AppleProvider: LLMProvider {

    let backend: LLMBackend = .apple

    var isReady: Bool { AppleProvider.availability == .ready }

    // MARK: Disponibilité

    enum Availability: Equatable {
        case ready
        /// Ce Mac ne peut pas faire tourner le modèle (puce trop ancienne).
        case deviceNotEligible
        /// Apple Intelligence n'est pas activé dans les Réglages Système.
        case notEnabled
        /// Le modèle est en cours de téléchargement, ou pas encore prêt.
        case notReady
        /// Cette version de macOS n'expose pas de modèle aux applications.
        case unsupportedSystem

        var explanation: BoardText {
            switch self {
            case .ready:
                return BoardText(en: "Ready, on this Mac.", fr: "Prêt, sur ce Mac.")
            case .deviceNotEligible:
                return BoardText(
                    en: "This Mac cannot run Apple's on-device model. It needs Apple silicon.",
                    fr: "Ce Mac ne peut pas faire tourner le modèle embarqué d'Apple. Il faut une puce Apple.")
            case .notEnabled:
                return BoardText(
                    en: "Apple Intelligence is off. Turn it on in System Settings, then come back.",
                    fr: "Apple Intelligence est désactivé. Active-le dans les Réglages Système, puis reviens.")
            case .notReady:
                return BoardText(
                    en: "The model is still downloading. This can take a while the first time.",
                    fr: "Le modèle est encore en cours de téléchargement. C'est long la première fois.")
            case .unsupportedSystem:
                return BoardText(
                    en: "This version of macOS does not offer an on-device model to apps.",
                    fr: "Cette version de macOS ne propose pas de modèle embarqué aux applications.")
            }
        }
    }

    /// L'état du modèle, lu à chaque fois : il change quand la personne active
    /// Apple Intelligence ou quand le téléchargement se termine, et une valeur
    /// gardée en mémoire resterait fausse jusqu'au prochain lancement.
    static var availability: Availability {
        #if canImport(FoundationModels)
        switch SystemLanguageModel.default.availability {
        case .available:
            return .ready
        case .unavailable(let reason):
            switch reason {
            case .deviceNotEligible:           return .deviceNotEligible
            case .appleIntelligenceNotEnabled: return .notEnabled
            case .modelNotReady:               return .notReady
            @unknown default:                  return .notReady
            }
        }
        #else
        return .unsupportedSystem
        #endif
    }

    // MARK: L'appel

    func complete(
        system: String,
        user: String,
        onToken: @Sendable @escaping (String) -> Void,
        onUsage: (@Sendable (_ promptTokens: Int?, _ completionTokens: Int?, _ estimated: Int) -> Void)?
    ) async throws -> String {

        #if canImport(FoundationModels)
        guard Self.availability == .ready else {
            throw AppleModelError.unavailable(Self.availability)
        }

        let session = LanguageModelSession(instructions: system)
        let answer: String
        do {
            answer = try await session.respond(to: user).content
        } catch {
            // LA FENÊTRE PLEINE A SON PROPRE MESSAGE. « generation error » ne
            // dit rien à personne ; « ton texte est trop long pour le modèle
            // de ce Mac » dit quoi faire, c'est-à-dire sélectionner moins.
            if "\(error)".contains("exceededContextWindowSize") {
                throw AppleModelError.textTooLong
            }
            throw error
        }

        onToken(answer)

        // PAS DE COMPTE EXACT, ET C'EST NORMAL : rien n'est facturé, rien n'est
        // envoyé. L'estimation existe seulement pour que la page API affiche la
        // même sorte de chiffre pour toutes les connexions.
        onUsage?(nil, nil, (system.count + user.count + answer.count) / 4)
        return answer
        #else
        throw AppleModelError.unavailable(.unsupportedSystem)
        #endif
    }
}

enum AppleModelError: LocalizedError {
    case unavailable(AppleProvider.Availability)
    case textTooLong

    var errorDescription: String? {
        switch self {
        case .unavailable(let state):
            return bt(state.explanation)
        case .textTooLong:
            return bt(BoardText(
                en: "That text is too long for the model on this Mac. Select a shorter passage, or connect an AI.",
                fr: "Ce texte est trop long pour le modèle de ce Mac. Sélectionne un passage plus court, ou connecte une IA."))
        }
    }
}
