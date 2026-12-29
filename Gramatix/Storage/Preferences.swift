//
//  Preferences.swift
//  Gramatix
//
//  Non-sensitive user settings (UserDefaults). API keys live in the Keychain,
//  never here.
//

import Foundation
import Combine

/// Which version of the Dock icon to display. `auto` follows the system
/// appearance (light/dark); the others force one variant.
enum DockIconTheme: String, CaseIterable, Identifiable {
    case auto, light, dark
    var id: String { rawValue }
    var label: String {
        switch self {
        case .auto:  return "Automatic"
        case .light: return "Light"
        case .dark:  return "Dark"
        }
    }
}

@MainActor
final class Preferences: ObservableObject {

    private enum Keys {
        static let backend = "activeBackend"
        static let cloudModel = "cloudModel"
        static let localModel = "localModelID"
        static let triggerHold = "triggerHoldSeconds"
        static let enabledTasks = "enabledTasks"
        static let hotKeyCode = "hotKeyKeyCode"
        static let hotKeyMods = "hotKeyModifiers"
        static let hotKeyModOnly = "hotKeyModifierOnly"
        static let customBaseURL = "customBaseURL"
        static let customAppName = "customAppName"
        static let customModel = "customModel"
        static let widgets = "panelWidgets"      // legacy — read once for migration
        static let cards = "workspaceCards"
        static let activeCard = "activeCardID"
        static let panelWidth = "panelWidth"
        static let dismissOutside = "dismissOnOutsideClick"
        static let cardZoom = "cardZoom"
        static let userSizedCard = "userSizedCard"
        static let cardBgOpacity = "cardBackgroundOpacity"
        static let cardBgBlur = "cardBackgroundBlur"
        static let cardBgShade = "cardBackgroundShade"
        static let cardActionColors = "cardActionColors"
        static let closeAfterReplace = "closeAfterReplace"
        static let closeOnLeft = "closeButtonOnLeft"
        static let cardAppearanceMigrated = "cardAppearanceMigrated"
        static let historyLimit = "historyLimit"
        static let priorityLanguages = "priorityLanguages"
        static let lessonsInTargetLanguage = "lessonsInTargetLanguage"
        static let profiles = "apiProfiles"
        static let activeProfile = "activeProfileID"          // legacy single (migration)
        static let activeProfiles = "activeProfileIDs"        // ordered list (priority)
        static let appLanguage = "appLanguage"
        static let showDockIcon = "showDockIcon"
        static let dockIconTheme = "dockIconTheme"
        static let liquidGlassWindow = "liquidGlassWindow"
        static let liquidGlassWindowOpacity = "liquidGlassWindowOpacity"
    }

    /// Languages the app itself can speak (interface + default language of the
    /// rule/card explanations). Explanations work for ALL of these today (the
    /// AI writes them); interface translations arrive catalog by catalog.
    static let appLanguages = ["English", "French", "Spanish", "Portuguese",
                               "Italian", "German", "Dutch", "Russian",
                               "Greek", "Korean"]

    /// Nom anglais de langue → code ISO. Source de vérité UNIQUE : cette table
    /// était dupliquée dans quatre fichiers (Preferences ×2, ConversationView,
    /// PronunciationView) et une divergence n'aurait cassé qu'un seul endroit.
    static let languageCodes: [String: String] = [
        "English": "en", "French": "fr", "Spanish": "es",
        "Portuguese": "pt", "Italian": "it", "German": "de",
        "Dutch": "nl", "Russian": "ru", "Greek": "el", "Korean": "ko"
    ]

    /// LE DÉMÉNAGEMENT DES RÉGLAGES PASSE PAR ICI, ET L'ORDRE EST VOULU.
    /// `Gramatix` s'appelait `Grammatix` et a changé d'identifiant de paquet le
    /// 05/12, ce qui l'a fait repartir sur un domaine `UserDefaults` vide. Les
    /// propriétés stockées s'initialisent dans l'ordre de déclaration, et
    /// celle-ci précède toutes celles qui lisent une clé : le déménagement est
    /// donc terminé avant la première lecture. Voir `BundleRename`.
    private let defaults: UserDefaults = {
        BundleRename.migrateIfNeeded()
        return .standard
    }()

    @Published var activeBackend: LLMBackend {
        didSet { defaults.set(activeBackend.rawValue, forKey: Keys.backend) }
    }

