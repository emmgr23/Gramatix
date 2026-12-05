//
//  KeychainService.swift
//  Gramatix
//
//  Secure storage for API keys. One generic-password item per backend, keyed by
//  a stable service + account. Never stores secrets in UserDefaults.
//

import Foundation
import Security

enum KeychainService {

    // LE NOM DU SERVICE NE SUIT PAS LE RENOMMAGE DE L'APPLICATION (05/12).
    //
    // « SyntaX » est le nom de chantier d'avant Gramatix. Il reste ici, et
    // partout ailleurs il est parti. La raison est simple : une entrée du
    // trousseau se retrouve par son couple service + compte. Changer le
    // service rendrait invisibles toutes les clés d'API déjà enregistrées, qui
    // resteraient dans le trousseau sans que l'application sache les lire, et
    // il faudrait les recoller une par une. Le nom est laid, il est interne,
    // et il coûte moins cher que ce qu'il protège.
    private static let service = "emm.SyntaX.apikey"

    static func save(_ value: String, for backend: LLMBackend) {
        let account = backend.rawValue
        guard let data = value.data(using: .utf8) else { return }

        // Remove any existing item first.
        delete(for: backend)

        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock
        ]
        var status = SecItemAdd(query as CFDictionary, nil)
        // MÊME BLINDAGE QUE `saveSecret` : si un item hérité (attributs
        // différents) a survécu au delete, Add renvoie errSecDuplicateItem et
        // l'ANCIENNE clé resterait servie au routeur, sans aucun symptôme.
        // Update en place pour que la nouvelle clé gagne toujours.
        if status == errSecDuplicateItem {
            let matchQuery: [String: Any] = [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: service,
                kSecAttrAccount as String: account
            ]
            status = SecItemUpdate(matchQuery as CFDictionary,
                                   [kSecValueData as String: data] as CFDictionary)
        }
        if status != errSecSuccess {
            GramatixLog.log("api", "keychain save [\(account)] FAILED status=\(status)")
        }
    }

    static func load(for backend: LLMBackend) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: backend.rawValue,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data,
              let string = String(data: data, encoding: .utf8) else { return nil }
        return string
    }

    static func delete(for backend: LLMBackend) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: backend.rawValue
        ]
        SecItemDelete(query as CFDictionary)
    }

    static func hasKey(for backend: LLMBackend) -> Bool {
        load(for: backend) != nil
    }

    // MARK: Generic secrets (e.g. Hugging Face token)

    static func saveSecret(_ value: String, account: String) {
        guard let data = value.data(using: .utf8) else {
            GramatixLog.log("api", "keychain saveSecret [\(account)] — value not UTF-8, aborted")
            return
        }
        // Delete any existing item first (capture the status), then add the new one.
        let delQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        let delStatus = SecItemDelete(delQuery as CFDictionary)
        let addQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock
        ]
        var addStatus = SecItemAdd(addQuery as CFDictionary, nil)
        // BULLETPROOF: if a stale item survived the delete (a legacy entry with
        // different attributes, as happened on an old profile), Add returns
        // errSecDuplicateItem and the OLD value would persist. Overwrite it in
        // place with Update so the new key ALWAYS wins.
        if addStatus == errSecDuplicateItem {
            let matchQuery: [String: Any] = [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: service,
                kSecAttrAccount as String: account
            ]
            let updateStatus = SecItemUpdate(matchQuery as CFDictionary,
                                             [kSecValueData as String: data] as CFDictionary)
            GramatixLog.log("api", "keychain saveSecret [\(account)] — Add hit duplicate; Update status=\(updateStatus)")
            addStatus = updateStatus
        }
        // AUCUN matériel de clé dans les logs (ni longueur ni suffixe) : ils
        // sont persistés en clair 5 jours et joints aux rapports de bug.
        GramatixLog.log("api", "keychain saveSecret [\(account)] delStatus=\(delStatus) addStatus=\(addStatus)")
    }

    static func loadSecret(account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess,
              let data = item as? Data,
              let string = String(data: data, encoding: .utf8) else {
            GramatixLog.log("api", "keychain loadSecret [\(account)] — not found (status=\(status))")
            return nil
        }
        // Pas de log en cas de succès : cette fonction est appelée à CHAQUE
        // requête LLM, et l'ancienne ligne (longueur + 4 derniers caractères de
        // la clé) saturait le journal ET fuyait du matériel de clé dans les
        // rapports de bug.
        return string
    }

    static func deleteSecret(account: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)
    }
}
