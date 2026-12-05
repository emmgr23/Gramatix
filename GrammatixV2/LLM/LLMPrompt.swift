//
//  LLMPrompt.swift
//  GrammatixV2
//
//  Le couple (consigne système, message utilisateur) qu'un fournisseur attend.
//  Vivait dans `PromptBuilder`, supprimé en V2 : son unique appelant était une
//  fonction que plus personne n'appelait depuis le passage à l'appel combiné.
//

import Foundation

struct LLMPrompt {
    let system: String
    let user: String
}