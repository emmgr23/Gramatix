//
//  OpenAICompatibleProvider.swift
//  Grammatix
//
//  One provider for every OpenAI-compatible chat API. Used for:
//    • OpenAI / ChatGPT  → https://api.openai.com/v1
//    • Grok (xAI)        → https://api.x.ai/v1
//    • Gemini (compat)   → https://generativelanguage.googleapis.com/v1beta/openai
//  All use the same /chat/completions SSE streaming format.
//

import Foundation

// ─────────────────────────────────────────────────────────────────────────────
//  LA SONDE DE FLUX
//
//  CE QUI SE PASSE PENDANT QUE L'ÉCRAN EST FIGÉ (2026-08-10).
//
//  « connexion 1.2s, 1er mot 27.0s » dit QUAND le premier mot arrive. Il ne dit
//  pas ce qui s'est passé entre les deux, et c'est précisément là que se joue
//  toute la question : pendant ces vingt-six secondes, soit le serveur n'envoie
//  rien du tout (il réfléchit, ou la passerelle retient la réponse jusqu'au
//  dernier mot), soit il envoie des lignes que nous recevons sans les compter
//  (des relances SSE, du raisonnement), soit nous les recevons et c'est nous qui
//  mettons du temps à les traiter.
//
//  Ces trois causes demandent trois réparations opposées, et aucune trace
//  existante ne permettait de les distinguer. Cette sonde le fait de deux
//  façons : elle bat toutes les deux secondes et demie PENDANT l'attente — donc
//  le journal montre en direct si des octets arrivent — et elle rend une
//  chronologie complète à la fin.
//
//  Elle est traversée par deux tâches (la boucle de lecture qui écrit, le
//  battement qui lit), d'où le verrou. Coût : une prise de verrou par ligne SSE,
//  invisible à côté d'un décodage JSON.
// ─────────────────────────────────────────────────────────────────────────────

private final class StreamProbe: @unchecked Sendable {
    struct Snapshot {
        var elapsed: TimeInterval
        var silence: TimeInterval
        var lines: Int
        var chunks: Int
        var reasoningChars: Int
        var phase: String
    }

    private let lock = NSLock()
    private let started: Date
    private var lastActivity: Date
    private var lines = 0
    private var chunks = 0
    private var reasoningChars = 0
    private var phase = "connexion"

    init(started: Date) {
        self.started = started
        self.lastActivity = started
    }

    func enter(_ name: String) {
        lock.lock(); phase = name; lastActivity = Date(); lock.unlock()
    }
    func sawLine() {
        lock.lock(); lines += 1; lastActivity = Date(); lock.unlock()
    }
    func sawChunk() {
        lock.lock(); chunks += 1; lock.unlock()
    }
    func sawReasoning(_ characters: Int) {
        lock.lock(); reasoningChars += characters; lock.unlock()
    }

    func snapshot() -> Snapshot {
        lock.lock(); defer { lock.unlock() }
        let now = Date()
        return Snapshot(elapsed: now.timeIntervalSince(started),
                        silence: now.timeIntervalSince(lastActivity),
                        lines: lines, chunks: chunks,
                        reasoningChars: reasoningChars, phase: phase)
    }
}