    /// Model identifier for the active cloud backend (e.g. "claude-opus-4-8").
    @Published var cloudModel: String {
        didSet { defaults.set(cloudModel, forKey: Keys.cloudModel) }
    }

    /// Hugging Face repo id for the active local model (used later by MLX).
    @Published var localModelID: String {
        didSet { defaults.set(localModelID, forKey: Keys.localModel) }
    }

    @Published var triggerHoldSeconds: TimeInterval {
        didSet { defaults.set(triggerHoldSeconds, forKey: Keys.triggerHold) }
    }

    // --- Triggers ---
    // (Les préférences V1 `longRightClickEnabled` / `triggerMode` /
    //  `triggerButton` ont été retirées : plus personne ne les lisait, le
    //  moniteur souris est toujours actif et toujours sur le clic droit.)

    /// True when the keyboard trigger is a single held modifier key (no combo).
    @Published var hotKeyIsModifierOnly: Bool {
        didSet { defaults.set(hotKeyIsModifierOnly, forKey: Keys.hotKeyModOnly) }
    }

    /// Virtual key code of the custom global shortcut (-1 = none).
    @Published var hotKeyKeyCode: Int {
        didSet { defaults.set(hotKeyKeyCode, forKey: Keys.hotKeyCode) }
    }

    /// NSEvent.ModifierFlags rawValue of the custom global shortcut.
    @Published var hotKeyModifiers: Int {
        didSet { defaults.set(hotKeyModifiers, forKey: Keys.hotKeyMods) }
    }

    // --- Custom (OpenAI-compatible) API ---

    /// Display name of the custom provider (e.g. "AlterHQ").
    @Published var customAppName: String {
        didSet { defaults.set(customAppName, forKey: Keys.customAppName) }
    }

    /// Base URL of the custom API (e.g. "https://alterhq.com/api/v1").
    @Published var customBaseURL: String {
        didSet { defaults.set(customBaseURL, forKey: Keys.customBaseURL) }
    }

    /// Selected model id on the custom API.
    @Published var customModel: String {
        didSet { defaults.set(customModel, forKey: Keys.customModel) }
    }

    // --- Connection profiles ---

    /// Saved API connections. Newest first. One is connected at a time.
    @Published var profiles: [APIProfile] {
        didSet {
            if let data = try? JSONEncoder().encode(profiles) {
                defaults.set(data, forKey: Keys.profiles)
            }
        }
    }

    /// Up to this many connections may be active (pooled) at once.
    let maxActiveConnections = 3

    /// The connected profiles' ids, in PRIORITY order (first = highest priority /
    /// primary). Pooling & failover use the whole list; single-connection code
    /// keeps working via `activeProfileID` (the primary).
    @Published var activeProfileIDs: [UUID] = [] {
        didSet {
            let raw = activeProfileIDs.map { $0.uuidString }
            defaults.set(raw, forKey: Keys.activeProfiles)
            // Mirror the primary into the legacy key (kept for older readers).
            if let first = activeProfileIDs.first { defaults.set(first.uuidString, forKey: Keys.activeProfile) }
            else { defaults.removeObject(forKey: Keys.activeProfile) }
        }
    }

    /// The primary (highest-priority) connected profile id — the single-connection
    /// notion, derived from the list so all existing code keeps working.
    var activeProfileID: UUID? { activeProfileIDs.first }

    var activeProfile: APIProfile? { profiles.first { $0.id == activeProfileID } }

    /// All connected profiles, in priority order.
    var activeProfiles: [APIProfile] {
        activeProfileIDs.compactMap { id in profiles.first { $0.id == id } }
    }

    func isConnected(_ id: UUID) -> Bool { activeProfileIDs.contains(id) }

    /// Create or update a profile (newest goes to the top). Optionally saves a key.
    func upsertProfile(_ profile: APIProfile, apiKey: String?) {
        // NE JAMAIS journaliser de matériel de clé (ni longueur ni suffixe) :
        // les logs sont persistés en clair et joints aux rapports de bug.
        let keyDesc = apiKey.map { $0.isEmpty ? "empty" : "provided" } ?? "nil"
        GramatixLog.log("api", "upsertProfile id=\(profile.id.uuidString.prefix(8)) name=\"\(profile.name)\" model=\(profile.model) key=\(keyDesc) account=\(profile.keychainAccount)")
        if let key = apiKey, !key.isEmpty {
            KeychainService.saveSecret(key, account: profile.keychainAccount)
        }
        if let idx = profiles.firstIndex(where: { $0.id == profile.id }) {
            GramatixLog.log("api", "upsertProfile — UPDATING existing profile at index \(idx)")
            profiles[idx] = profile
            if activeProfileID == profile.id { applyActive(profile) }
        } else {
            GramatixLog.log("api", "upsertProfile — INSERTING new profile (no id match among \(profiles.count))")
            profiles.insert(profile, at: 0)
        }
    }

    /// Connect a profile: it joins the active pool (at the lowest priority). Capped
    /// at `maxActiveConnections`. The highest-priority connection stays primary.
    func connect(_ profile: APIProfile) {
        guard !activeProfileIDs.contains(profile.id) else { return }
        guard activeProfileIDs.count < maxActiveConnections else { return }
        activeProfileIDs.append(profile.id)
        if let primary = activeProfiles.first { applyActive(primary) }
    }

    /// Disconnect ONE profile from the pool.
    func disconnect(_ profile: APIProfile) {
        activeProfileIDs.removeAll { $0 == profile.id }
        if let primary = activeProfiles.first { applyActive(primary) }
    }

    /// Disconnect everything (no engine connected).
    func disconnect() { activeProfileIDs = [] }

    /// Set a connection's priority DIRECTLY to slot `index` (0 = highest). The
    /// others shift to make room — pick "Priority 1" on a connection and whatever
    /// was #1 slides down. Drives the tap-to-choose priority menu.
    func setActivePriority(_ profile: APIProfile, to index: Int) {
        guard let current = activeProfileIDs.firstIndex(of: profile.id) else { return }
        var list = activeProfileIDs
        list.remove(at: current)
        list.insert(profile.id, at: min(max(index, 0), list.count))
        activeProfileIDs = list
        if let primary = activeProfiles.first { applyActive(primary) }
    }

    /// Reorder the active pool (drag priority). first = highest priority.
    /// (Manual reorder so Preferences needn't import SwiftUI.)
    func moveActiveProfiles(fromOffsets: IndexSet, toOffset: Int) {
        var list = activeProfileIDs
        let moving = fromOffsets.sorted().map { list[$0] }
        for i in fromOffsets.sorted(by: >) { list.remove(at: i) }
        let adjusted = toOffset - fromOffsets.filter { $0 < toOffset }.count
        list.insert(contentsOf: moving, at: min(max(adjusted, 0), list.count))
        activeProfileIDs = list
        if let primary = activeProfiles.first { applyActive(primary) }
    }

    func deleteProfile(_ id: UUID) {
        KeychainService.deleteSecret(account: "profile.\(id.uuidString)")
        profiles.removeAll { $0.id == id }
        if activeProfileIDs.contains(id) {
            activeProfileIDs.removeAll { $0 == id }
            if let primary = activeProfiles.first { applyActive(primary) }
        }
    }

    /// Apply a profile to the underlying active-backend settings the router reads.
    private func applyActive(_ profile: APIProfile) {
        if let key = KeychainService.loadSecret(account: profile.keychainAccount) {
            KeychainService.save(key, for: profile.backend)
        }
        activeBackend = profile.backend
        cloudModel = profile.model
        if profile.backend == .custom {
            customAppName = profile.name
            customBaseURL = profile.baseURL
            customModel = profile.model
        }
    }

    // --- Floating panel customization ---

    /// The workspace: all cards the user has composed.
    @Published var cards: [Card] {
        didSet {
            if let data = try? JSONEncoder().encode(cards) {
                defaults.set(data, forKey: Keys.cards)
            }
        }
    }

    /// The card shown when the panel is triggered (chosen from the menu bar).
    @Published var activeCardID: UUID {
        didSet { defaults.set(activeCardID.uuidString, forKey: Keys.activeCard) }
    }

    /// The currently active card (falls back to the first card).
    var activeCard: Card {
        cards.first(where: { $0.id == activeCardID }) ?? cards.first ?? Card.defaults[0]
    }

    /// Human-readable description of the active engine + model, e.g.
    /// "Local · gemma-4-e4b-it-4bit", "Claude · claude-opus-4-8", "AlterHQ · …".
    var activeEngineDescription: String {
        switch activeBackend {
        case .local:
            let name = localModelID.split(separator: "/").last.map(String.init) ?? localModelID
            return "Local · \(name)"
        case .custom:
            let app = customAppName.isEmpty ? "Custom API" : customAppName
            return customModel.isEmpty ? app : "\(app) · \(customModel)"
        default:
            return "\(activeBackend.displayName) · \(cloudModel)"
        }
    }