nonisolated struct OpenAICompatibleProvider: LLMProvider {

    /// Les modèles dont l'endpoint a refusé `reasoning_effort`. Mémorisé pour la
    /// durée de la session : on ne redemande pas ce qu'on sait déjà impossible.
    /// Un verrou suffit, l'ensemble est minuscule et touché une fois par modèle.
    /// Clé = backend + modèle : un refus sur un endpoint custom ne doit pas
    /// désactiver le paramètre sur l'endpoint officiel du même modèle.
    private static let reasoningLock = NSLock()

    // CE QUE L'APPLICATION APPREND DOIT SURVIVRE À UN REDÉMARRAGE (2026-08-10).
    //
    // Le journal du matin l'a montré sans détour. Le premier appel d'une session
    // découvre que le modèle raisonne en coulisse, le note, et prépare l'appel
    // suivant. Sauf que l'utilisateur teste, relance, reteste : chaque essai est
    // un premier appel, la leçon est réapprise à chaque fois et n'est JAMAIS
    // appliquée. Vingt secondes d'attente, deux fois de suite, pour une
    // optimisation qui existait déjà dans le code.
    //
    // Trois listes, gardées d'une session à l'autre. Elles ne contiennent qu'un
    // nom de fournisseur et un nom de modèle, rien de personnel.
    private static let observedKey = "llm.reasoning.observed"
    private static let rejectedKey = "llm.reasoning.rejected"
    private static let stubbornKey = "llm.reasoning.stubborn"

    private static func loadSet(_ key: String) -> Set<String> {
        Set(UserDefaults.standard.stringArray(forKey: key) ?? [])
    }
    private static func saveSet(_ set: Set<String>, _ key: String) {
        UserDefaults.standard.set(Array(set).sorted(), forKey: key)
    }

    private static var rejectedReasoning = Self.loadSet(Self.rejectedKey)
    fileprivate static func reasoningKey(_ backend: LLMBackend, _ model: String) -> String {
        "\(backend.rawValue)|\(model)"
    }
    fileprivate static func rejectsReasoningEffort(_ backend: LLMBackend, _ model: String) -> Bool {
        reasoningLock.lock(); defer { reasoningLock.unlock() }
        return rejectedReasoning.contains(reasoningKey(backend, model))
    }
    fileprivate static func markReasoningRejected(_ backend: LLMBackend, _ model: String) {
        reasoningLock.lock()
        rejectedReasoning.insert(reasoningKey(backend, model))
        saveSet(rejectedReasoning, rejectedKey)
        reasoningLock.unlock()
    }

    /// LES MODÈLES QUI RÉFLÉCHISSENT QUOI QU'ON LEUR DEMANDE (2026-08-10).
    ///
    /// `reasoning_effort` est une DEMANDE, pas un interrupteur. Une passerelle
    /// peut l'accepter sans broncher et continuer à faire réfléchir le modèle
    /// neuf mille caractères avant le premier mot de la réponse. Quand c'est le
    /// cas, il n'existe aucun réglage côté client qui raccourcisse l'attente :
    /// la seule réponse est de changer de modèle, et il faut le DIRE une fois,
    /// clairement, plutôt que de laisser l'utilisateur accuser l'application.
    private static var stubbornReasoning = Self.loadSet(Self.stubbornKey)
    fileprivate static func isReasoningStubborn(_ backend: LLMBackend, _ model: String) -> Bool {
        reasoningLock.lock(); defer { reasoningLock.unlock() }
        return stubbornReasoning.contains(reasoningKey(backend, model))
    }
    fileprivate static func markReasoningStubborn(_ backend: LLMBackend, _ model: String, characters: Int) {
        reasoningLock.lock()
        let inserted = stubbornReasoning.insert(reasoningKey(backend, model)).inserted
        if inserted { saveSet(stubbornReasoning, stubbornKey) }
        reasoningLock.unlock()
        if inserted {
            GrammatixLog.llm("⚠️ \(backend.displayName) « \(model) » a reçu reasoning_effort et a QUAND MÊME "
                + "réfléchi \(characters) caractères avant de répondre. Ce modèle, servi par cet endpoint, ne peut pas "
                + "être accéléré depuis l'application : choisissez-en un autre dans les réglages si la vitesse compte.")
        }
    }

    /// LES MODÈLES PRIS EN FLAGRANT DÉLIT DE RAISONNEMENT CACHÉ (2026-08-09).
    ///
    /// Le nom d'un modèle ne dit RIEN sur un endpoint agrégateur. Le journal du
    /// 9 août le prouve : « gpt-4-turbo » servi par AlterHQ a produit 809 tokens
    /// invisibles pour traduire cinq mots, et 3 810 pour conjuguer une phrase —
    /// vingt-trois secondes d'écran figé. Un vrai gpt-4-turbo ne raisonne pas ;
    /// la passerelle route ce nom vers autre chose, et elle est la seule à le
    /// savoir.
    ///
    /// La détection par nom est donc structurellement aveugle sur ces endpoints.
    /// On regarde à la place ce qui s'est RÉELLEMENT passé : dès qu'un appel
    /// révèle l'écart entre tokens facturés et réponse visible, le modèle est
    /// noté, et l'appel suivant part avec `reasoning_effort`. Une seule requête
    /// lente sert de leçon, pour toute la session.
    private static var observedReasoning = Self.loadSet(Self.observedKey)
    fileprivate static func hasObservedReasoning(_ backend: LLMBackend, _ model: String) -> Bool {
        reasoningLock.lock(); defer { reasoningLock.unlock() }
        return observedReasoning.contains(reasoningKey(backend, model))
    }
    fileprivate static func markReasoningObserved(_ backend: LLMBackend, _ model: String) {
        reasoningLock.lock()
        let inserted = observedReasoning.insert(reasoningKey(backend, model)).inserted
        if inserted { saveSet(observedReasoning, observedKey) }
        reasoningLock.unlock()
        if inserted {
            GrammatixLog.llm("ℹ️ \(backend.displayName) « \(model) » raisonne en coulisse — les prochains appels demanderont reasoning_effort")
        }
    }

    let backend: LLMBackend
    let baseURL: URL
    let apiKey: String
    let model: String
    /// When true, a 429 throws IMMEDIATELY instead of waiting Retry-After and
    /// retrying — used when this provider sits in a pool, so the router can fail
    /// over to the next connection instantly instead of blocking ~11s first. A
    /// lone connection keeps `false` (patient wait-and-retry, nothing to fall
    /// back to).
    var failFast: Bool = false

    var isReady: Bool { !apiKey.isEmpty }

    /// The model's HARD maximum OUTPUT tokens — sent as the completion budget so we
    /// use ALL the room a model allows (no fixed cap that truncates long texts) without
    /// overshooting a smaller model's real ceiling (which some providers reject). It's
    /// a ceiling, not a target: you only pay for the tokens actually produced.
    /// Le nom de modèle tel que l'endpoint compatible OpenAI l'attend.
    ///
    /// L'API native de Google nomme ses modèles « models/gemini-2.5-flash », et
    /// c'est sous cette forme que la liste des modèles les rend. Son endpoint
    /// COMPATIBLE, celui que nous utilisons, attend « gemini-2.5-flash » tout court
    /// et répond 400 sur l'autre. Le 6 août à 16:19 et 16:27, toutes les corrections
    /// passées par Gemini ont échoué pour ce seul préfixe. On l'enlève ici plutôt que
    /// de demander à l'utilisateur de corriger un champ qu'il n'a pas rempli
    /// lui-même.
    static func wireModel(_ model: String) -> String {
        model.hasPrefix("models/") ? String(model.dropFirst("models/".count)) : model
    }

    /// Familles « o1 / o3 / o4 » d'OpenAI, détectées SUR FRONTIÈRE et non par
    /// sous-chaîne : `contains("o1")` est exactement le piège « gemini contient
    /// mini » documenté dans ModelCapability, un identifiant futur contenant
    /// « o1 » au milieu serait mal classé.
    static func isOSeriesModel(_ m: String) -> Bool {
        for family in ["o1", "o3", "o4"] {
            if m == family || m.hasPrefix(family + "-") || m.contains("/\(family)-") {
                return true
            }
        }
        return false
    }

    static func maxOutputTokens(for model: String) -> Int {
        let m = model.lowercased()
        if m.contains("gpt-4o") || m.contains("gpt-4.1") || m.contains("chatgpt-4o") { return 16384 }
        if isOSeriesModel(m) { return 32768 }  // reasoning models
        if m.contains("gpt-4-turbo") { return 4096 }
        if m.contains("gpt-4") { return 8192 }
        if m.contains("gpt-3.5") { return 4096 }
        if m.contains("gemini") { return 8192 }
        if m.contains("grok") { return 8192 }
        if m.contains("llama") || m.contains("mixtral") || m.contains("gemma") || m.contains("qwen") { return 8192 }
        // Les modèles ouverts servis par Cerebras, Groq et consorts. Sans cette
        // ligne ils tombaient dans le défaut à 16 384, au-dessus de ce qu'ils
        // acceptent, et le serveur répondait 400 avant même de lire la question.
        if m.contains("gpt-oss") || m.contains("mistral") || m.contains("kimi")
            || m.contains("deepseek") || m.contains("glm") { return 8192 }
        return 16384   // unknown / custom: generous default (most modern models accept it)
    }

    func complete(
        system: String,
        user: String,
        onToken: @Sendable @escaping (String) -> Void,
        onUsage: (@Sendable (Int?, Int?, Int) -> Void)? = nil
    ) async throws -> String {
        guard !apiKey.isEmpty else { throw LLMError.missingAPIKey }

        let url = baseURL.appendingPathComponent("chat/completions")

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        // ── UNE CARTE NE RESTE PAS « EN CONNEXION » INDÉFINIMENT (2026-09-11).
        //
        // Aucun délai n'était fixé : URLSession appliquait ses 60 secondes par
        // défaut, et une connexion qui met la requête en file d'attente laissait
        // la carte tourner une minute entière avant de dire quoi que ce soit.
        // Le journal du 11 septembre montre trente secondes sans un seul octet.
        //
        // 25 secondes pour la RÉPONSE (l'en-tête, donc le moment où le serveur
        // commence enfin à parler), 120 pour la ressource entière : un flux long
        // reste possible, un serveur muet est abandonné vite, et le message
        // d'erreur arrive pendant que l'utilisateur regarde encore la carte.
        //
        // Et quand une AUTRE connexion attend derrière (`failFast`), douze
        // secondes suffisent : mieux vaut basculer que patienter, exactement
        // comme pour le 429 plus bas.
        request.timeoutInterval = failFast ? 12 : 25
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")

        // UNE HYPOTHÈSE ESSAYÉE PUIS RETIRÉE, ET LA MESURE QUI L'A TRANCHÉE
        // (2026-08-10).
        //
        // J'avais ajouté ici `Accept: text/event-stream` et surtout
        // `Accept-Encoding: identity`, en soupçonnant le décompresseur gzip
        // d'URLSession de retenir les morceaux du flux. La sonde a réfuté les
        // deux d'un coup : AVEC gzip, le flux arrivait déjà par 2 551 morceaux
        // progressifs, sans jamais s'interrompre plus de 0,6 seconde.
        //
        // Pire, ces deux en-têtes ont coïncidé avec un délai d'établissement qui
        // est passé de 1,3 à 4,4 secondes sur quatre appels consécutifs. Trois
        // secondes gratuites, pour corriger un problème qui n'existait pas. On
        // revient donc exactement à l'état mesuré à 1,3 seconde : la seule
        // conclusion défendable d'une hypothèse réfutée, c'est de la retirer.

        var body: [String: Any] = [
            "model": Self.wireModel(model),
            "stream": true,
            "messages": [
                ["role": "system", "content": system],
                ["role": "user", "content": user]
            ]
        ]
        // ALWAYS request an explicit output budget. Without it, the provider's
        // DEFAULT completion limit applies (Groq's is low), and a combined call —
        // or a reasoning model that "thinks" before writing — gets silently
        // TRUNCATED (finish_reason=length, sections missing from the panel).
        // OpenAI and Groq use the newer parameter name; the other compatible
        // endpoints (Gemini compat, xAI, Mistral, custom/local) use max_tokens.
        // Reasoning-capable models (Gemini's "thinking", etc.) spend part of the
        // budget BEFORE writing, so a tight cap truncates the visible answer. Give
        // the custom/Gemini path generous headroom; keep Groq modest (its free tier
        // caps completions low and would reject a large request).
        // AUTOMATIC, model-aware output ceiling: each model has a HARD maximum it can
        // generate (gpt-4o = 16384). We send THAT model's real max so a long selection
        // × 6 widgets uses all the room the model allows — never a fixed 8192 that
        // truncated long texts. It's only a CEILING (you pay for tokens actually
        // produced), so a high value is free until the output is genuinely long. On the
        // custom path we also send it as `max_tokens`, else AlterHQ falls back to a low
        // internal default and truncates (returning EMPTY — the whole card vanishes).
        // LE PLAFOND DE SORTIE : UN GARDE-FOU, PAS UN RÉGLAGE DE VITESSE.
        //
        // J'ai serré ce nombre le 6 août en croyant que le budget de réflexion des
        // modèles s'y servait. L'hypothèse n'a jamais été prouvée sur deux mesures
        // comparables, et l'application est devenue plus lente pendant que je la
        // testais. Retour au maximum du modèle, qui est la valeur qui a tenu un
        // mois. Ne le rétrécir que si deux séries mesurées, plafond haut puis bas,
        // montrent un écart net.
        //
        // Ce qui compte en revanche, c'est que ce maximum soit RÉEL pour le modèle
        // visé : demander 16 384 à un modèle qui n'en accepte que 8 192 fait
        // répondre 400 au serveur avant même qu'il lise la question. Voir
        // `maxOutputTokens` et le plafond des paliers gratuits juste dessous.
        let cap = Self.maxOutputTokens(for: model)
        // CHAQUE FOURNISSEUR VEUT SON PROPRE NOM DE PLAFOND, ET UN SEUL.
        //
        // Envoyer les deux paraissait prudent. Les serveurs l'ont refusé mot pour
        // mot le 6 août, une fois qu'on a enfin imprimé leur réponse :
        //
        //   Gemini  400 — « max_tokens and max_completion_tokens cannot both be set »
        //   Mistral 422 — « extra_forbidden … body.max_completion_tokens »
        //
        // Et Groq a expliqué la troisième panne, la plus contre-intuitive :
        //
        //   413 — « TPM: Limit 12000, Requested 14811 »
        //
        // Le plafond DEMANDÉ est compté dans le quota par minute, même si la réponse
        // ne fait que 300 tokens. Réclamer 8 192 de sortie sur un prompt de 6 500,
        // c'est réserver 14 700 tokens à un compte qui n'en a droit qu'à 12 000, et
        // se faire refuser avant d'avoir posé la question. Sur les paliers gratuits,
        // un plafond généreux n'est donc pas prudent, il est fatal.
        switch backend {
        case .groq:
            // TPM à 12 000 sur le palier gratuit, prompt à 6 500 : 2 048 laisse de la
            // marge et couvre quatre fois la plus longue réponse jamais observée.
            body["max_completion_tokens"] = min(cap, 2048)
        case .cerebras:
            body["max_completion_tokens"] = min(cap, 8192)
        case .openAI:
            body["max_completion_tokens"] = cap
        case .gemini, .mistral:
            // Ces deux-là refusent le couple, et Mistral refuse carrément le nom
            // récent. `max_tokens` est celui que les deux comprennent.
            body["max_tokens"] = min(cap, 8192)
        default:
            // Agrégateurs et endpoints maison : AlterHQ retombe sur un défaut interne
            // très bas quand on ne lui envoie que le nom récent, et tronque la carte
            // jusqu'à la faire disparaître. Ici, les deux sont nécessaires.
            body["max_tokens"] = cap
            body["max_completion_tokens"] = cap
        }
        // Ask for EXACT token usage in the stream — but ONLY for the official
        // OpenAI/Groq endpoints, which support stream_options. We do NOT send it to
        // custom aggregators (AlterHQ) to avoid any risk to their request format;
        // there we fall back to a character-based estimate below.
        if backend == .openAI || backend == .groq {
            body["stream_options"] = ["include_usage": true]
        }
        // NE PAS FAIRE RÉFLÉCHIR UN MODÈLE QUI DOIT CORRIGER UNE PHRASE.
        //
        // Mesure du 6 août sur Gemini 3.1 Pro : connexion 3,3 s, PREMIER MOT 11,9 s,
        // total 14,0 s, puis 122 mots par seconde. Le serveur répond tout de suite et
        // écrit vite ; les huit secondes et demie du milieu sont du raisonnement
        // caché, facturé, et invisible. Corriger « bijous » en « bijoux » n'en a
        // aucun besoin. C'est le seul levier que l'application possède sur ce délai.
        //
        // Le paramètre n'est pas universel. Quand l'endpoint le refuse (400), on
        // retire la clé, on recommence une fois, et on note le modèle pour ne plus
        // jamais réessayer de la session. Un aller-retour perdu, une seule fois.
        // LES MODÈLES À RAISONNEMENT DOIVENT RÉFLÉCHIR LE MOINS POSSIBLE ICI.
        //
        // Preuve, le 6 août, treize corrections d'affilée sur gpt-5 via AlterHQ.
        // CHAQUE ligne du log dit la même chose :
        //
        //   reported 1919 completion tokens but the answer is only ~183
        //   1er mot 18.5s
        //
        // Entre 1 362 et 3 920 tokens de réflexion invisible par phrase, pour une
        // réponse de deux cents tokens. Corriger « sensé » en « censé » ne demande
        // pas de réfléchir : la faute est dans le dictionnaire de n'importe quel
        // modèle. Ces tokens cachés SONT les vingt secondes d'écran vide.
        //
        // J'avais déjà essayé ce paramètre le matin même, sans preuve, et je l'avais
        // retiré de peur qu'il n'active la réflexion au lieu de l'éteindre. Le doute
        // n'est plus permis : elle est là, massive, sans qu'on l'ait demandée.
        //
        // On ne l'envoie qu'aux familles de modèles qui le comprennent, et si
        // l'endpoint le refuse il se retire tout seul après un essai (voir le 400
        // plus bas). `minimal` existe sur gpt-5 ; ailleurs `low` est la valeur la
        // plus basse acceptée.
        let m = model.lowercased()
        let isReasoningModel = m.contains("gpt-5") || Self.isOSeriesModel(m)
            || m.contains("reason") || m.contains("thinking")
        // DEUX FAÇONS DE SAVOIR QU'UN MODÈLE RÉFLÉCHIT : son nom, ou le fait
        // qu'on l'ait DÉJÀ VU faire. Pas trois.
        //
        // J'avais ajouté une troisième le 9 août au matin — l'envoyer par
        // précaution à tout endpoint personnalisé, puisque le nom d'un modèle
        // n'y veut rien dire. C'était une mauvaise idée, et le journal du soir
        // l'a tranchée en une ligne : « Cerebras#llama-3.3-70b », un modèle qui
        // ne raisonne pas, a reçu le paramètre par précaution, tourné vingt et
        // une secondes, facturé 4 215 tokens de complétion et rendu ZÉRO
        // caractère. La requête suivante, identique, a répondu normalement.
        //
        // Envoyer un paramètre de raisonnement à un modèle qui n'en a pas
        // n'est donc pas neutre : la passerelle peut basculer dans un mode dont
        // la sortie ne ressemble plus à ce qu'on sait lire. Un paramètre que le
        // serveur ACCEPTE sans le comprendre est plus dangereux qu'un paramètre
        // qu'il refuse, parce que rien ne le signale.
        let wantsLowReasoning = (isReasoningModel || Self.hasObservedReasoning(backend, model))
            && !Self.rejectsReasoningEffort(backend, model)
        if wantsLowReasoning {
            let effort = m.contains("gpt-5") ? "minimal" : "low"
            body["reasoning_effort"] = effort
            let why = isReasoningModel ? "son nom l'annonce" : "on l'a vu réfléchir"
            GrammatixLog.llm("ℹ️ \(backend.displayName) « \(model) » — reasoning_effort=\(effort) demandé (\(why))")
        }
        if Self.isReasoningStubborn(backend, model) {
            GrammatixLog.llm("⚠️ \(backend.displayName) « \(model) » réfléchit avant chaque réponse malgré "
                + "reasoning_effort : comptez une quinzaine de secondes. C'est le modèle, pas l'application.")
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        // Rate limits (429) are NORMAL on free tiers (tokens-per-minute): instead
        // of failing the whole panel, wait the provider's own Retry-After (capped)
        // and retry once. Only give up when the wait would be unreasonable.
        var bytes: URLSession.AsyncBytes
        var response: URLResponse
        // TROIS DURÉES, PAS UNE. « C'est lent » ne se répare pas : il faut savoir
        // OÙ le temps passe. `connexion` mesure l'aller-retour jusqu'aux en-têtes,
        // `1er mot` le temps que le serveur met à commencer à répondre (c'est celui
        // que l'utilisateur ressent comme un écran figé), `total` le reste. Un
        // premier mot à 20 secondes et un total à 30 désignent le fournisseur ; un
        // premier mot rapide et un total long désignent la longueur de la réponse,
        // donc nous.
        let started = Date()
        var connectedAt: Date? = nil
        var firstTokenAt: Date? = nil
        var didWaitForRateLimit = false
        var didDropReasoning = false

        // UN HORODATAGE RELATIF, PARTOUT. Toutes les traces de cet appel se lisent
        // « depuis l'envoi de la requête » : c'est la seule échelle où les durées
        // s'additionnent et où un trou se voit.
        let ms: @Sendable (Date?) -> String = { date in
            guard let date else { return "—" }
            return String(format: "%.1fs", date.timeIntervalSince(started))
        }

        let bodyBytes = request.httpBody?.count ?? 0
        GrammatixLog.llm("🔬 \(backend.displayName) « \(model) » — requête envoyée : \(bodyBytes / 1024) ko, stream=true, plafond \(cap)")

        // LE BATTEMENT. Il tourne pendant TOUT l'appel, y compris la connexion et
        // une éventuelle attente de quota, et il écrit une ligne toutes les deux
        // secondes et demie. Sur un appel d'une seconde il n'écrit rien ; sur un
        // appel de trente secondes il en écrit douze, et ces douze lignes disent
        // si le silence est celui du serveur ou le nôtre.
        let probe = StreamProbe(started: started)
        let probeLabel = backend.displayName
        let watchdog = Task.detached(priority: .utility) {
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 2_500_000_000)
                if Task.isCancelled { return }
                let snap = probe.snapshot()
                let d = { (t: TimeInterval) in String(format: "%.1fs", t) }
                GrammatixLog.llm("🔬 \(probeLabel) \(d(snap.elapsed)) — phase « \(snap.phase) » · "
                    + "\(snap.lines) ligne(s) reçue(s), \(snap.chunks) fragment(s) de texte, "
                    + "\(snap.reasoningChars) car. de raisonnement · rien depuis \(d(snap.silence))")
            }
        }
        defer { watchdog.cancel() }
        while true {
            // DIRE QUI N'A PAS RÉPONDU, PAS « the request timed out ».
            //
            // Le message système ne nomme ni la connexion ni le modèle, et
            // laisse croire à une panne de réseau alors que le serveur a
            // simplement gardé la requête en file d'attente sans envoyer un
            // seul octet. La sonde, elle, l'a mesuré : on reprend son chiffre.
            do {
                (bytes, response) = try await URLSession.shared.bytes(for: request)
            } catch let error as URLError where error.code == .timedOut {
                let waited = Int(Date().timeIntervalSince(started))
                GrammatixLog.llm("⛔️ \(backend.displayName) « \(model) » — aucun octet reçu en \(waited)s, abandon")
                // ON NE LAISSE PAS LA QUESTION OUVERTE : ON LA TRANCHE TOUT DE SUITE.
                //
                // « Rien reçu » a deux causes possibles et opposées, et les
                // confondre fait perdre des heures : soit le serveur est
                // injoignable (URL, clé, réseau), soit il est joignable mais met
                // la génération en file d'attente. Le même serveur répond à
                // `GET /models` en quelques centaines de millisecondes dans le
                // second cas, et pas du tout dans le premier. Cette sonde coûte
                // une requête minuscule et écrit le verdict dans le journal.
                let verdict = await Self.probeReachability(baseURL: baseURL, apiKey: apiKey)
                GrammatixLog.llm("🩺 \(backend.displayName) — \(verdict.line)")
                throw LLMError.notReady(
                    "\(backend.displayName) (\(model)) sent nothing back in \(waited)s. \(verdict.advice)")
            }
            guard let http = response as? HTTPURLResponse else { break }
            if http.statusCode == 429, failFast {
                // In a pool: don't block — let the router try the next connection.
                GrammatixLog.llm("⚠️ \(backend.displayName) rate-limited (429) — failing over to the next connection now")
                throw LLMError.http(429, backend.displayName)
            }
            if http.statusCode == 429, !didWaitForRateLimit {
                // Retry-After peut être un nombre de secondes OU une date HTTP
                // (RFC 9110). L'ancien code ne lisait que le nombre : une date
                // retombait silencieusement sur 5 s et le garde « > 15 s, on
                // abandonne » ne jouait jamais.
                let advised: Double = {
                    guard let raw = http.value(forHTTPHeaderField: "Retry-After") else { return 5 }
                    if let seconds = Double(raw) { return seconds }
                    let fmt = DateFormatter()
                    fmt.locale = Locale(identifier: "en_US_POSIX")
                    fmt.timeZone = TimeZone(identifier: "GMT")
                    fmt.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
                    if let date = fmt.date(from: raw) {
                        return max(0, date.timeIntervalSinceNow)
                    }
                    return 5
                }()
                let wait = min(max(advised, 1), 15)
                guard advised <= 15 else {
                    GrammatixLog.llm("⚠️ \(backend.displayName) rate-limited (429), Retry-After=\(Int(advised))s — too long, giving up")
                    throw LLMError.http(429, backend.displayName)
                }
                GrammatixLog.llm("⚠️ \(backend.displayName) rate-limited (429) — waiting \(Int(wait))s, then retrying once")
                try await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
                didWaitForRateLimit = true
                continue
            }
            // 400 avec `reasoning_effort` envoyé : on lit d'abord la RÉPONSE du
            // serveur. Avant, TOUT 400 était interprété comme un refus du
            // paramètre : un 400 pour une autre cause (contexte trop long,
            // autre paramètre) coûtait un aller-retour perdu ET désactivait
            // l'optimisation de latence pour toute la session.
            if http.statusCode == 400, wantsLowReasoning, !didDropReasoning {
                var probe = ""
                for try await line in bytes.lines {
                    if !probe.isEmpty { probe += " " }
                    probe += line
                    if probe.count > 600 { break }
                }
                if probe.lowercased().contains("reasoning") {
                    GrammatixLog.llm("ℹ️ \(backend.displayName) refuse reasoning_effort — retiré pour \(model)")
                    Self.markReasoningRejected(backend, model)
                    didDropReasoning = true
                    body.removeValue(forKey: "reasoning_effort")
                    request.httpBody = try JSONSerialization.data(withJSONObject: body)
                    continue
                }
                // 400 pour une autre raison : ne pas marquer le modèle, dire
                // pourquoi, échouer normalement.
                let clean = probe.trimmingCharacters(in: .whitespacesAndNewlines)
                if !clean.isEmpty {
                    GrammatixLog.llm("⚠️ \(backend.displayName) (400) « \(model) » a répondu : \(clean.prefix(600))")
                }
                throw LLMError.http(400, backend.displayName)
            }
            guard (200...299).contains(http.statusCode) else {
                // DIRE POURQUOI, PAS SEULEMENT QUE ÇA A RATÉ.
                //
                // « Network error (400) » n'apprend rien, et le premier réflexe de
                // n'importe qui devant ce message est d'accuser le code. Le 6 août à
                // 16:20, trois connexions ont échoué d'affilée pour trois raisons
                // sans rapport, et les trois serveurs les avaient écrites noir sur
                // blanc dans leur réponse. Nous jetions cette réponse à la poubelle.
                //
                // Elle part maintenant dans le log, tronquée à 600 caractères. Une
                // clé d'API n'y figure jamais : c'est le message du serveur, pas la
                // requête qu'on lui a envoyée.
                var detail = ""
                for try await line in bytes.lines {
                    if !detail.isEmpty { detail += " " }
                    detail += line
                    if detail.count > 600 { break }
                }
                let clean = detail.trimmingCharacters(in: .whitespacesAndNewlines)
                if !clean.isEmpty {
                    GrammatixLog.llm("⚠️ \(backend.displayName) (\(http.statusCode)) « \(model) » a répondu : \(clean.prefix(600))")
                }
                // UN 404 N'EST PAS UNE PANNE DE RÉSEAU, C'EST UN MODÈLE QUI
                // N'EXISTE PAS (ou plus : Groq a retiré `llama-3.3-70b-versatile`
                // en février 2026). Le dire franchement évite de chercher le
                // problème du mauvais côté.
                if http.statusCode == 404 {
                    throw LLMError.notReady(
                        "\(backend.displayName): the model « \(model) » does not exist "
                        + "(or is no longer served). Pick another one in Settings.")
                }
                throw LLMError.http(http.statusCode, backend.displayName)
            }
            break
        }

        connectedAt = Date()
        probe.enter("flux")

        // LES EN-TÊTES DISENT DÉJÀ SI L'ATTENTE EST INÉVITABLE.
        //
        // Un `Content-Type: text/event-stream` promet des morceaux au fil de
        // l'eau. Un `application/json`, ou pire un `Content-Length` chiffré,
        // signifie que la passerelle a ignoré `stream: true` : elle attend la
        // dernière syllabe du modèle avant d'envoyer le premier octet, et aucune
        // optimisation de notre côté ne peut raccourcir cette attente. C'est une
        // ligne de journal, et elle tranche la question en une seconde.
        if let http = response as? HTTPURLResponse {
            let type = http.value(forHTTPHeaderField: "Content-Type") ?? "absent"
            let encoding = http.value(forHTTPHeaderField: "Transfer-Encoding") ?? "—"
            let length = http.value(forHTTPHeaderField: "Content-Length") ?? "—"
            let server = http.value(forHTTPHeaderField: "Server") ?? "—"
            GrammatixLog.llm("🔬 \(backend.displayName) — en-têtes à \(ms(connectedAt)) · content-type \(type)"
                + " · transfer-encoding \(encoding) · content-length \(length) · server \(server)")
            if !type.lowercased().contains("event-stream") {
                GrammatixLog.llm("⚠️ \(backend.displayName) — la réponse N'EST PAS un flux (content-type \(type)). "
                    + "La passerelle a ignoré stream:true et retient tout jusqu'au dernier mot : l'attente vient de là, "
                    + "pas de l'application.")
            }
        }

        var full = ""
        /// Le flux portait-il de la réflexion ? Sert au diagnostic d'une réponse
        /// vide, où c'est l'explication la plus fréquente.
        var sawReasoningStream = false
        var apiPromptTokens: Int? = nil
        var apiCompletionTokens: Int? = nil

        // LA CHRONOLOGIE DE LA BOUCLE. Chaque grandeur ici répond à une question
        // précise : `firstLineAt` dit si le serveur parle tôt, `firstReasoningAt`
        // si ce qu'il dit est du raisonnement, `maxGap` où se trouve le trou, et
        // `uiTime` combien l'application coûte au flux. Une seule d'entre elles
        // manquait, et le diagnostic restait une opinion.
        var lineCount = 0
        var chunkCount = 0
        var reasoningChars = 0
        var firstLineAt: Date? = nil
        var firstDataAt: Date? = nil
        var firstReasoningAt: Date? = nil
        var uiTime: TimeInterval = 0
        var lastLineAt = connectedAt ?? started
        var maxGap: TimeInterval = 0
        var maxGapAt: TimeInterval = 0
        var sampled = false

        for try await line in bytes.lines {
            let at = Date()
            lineCount += 1
            if firstLineAt == nil {
                firstLineAt = at
                GrammatixLog.llm("🔬 \(backend.displayName) — première ligne du flux à \(ms(at))")
            }
            let gap = at.timeIntervalSince(lastLineAt)
            if gap > maxGap {
                maxGap = gap
                maxGapAt = lastLineAt.timeIntervalSince(started)
            }
            lastLineAt = at
            probe.sawLine()
            guard line.hasPrefix("data:") else { continue }
            let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
            if payload == "[DONE]" { break }
            if firstDataAt == nil { firstDataAt = at }
            // LE PREMIER FRAGMENT BRUT, UNE FOIS. Il montre la forme réelle du
            // flux — `delta.content`, `reasoning_content`, ou un champ que nous
            // ne lisons pas encore — et cette seule ligne remplace une soirée
            // d'hypothèses.
            if !sampled, !payload.isEmpty {
                sampled = true
                GrammatixLog.llm("🔬 \(backend.displayName) — premier fragment brut à \(ms(at)) : \(payload.prefix(400))")
            }
            guard let data = payload.data(using: .utf8),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            else { continue }
            // include_usage sends a final chunk with empty choices and a `usage`
            // object — capture the exact token counts when present.
            if let usage = json["usage"] as? [String: Any] {
                apiPromptTokens = usage["prompt_tokens"] as? Int ?? apiPromptTokens
                apiCompletionTokens = usage["completion_tokens"] as? Int ?? apiCompletionTokens
            }
            guard let choices = json["choices"] as? [[String: Any]] else { continue }
            // The last chunk carries finish_reason — surface a truncation ("length")
            // or a content-filter stop in the log, otherwise missing sections are
            // impossible to diagnose.
            if let finish = choices.first?["finish_reason"] as? String, finish != "stop" {
                GrammatixLog.llm("⚠️ \(backend.displayName) finish_reason=\(finish)"
                    + (finish == "length" ? " — response TRUNCATED by the provider's token limit" : ""))
            }
            // TROIS ENDROITS OÙ LE TEXTE PEUT SE TROUVER, ET ON N'EN LISAIT
            // QU'UN (2026-08-09).
            //
            // Le 9 août à 20:40, une réponse a rendu ZÉRO caractère pour 4 215
            // tokens facturés, avec « 1er mot — » : pas un seul fragment n'avait
            // été reconnu. Le parseur n'acceptait que `delta.content`, la forme
            // du flux OpenAI. Or une passerelle peut parfaitement ignorer
            // `stream: true` et répondre d'un bloc, auquel cas le texte arrive
            // dans `message.content` ; et certaines placent leur réflexion dans
            // `reasoning_content`, qu'il ne faut surtout PAS coller dans le
            // document de l'utilisateur mais qu'il faut savoir reconnaître pour
            // ne pas croire à une réponse vide.
            //
            // On lit donc les deux champs de contenu, on ignore la réflexion, et
            // on note qu'on l'a vue. Sans ce dernier point, le diagnostic coûte
            // une soirée.
            guard let choice = choices.first else { continue }
            let delta = choice["delta"] as? [String: Any]
            if let d = delta, d["reasoning_content"] != nil || d["reasoning"] != nil {
                sawReasoningStream = true
                if firstReasoningAt == nil {
                    firstReasoningAt = at
                    GrammatixLog.llm("🔬 \(backend.displayName) — le flux commence par du RAISONNEMENT à \(ms(at)) : "
                        + "le modèle réfléchit avant d'écrire, et ce temps-là est le sien.")
                }
                let thought = (d["reasoning_content"] as? String) ?? (d["reasoning"] as? String) ?? ""
                reasoningChars += thought.count
                probe.sawReasoning(thought.count)
            }
            let text = (delta?["content"] as? String)
                ?? ((choice["message"] as? [String: Any])?["content"] as? String)
            guard let chunk = text, !chunk.isEmpty else { continue }
            if firstTokenAt == nil { firstTokenAt = at }
            full += chunk
            chunkCount += 1
            probe.sawChunk()
            // LE COÛT DE L'APPLICATION, MESURÉ ET NON SUPPOSÉ. `onToken` remonte
            // jusqu'à l'interface ; si l'analyse du texte reçu est lente, elle
            // bloque la lecture du flux et le serveur finit par nous attendre.
            // C'est le seul chiffre de tout cet appel dont nous soyons
            // responsables, donc c'est celui qu'il faut regarder en premier.
            let handoff = Date()
            onToken(chunk)
            uiTime += Date().timeIntervalSince(handoff)
        }
        probe.enter("terminé")

        // UNE RÉPONSE VIDE NE DOIT JAMAIS RESTER MUETTE. Elle coûte le prix
        // fort — ici vingt et une secondes et 4 215 tokens — et sans cette
        // ligne, la seule trace était un « 0 chars » perdu au milieu du journal.
        if full.isEmpty {
            GrammatixLog.llm("⚠️ \(backend.displayName) « \(model) » n'a rendu AUCUN texte"
                + (sawReasoningStream
                   ? " — le flux ne contenait que du raisonnement (reasoning_content). Le modèle a réfléchi sans jamais répondre."
                   : " — aucun champ de contenu reconnu dans le flux (ni delta.content, ni message.content)."))

            // LE FILET SOUS L'OPTIMISATION DE LATENCE (2026-08-10).
            //
            // `reasoning_effort` est censé faire gagner des secondes. Le 9 août au
            // soir, envoyé à « Cerebras#llama-3.3-70b », il a produit l'inverse :
            // vingt et une secondes et une réponse VIDE. Une passerelle peut
            // accepter ce paramètre puis basculer dans un mode dont la sortie ne
            // ressemble plus à rien de lisible, et rien ne le signale.
            //
            // Maintenant que la leçon survit aux redémarrages, ce risque
            // deviendrait permanent au lieu d'être accidentel. Donc : réponse vide
            // alors qu'on avait demandé un effort de raisonnement, le paramètre
            // est retiré POUR DE BON pour ce modèle et l'appel repart aussitôt
            // sans lui. La récursion ne peut pas boucler, puisque le retrait rend
            // `wantsLowReasoning` faux au tour suivant.
            //
            // L'utilisateur voit une réponse un peu tardive au lieu d'un panneau
            // vide, ce qui est le seul arbitrage acceptable.
            if wantsLowReasoning, !didDropReasoning {
                Self.markReasoningRejected(backend, model)
                GrammatixLog.llm("↻ \(backend.displayName) « \(model) » — réponse vide avec reasoning_effort : "
                    + "paramètre retiré définitivement pour ce modèle, l'appel repart immédiatement sans lui.")
                watchdog.cancel()
                return try await complete(system: system, user: user, onToken: onToken, onUsage: onUsage)
            }
        }
        // Track this call (request count is exact; tokens exact when the endpoint
        // returned usage, else a character-based estimate).
        let estimate = LLMUsage.estimate(system, user, full)
        // DIAGNOSTIC: some custom proxies (e.g. AlterHQ) report FAR more completion
        // tokens than the visible answer contains — they generate hidden/internal
        // tokens server-side (a reasoning/verification pass) and only return the final
        // answer. Surface the gap so it's attributed to the provider, not guessed. This
        // does NOT affect the per-request quota (each call is still one request).
        if let apiC = apiCompletionTokens {
            let contentEst = LLMUsage.estimate(full)
            if apiC > contentEst * 3, apiC - contentEst > 800 {
                GrammatixLog.llm("ℹ️ \(backend.displayName) reported \(apiC) completion tokens but the answer is only ~\(contentEst) — the provider generated ~\(apiC - contentEst) hidden/internal tokens server-side (doesn't count against your per-request limit)")
                // ON NE SE CONTENTE PLUS DE LE CONSTATER. Cet écart est la
                // signature d'un modèle qui réfléchit ; le noter ici suffit à ce
                // que l'appel suivant parte avec `reasoning_effort`, sans que
                // l'utilisateur ait à comprendre quoi que ce soit.
                Self.markReasoningObserved(backend, model)
            }
        }
        let now = Date()
        let visible = LLMUsage.estimate(full)
        let stream = firstTokenAt.map { now.timeIntervalSince($0) } ?? 0
        GrammatixLog.llm("⏱ \(backend.displayName) — plafond \(cap), connexion \(ms(connectedAt)), "
            + "1er mot \(ms(firstTokenAt)), total \(ms(now))"
            + (stream > 0.05 ? String(format: ", débit %.0f mots/s", Double(visible) / stream) : ""))
        // LA CHRONOLOGIE COMPLÈTE, EN UNE LIGNE. Lue de gauche à droite, elle
        // désigne le coupable sans qu'on ait à ouvrir le code.
        let sec = { (t: TimeInterval) in String(format: "%.1fs", t) }
        GrammatixLog.llm("🔬 \(backend.displayName) chronologie — en-têtes \(ms(connectedAt))"
            + " · 1re ligne \(ms(firstLineAt)) · 1er fragment \(ms(firstDataAt))"
            + " · 1er raisonnement \(ms(firstReasoningAt)) (\(reasoningChars) car.)"
            + " · 1er texte \(ms(firstTokenAt)) · fin \(ms(now))"
            + " · \(lineCount) ligne(s), \(chunkCount) fragment(s) de texte"
            + " · plus long silence \(sec(maxGap)) à partir de \(sec(maxGapAt))"
            + " · temps passé dans l'interface \(String(format: "%.2fs", uiTime))")

        // LE FLUX EST UNE PREUVE PLUS DIRECTE QUE LA FACTURE. L'écart entre
        // tokens facturés et réponse visible est une déduction ; neuf mille
        // caractères de `reasoning_content` reçus en direct sont un constat. On
        // apprend donc ici aussi, et surtout on distingue les deux cas qui
        // appellent deux réponses opposées : un modèle qu'on n'avait pas encore
        // vu réfléchir (le prochain appel partira avec reasoning_effort), et un
        // modèle à qui on l'a DÉJÀ demandé et qui réfléchit quand même (aucun
        // réglage ne le sauvera, il faut en changer).
        if reasoningChars > 2000 {
            if wantsLowReasoning {
                Self.markReasoningStubborn(backend, model, characters: reasoningChars)
            } else {
                Self.markReasoningObserved(backend, model)
            }
        }

        // LE VERDICT, ÉCRIT NOIR SUR BLANC. Sans lui, la chronologie ci-dessus
        // reste une liste de nombres que chacun interprète à sa façon.
        let blindWait = (firstTokenAt ?? now).timeIntervalSince(connectedAt ?? started)
        if blindWait > 3 {
            if uiTime > blindWait * 0.15 {
                GrammatixLog.llm("⚠️ \(backend.displayName) — verdict : \(sec(blindWait)) d'attente avant le premier mot, "
                    + "dont \(String(format: "%.2fs", uiTime)) passées DANS L'APPLICATION. Le goulot est chez nous.")
            } else if reasoningChars > 200 {
                GrammatixLog.llm("ℹ️ \(backend.displayName) — verdict : \(sec(blindWait)) d'attente avant le premier mot, "
                    + "dont \(reasoningChars) caractères de raisonnement envoyés par le serveur. Le modèle réfléchit ; "
                    + "l'application n'a coûté que \(String(format: "%.2fs", uiTime)).")
            } else if lineCount <= 2 {
                GrammatixLog.llm("ℹ️ \(backend.displayName) — verdict : \(sec(blindWait)) d'attente pendant lesquelles le serveur "
                    + "n'a envoyé AUCUNE ligne, puis tout d'un coup. La réponse est calculée puis livrée en bloc, "
                    + "côté serveur ou passerelle. L'application n'a coûté que \(String(format: "%.2fs", uiTime)).")
            } else {
                GrammatixLog.llm("ℹ️ \(backend.displayName) — verdict : \(sec(blindWait)) d'attente avant le premier mot, "
                    + "\(lineCount) ligne(s) reçue(s) entre-temps sans texte utilisable. "
                    + "L'application n'a coûté que \(String(format: "%.2fs", uiTime)).")
            }
        }

        LLMUsage.shared.record(backend: backend.displayName, model: model,
                               promptTokens: apiPromptTokens,
                               completionTokens: apiCompletionTokens,
                               estimatedTokens: estimate)
        onUsage?(apiPromptTokens, apiCompletionTokens, estimate)
        return full.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

// MARK: - Sonde de joignabilité

extension OpenAICompatibleProvider {
    /// Vérifie si le serveur répond DU TOUT, en interrogeant `GET /models`.
    /// Une requête de quelques centaines d'octets, huit secondes de patience au
    /// maximum. Elle ne corrige rien : elle dit de quel côté chercher.
    fileprivate static func probeReachability(
        baseURL: URL, apiKey: String
    ) async -> (line: String, advice: String) {
        var probe = URLRequest(url: baseURL.appendingPathComponent("models"))
        probe.httpMethod = "GET"
        probe.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        probe.timeoutInterval = 8
        let start = Date()
        do {
            let (data, response) = try await URLSession.shared.data(for: probe)
            let ms = Int(Date().timeIntervalSince(start) * 1000)
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            switch code {
            case 200...299:
                let count = Self.countModels(in: data)
                return ("le serveur répond à GET /models en \(ms) ms"
                        + (count > 0 ? " (\(count) modèle(s))" : "")
                        + " — il est joignable, c'est la génération qu'il met en file d'attente",
                        "The server is reachable (it answered in \(ms)ms) but never started generating. "
                        + "It is queueing the request on their side. Connect a second provider as a fallback.")
            case 401, 403:
                return ("GET /models refusé (\(code)) en \(ms) ms — la clé d'API est rejetée",
                        "Your API key was rejected (HTTP \(code)). Check the key for this connection in Settings.")
            case 404:
                return ("GET /models introuvable (404) en \(ms) ms — l'adresse de base est probablement fausse",
                        "The base URL looks wrong (HTTP 404 on /models). Check it in Settings.")
            default:
                return ("GET /models a répondu \(code) en \(ms) ms",
                        "The server answered the probe with HTTP \(code) but never generated anything.")
            }
        } catch {
            let ms = Int(Date().timeIntervalSince(start) * 1000)
            return ("GET /models a échoué aussi après \(ms) ms (\(error.localizedDescription)) "
                    + "— le serveur est injoignable, ce n'est pas la génération",
                    "The server is unreachable, not just slow. Check the base URL, your network, "
                    + "or whether this provider is still up.")
        }
    }

    /// Compte les entrées de `{"data":[…]}` sans décoder tout le catalogue.
    private static func countModels(in data: Data) -> Int {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let list = root["data"] as? [Any] else { return 0 }
        return list.count
    }
}