    /// MÉMOIRE DE FORME (2026-08-08) : la largeur logique laissée par la
    /// DERNIÈRE carte fermée ou remplacée. Ce n'est plus un réglage choisi dans
    /// une préférence : `FloatingPanelController.rememberCardState()` l'écrit à
    /// chaque fin de carte, et chaque nouvelle carte s'ouvre exactement à cette
    /// largeur (avec `cardZoom` pour le zoom). Le double-clic sur la poignée la
    /// ramène à la largeur d'usine.
    @Published var panelWidth: Double {
        didSet { defaults.set(panelWidth, forKey: Keys.panelWidth) }
    }

    /// When true (default), clicking outside the floating card dismisses it (and
    /// the close button is hidden). When false, the card stays and shows a close
    /// button.
    @Published var dismissOnOutsideClick: Bool {
        didSet { defaults.set(dismissOnOutsideClick, forKey: Keys.dismissOutside) }
    }

    /// Last card zoom set via the resize grip — reused for the next card so a
    /// resized card stays resized across new cards and app restarts.
    @Published var cardZoom: Double {
        didSet { defaults.set(cardZoom, forKey: Keys.cardZoom) }
    }

    /// True once the user has sized a card with the grip. From then on every new
    /// card opens at the chosen width (`panelWidth`) — the smart auto-fit only
    /// clamps it to the card-shape ratio bounds instead of re-deciding it — until
    /// the grip is double-clicked, which hands sizing back to the auto-fit.
    @Published var userSizedCard: Bool {
        didSet { defaults.set(userSizedCard, forKey: Keys.userSizedCard) }
    }

    /// Card background solidity: 0 = pure glass (very see-through), 1 = almost
    /// solid. Higher values keep the card readable over light/busy backgrounds.
    @Published var cardBackgroundOpacity: Double {
        didSet { defaults.set(cardBackgroundOpacity, forKey: Keys.cardBgOpacity) }
    }

    /// Card base shade — one of three dark presets: black (0.05), the original
    /// macOS grey (0.13), or a lighter grey (0.22). Kept dark so the card's light
    /// text stays readable.
    @Published var cardBackgroundShade: Double {
        didSet { defaults.set(cardBackgroundShade, forKey: Keys.cardBgShade) }
    }

    /// Colour the card's sections (coloured title + tinted background), or keep a
    /// clean minimal look (no fills, thin separators, accent-coloured titles only).
    /// Applies to the floating card, its live preview, and the editor rows.
    @Published var cardActionColors: Bool {
        didSet { defaults.set(cardActionColors, forKey: Keys.cardActionColors) }
    }

    /// Close the floating card after replacing text (⇄), or keep it open so you
    /// can inject several times / keep working. Default: close (the quick flow).
    @Published var closeAfterReplace: Bool {
        didSet { defaults.set(closeAfterReplace, forKey: Keys.closeAfterReplace) }
    }

    /// Background blur radius for the card (points). 0 = no blur.
    @Published var cardBackgroundBlur: Double {
        didSet { defaults.set(cardBackgroundBlur, forKey: Keys.cardBgBlur) }
    }

    /// Close button on the LEFT (macOS-style) instead of the right.
    @Published var closeButtonOnLeft: Bool {
        didSet { defaults.set(closeButtonOnLeft, forKey: Keys.closeOnLeft) }
    }

    /// How many History entries to keep (oldest are dropped beyond this). 50...200.
    @Published var historyLimit: Int {
        didSet { defaults.set(historyLimit, forKey: Keys.historyLimit) }
    }

    /// The user's languages, in priority order. Used to disambiguate which
    /// language an isolated/ambiguous word is in (prefer the highest priority).
    @Published var priorityLanguages: [String] {
        didSet { defaults.set(priorityLanguages, forKey: Keys.priorityLanguages) }
    }

    /// The app's language: the language of the interface AND the default
    /// language of rule/card explanations. Stored as the English language name
    /// used everywhere in the app ("French", "English"…).
    @Published var appLanguage: String {
        didSet {
            defaults.set(appLanguage, forKey: Keys.appLanguage)
            // Steer the SYSTEM localization too (String Catalog translations):
            // effective at next launch. Languages without a translation yet
            // fall back to English gracefully.
            if let code = Self.languageCodes[appLanguage] {
                defaults.set([code, "en"], forKey: "AppleLanguages")
            }
        }
    }

    /// Write Learning grammar lessons in the language being LEARNED (full
    /// immersion). Off (default) = explain in the app language above.
    @Published var lessonsInTargetLanguage: Bool {
        didSet { defaults.set(lessonsInTargetLanguage, forKey: Keys.lessonsInTargetLanguage) }
    }

    /// Show the app icon in the Dock. Off (default) = menu-bar only (accessory).
    /// The menu-bar icon is always present regardless of this setting.
    @Published var showDockIcon: Bool {
        didSet { defaults.set(showDockIcon, forKey: Keys.showDockIcon) }
    }

    /// Which Dock icon variant to show (Automatic follows the system appearance).
    @Published var dockIconTheme: DockIconTheme {
        didSet { defaults.set(dockIconTheme.rawValue, forKey: Keys.dockIconTheme) }
    }

    /// Experimental Liquid Glass look for the MAIN window (macOS 26): the window
    /// becomes translucent (title bar included) and refracts the desktop. Off
    /// (default) = the standard opaque window. Per-card glass is separate.
    @Published var liquidGlassWindow: Bool {
        didSet { defaults.set(liquidGlassWindow, forKey: Keys.liquidGlassWindow) }
    }

    /// Darkening laid over the Liquid Glass window backdrop: 0 = pure, clear glass
    /// (max desktop refraction); higher = a darker, more solid, more readable
    /// frosted glass. Only used when `liquidGlassWindow` is on.
    @Published var liquidGlassWindowOpacity: Double {
        didSet { defaults.set(liquidGlassWindowOpacity, forKey: Keys.liquidGlassWindowOpacity) }
    }

    init() {
        // Cloud-first: default to Gemini (best free tier). Local is no longer a
        // user-facing engine, so migrate any saved local selection to Gemini.
        let storedBackend = LLMBackend(rawValue: defaults.string(forKey: Keys.backend) ?? "") ?? .gemini
        let resolvedBackend: LLMBackend = storedBackend == .local ? .gemini : storedBackend
        self.activeBackend = resolvedBackend
        let loadedCloudModel = defaults.string(forKey: Keys.cloudModel) ?? ""
        self.cloudModel = loadedCloudModel
        self.localModelID = defaults.string(forKey: Keys.localModel) ?? "mlx-community/Qwen3-4B-4bit"
        // 0,6 s ET PAS 1,0. Un clic droit ordinaire dure entre 60 et 150 ms, donc
        // 600 ms met le déclencheur très largement hors de portée d'un clic
        // involontaire. Une seconde, en revanche, dépasse ce qu'on tient
        // naturellement : le 7 août, un maintien de 866 ms a été mesuré, jugé
        // long par celui qui le faisait, et pourtant refusé par le seuil.
        // Le réglage reste ajustable dans Général, section Trigger.
        let hold = defaults.double(forKey: Keys.triggerHold)
        self.triggerHoldSeconds = hold > 0 ? hold : 0.6
        self.hotKeyKeyCode = defaults.object(forKey: Keys.hotKeyCode) == nil
            ? -1 : defaults.integer(forKey: Keys.hotKeyCode)
        self.hotKeyModifiers = defaults.integer(forKey: Keys.hotKeyMods)
        self.hotKeyIsModifierOnly = defaults.bool(forKey: Keys.hotKeyModOnly)
        let loadedCustomAppName = defaults.string(forKey: Keys.customAppName) ?? ""
        self.customAppName = loadedCustomAppName
        let loadedCustomBaseURL = defaults.string(forKey: Keys.customBaseURL) ?? ""
        self.customBaseURL = loadedCustomBaseURL
        let loadedCustomModel = defaults.string(forKey: Keys.customModel) ?? ""
        self.customModel = loadedCustomModel

        // Connection profiles — load, or migrate the current connection into one
        // so the user keeps any working setup. (Uses only locals — `self` stored
        // properties aren't all initialized yet.)
        //
        // DÉCODAGE ÉLÉMENT PAR ÉLÉMENT (LossyArray) : un profil corrompu est
        // ignoré au lieu de faire échouer tout le tableau. En strict, l'échec
        // global envoyait l'init en migration, et la première sauvegarde
        // écrasait définitivement toutes les connexions de l'utilisateur.
        let loadedProfiles: [APIProfile]
        if let data = defaults.data(forKey: Keys.profiles),
           let decoded = try? JSONDecoder().decode(LossyArray<APIProfile>.self, from: data) {
            loadedProfiles = decoded.elements
        } else {
            let b = resolvedBackend
            let hasKey = KeychainService.hasKey(for: b) || (b == .custom && !loadedCustomBaseURL.isEmpty)
            if hasKey {
                let pname = b == .custom ? (loadedCustomAppName.isEmpty ? "Custom" : loadedCustomAppName) : b.displayName
                let pmodel = b == .custom ? loadedCustomModel : loadedCloudModel
                let profile = APIProfile(name: pname, backend: b, model: pmodel,
                                         baseURL: b == .custom ? loadedCustomBaseURL : "")
                if let key = KeychainService.load(for: b) {
                    KeychainService.saveSecret(key, account: profile.keychainAccount)
                }
                loadedProfiles = [profile]
            } else {
                loadedProfiles = []
            }
        }
        self.profiles = loadedProfiles
        // Active pool (ordered by priority). Load the list; migrate from the legacy
        // single-id key when the list is absent; fall back to the first profile.
        let validIDs = Set(loadedProfiles.map { $0.id })
        if let raw = defaults.array(forKey: Keys.activeProfiles) as? [String] {
            self.activeProfileIDs = raw.compactMap { UUID(uuidString: $0) }.filter { validIDs.contains($0) }
        } else if let stored = defaults.string(forKey: Keys.activeProfile),
                  let uid = UUID(uuidString: stored), validIDs.contains(uid) {
            self.activeProfileIDs = [uid]
        } else if let first = loadedProfiles.first {
            self.activeProfileIDs = [first.id]
        } else {
            self.activeProfileIDs = []
        }

        // Workspace cards — load, or migrate from the legacy single widget list,
        // or fall back to the defaults. LossyArray : une carte corrompue est
        // ignorée, jamais tout le workspace.
        let loadedCards: [Card]
        if let data = defaults.data(forKey: Keys.cards),
           let decoded = try? JSONDecoder().decode(LossyArray<Card>.self, from: data),
           !decoded.elements.isEmpty {
            loadedCards = decoded.elements
        } else if let old = defaults.data(forKey: Keys.widgets),
                  let oldWidgets = try? JSONDecoder().decode([WidgetSpec].self, from: old),
                  !oldWidgets.isEmpty {
            loadedCards = [Card(name: "My Card", actions: Card.actions(fromWidgets: oldWidgets))]
        } else {
            loadedCards = Card.defaults
        }
        self.cards = loadedCards

        if let stored = defaults.string(forKey: Keys.activeCard),
           let uid = UUID(uuidString: stored),
           loadedCards.contains(where: { $0.id == uid }) {
            self.activeCardID = uid
        } else {
            self.activeCardID = loadedCards.first?.id ?? UUID()
        }

        let w = defaults.double(forKey: Keys.panelWidth)
        self.panelWidth = w > 0 ? w : 420
        self.dismissOnOutsideClick = defaults.object(forKey: Keys.dismissOutside) == nil
            ? true : defaults.bool(forKey: Keys.dismissOutside)
        let zoom = defaults.double(forKey: Keys.cardZoom)
        self.cardZoom = zoom > 0 ? zoom : 1.0
        self.userSizedCard = defaults.bool(forKey: Keys.userSizedCard)
        self.cardBackgroundOpacity = defaults.object(forKey: Keys.cardBgOpacity) == nil
            ? 0.45 : defaults.double(forKey: Keys.cardBgOpacity)
        self.cardBackgroundBlur = defaults.object(forKey: Keys.cardBgBlur) == nil
            ? 22 : defaults.double(forKey: Keys.cardBgBlur)
        self.cardBackgroundShade = defaults.object(forKey: Keys.cardBgShade) == nil
            ? 0.13 : defaults.double(forKey: Keys.cardBgShade)
        self.cardActionColors = defaults.object(forKey: Keys.cardActionColors) == nil
            ? true : defaults.bool(forKey: Keys.cardActionColors)
        self.closeAfterReplace = defaults.object(forKey: Keys.closeAfterReplace) == nil
            ? true : defaults.bool(forKey: Keys.closeAfterReplace)
        self.closeButtonOnLeft = defaults.bool(forKey: Keys.closeOnLeft)
        let storedLimit = defaults.object(forKey: Keys.historyLimit) == nil ? 100 : defaults.integer(forKey: Keys.historyLimit)
        self.historyLimit = min(max(storedLimit, 50), 200)
        self.priorityLanguages = defaults.stringArray(forKey: Keys.priorityLanguages) ?? []
        self.lessonsInTargetLanguage = defaults.bool(forKey: Keys.lessonsInTargetLanguage)
        // App language: an EXPLICIT choice, never automatic — English until the
        // user picks otherwise in General. The AppleLanguages pin below stops
        // macOS from auto-matching the system language behind the user's back.
        let chosen = defaults.string(forKey: Keys.appLanguage) ?? "English"
        self.appLanguage = chosen
        // Même forme que le `didSet` de `appLanguage` : [code, "en"], pour que
        // le repli anglais soit identique que la langue vienne d'être choisie
        // ou qu'elle soit relue au lancement.
        defaults.set([Self.languageCodes[chosen] ?? "en", "en"], forKey: "AppleLanguages")
        // Dock icon: hidden by default (background utility). Theme follows the
        // system appearance unless the user forces Light or Dark.
        self.showDockIcon = defaults.bool(forKey: Keys.showDockIcon)
        self.dockIconTheme = DockIconTheme(rawValue: defaults.string(forKey: Keys.dockIconTheme) ?? "") ?? .auto
        // Liquid Glass window is the default look on first launch; users who prefer
        // the classic opaque window turn it off in General → Appearance.
        self.liquidGlassWindow = defaults.object(forKey: Keys.liquidGlassWindow) == nil
            ? true : defaults.bool(forKey: Keys.liquidGlassWindow)
        self.liquidGlassWindowOpacity = defaults.double(forKey: Keys.liquidGlassWindowOpacity)

        // One-time migration: the floating-card look & behaviour used to be global.
        // Copy it onto every existing card so upgrading never resets a user's look.
        if !defaults.bool(forKey: Keys.cardAppearanceMigrated) {
            let global = CardAppearance(
                showColors: cardActionColors,
                dismissOnOutsideClick: dismissOnOutsideClick,
                closeAfterReplace: closeAfterReplace,
                closeButtonOnLeft: closeButtonOnLeft,
                backgroundShade: cardBackgroundShade,
                backgroundOpacity: cardBackgroundOpacity,
                backgroundBlur: cardBackgroundBlur)
            let migrated = cards.map { card -> Card in
                var c = card; c.appearance = global; return c
            }
            self.cards = migrated
            // didSet doesn't fire during init, so persist the migrated cards here.
            if let data = try? JSONEncoder().encode(migrated) {
                defaults.set(data, forKey: Keys.cards)
            }
            defaults.set(true, forKey: Keys.cardAppearanceMigrated)
        }
    }

    /// Default model id suggested for a given cloud backend.
    func defaultModel(for backend: LLMBackend) -> String {
        switch backend {
        // Pas de nom de modèle : c'est celui qu'Apple a installé, et il n'y a
        // rien à choisir ni à écrire.
        case .apple:   return ""
        case .local:   return "mlx-community/Qwen3-4B-4bit"
        case .claude:  return "claude-opus-4-8"
        case .openAI:  return "gpt-4o"
        case .gemini:  return "gemini-3-flash"
        case .groq:    return "openai/gpt-oss-120b"
        case .cerebras: return "llama-4-scout-17b-16e-instruct"
        case .mistral: return "mistral-small-latest"
        case .grok:    return "grok-2-latest"
        case .custom:  return customModel
        }
    }
}

/// Décode chaque élément d'un tableau indépendamment : un élément corrompu est
/// ignoré au lieu de faire échouer tout le tableau. C'est la défense contre le
/// motif « décodage raté → état vide → la prochaine sauvegarde écrase tout ».
struct LossyArray<Element: Decodable>: Decodable {
    var elements: [Element]

    private struct AnyDecodable: Decodable {}

    init(from decoder: Decoder) throws {
        var container = try decoder.unkeyedContainer()
        var out: [Element] = []
        while !container.isAtEnd {
            if let value = try? container.decode(Element.self) {
                out.append(value)
            } else {
                // Consommer l'élément illisible pour avancer dans le tableau.
                _ = try? container.decode(AnyDecodable.self)
            }
        }
        elements = out
    }
}
