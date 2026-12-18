import Foundation

/// Supported AI CLI drives in Relaybox.
public enum DriveKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case claude
    case codex
    case agy
    case copilot

    public var id: String { rawValue }

    public var cliSlug: String { rawValue }

    public var binaryName: String {
        switch self {
        case .claude: "claude"
        case .codex: "codex"
        case .agy: "agy"
        case .copilot: "copilot"
        }
    }

    public var label: String {
        switch self {
        case .claude: "Claude Code"
        case .codex: "ChatGPT (Codex)"
        case .agy: "Antigravity (Gemini)"
        case .copilot: "GitHub Copilot"
        }
    }

    public static func fromCLI(_ raw: String) -> DriveKind? {
        switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "claude", "claude-code", "claude-abo", "claude-api": .claude
        case "codex", "chatgpt", "gpt", "openai": .codex
        case "agy", "antigravity", "gemini", "google": .agy
        case "copilot", "copilot-enterprise", "gh-copilot": .copilot
        default: nil
        }
    }

    /// An AI's name as written in a marker (`[pruefung:ok:codex]`) in everyday words: its label („ChatGPT (Codex)“);
    /// a name Relaybox doesn't know stays as written. The one rule for the history, the review pills and banners.
    public static func displayName(_ raw: String) -> String {
        fromCLI(raw)?.label ?? raw
    }
}

/// The AI of the design role (UI designs and images). Its own type, not a fifth `DriveKind`: `DriveKind.allCases`
/// feeds the lists for building, planning and reviewing, and Claude Design must never end up in one of them.
/// Claude Design is Claude Code's `/design` command (it publishes the design as a page at claude.ai) – plain Claude
/// Code never designs. Stored in `organize.json` as `"design": "codex" | "agy" | "claude-design"`.
public enum DesignDrive: String, Codable, CaseIterable, Identifiable, Sendable {
    case codex
    case agy
    case claudeDesign = "claude-design"

    public var id: String { rawValue }

    /// The short name in `rb` (`--mit claude-design`) and in the pool.
    public var cliSlug: String { rawValue }

    /// The program that runs: Claude Design runs in Claude Code.
    public var cli: DriveKind {
        switch self {
        case .codex: .codex
        case .agy: .agy
        case .claudeDesign: .claude
        }
    }

    public var label: String {
        switch self {
        case .codex: DriveKind.codex.label
        case .agy: DriveKind.agy.label
        case .claudeDesign: "Claude Design"
        }
    }

    /// The design AI a name stands for. Claude Code itself (`claude`, `claude-code`) and Copilot are no design AI: nil.
    public static func fromCLI(_ raw: String) -> DesignDrive? {
        switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "codex", "chatgpt", "gpt", "openai": .codex
        case "agy", "antigravity", "gemini", "google": .agy
        case "claude-design", "claudedesign", "design": .claudeDesign
        default: nil
        }
    }

    /// The first prompt of a design session – built only here: Claude Design gets the brief as its `/design` command,
    /// the others the brief as it is.
    public func firstPrompt(brief: String) -> String {
        switch self {
        case .claudeDesign: "/design " + brief
        case .codex, .agy: brief
        }
    }

    /// Claude Design without `/design` (an organization that switched the design template off, a plan without it)
    /// would be plain Claude Code designing on its own – the brief asks it not to.
    public static let withoutDesignCommand = "Wenn /design hier nicht verfügbar ist, entwirf nichts selbst, sondern sag, was fehlt."

    /// What a design is for: „V-3: Titel (Details)“ – without the brackets when there are no details.
    public static func subject(tag: String, title: String, details: String) -> String {
        let details = details.trimmingCharacters(in: .whitespacesAndNewlines)
        return "\(tag): \(title)" + (details.isEmpty ? "" : " (\(details))")
    }

    /// The brief of `rb design` (before `firstPrompt`): `subject` is the item (`subject(tag:title:details:)`) or the
    /// free description. Only Claude Design gets the sentence that it must not design on its own.
    public func brief(for subject: String) -> String {
        switch self {
        case .claudeDesign:
            "UI-Entwurf für \(subject) – im Stil dieses Projekts, zwei bis drei Varianten. \(Self.withoutDesignCommand)"
        case .codex, .agy:
            "Erstelle einen klaren, modernen UI-Entwurf für \(subject) im Stil dieses Projekts."
        }
    }

    /// The brief of `rb bild` (before `firstPrompt`).
    public func imageBrief(_ description: String) -> String {
        switch self {
        case .claudeDesign:
            let text = description.trimmingCharacters(in: .whitespacesAndNewlines)
            let closed = text.last.map { ".!?".contains($0) } ?? true
            return (closed ? text : text + ".") + " " + Self.withoutDesignCommand
        case .codex, .agy:
            return "Erstelle das folgende Bild/Asset und lege es sauber im Projekt ab: \(description)"
        }
    }
}

/// What `rb design`, `rb bild` and `rb antriebe` check and say before Claude Design starts – the sentences in one
/// place. Without a claude.ai account (or with an old Claude Code) `/design` isn't there, and Claude Code would design
/// on its own: exactly the plain Claude Code session the design rule forbids. So nothing starts then.
public enum ClaudeDesignCheck {
    public enum Outcome: Equatable, Sendable {
        /// Version and sign-in are fine.
        case ready
        /// Start, but say this line first (the sign-in couldn't be checked).
        case unchecked(String)
        /// Don't start; the line says why.
        case blocked(String)
    }

    /// The minimum version as written („2.1.265“).
    public static var minimumVersion: String { ClaudeVersion.minimumForDesign.map(String.init).joined(separator: ".") }

    public static let notInstalled = "\(DriveKind.claude.label) (`\(DriveKind.claude.binaryName)`) ist auf diesem Rechner nicht installiert."

    /// After `rb antriebe setzen design claude-design` on a machine without a fitting `claude`.
    public static var needsClaudeCode: String { "Claude Design braucht Claude Code \(minimumVersion) oder neuer auf diesem Rechner." }

    /// Said before a Claude Design session starts (`rb bild` adds `imageNote`).
    public static let infoLines = [
        "Claude Design läuft in Claude Code (Befehl /design). Der Entwurf erscheint als Seite bei claude.ai – der Link steht gleich in der Sitzung.",
        "Dafür muss Claude Code mit einem claude.ai-Konto angemeldet sein (Pro, Max, Ultra, Team oder Enterprise) – mit API-Schlüssel geht es nicht.",
    ]
    /// The app's settings, below the picker when Claude Design is chosen.
    public static var settingsNote: String {
        "Claude Design braucht Claude Code ab \(minimumVersion) und eine Anmeldung mit claude.ai-Konto (Pro, Max, Ultra, "
            + "Team oder Enterprise). Der Entwurf erscheint als Seite bei claude.ai."
    }

    /// The app's „Bild erzeugen“ sheet when Claude Design makes the picture (the short form of `imageNote`).
    public static let imageSheetNote = "Claude Design legt keine Bilddatei im Projekt ab – der Entwurf erscheint bei claude.ai und lässt sich dort als PNG exportieren."

    public static let imageNote = "Claude Design legt keine Bilddatei im Projekt ab. Exportiere den Entwurf im Browser als PNG oder bitte Claude in der Sitzung, ihn ins Projekt zu übernehmen."

    /// The line for a Claude Code too old for `/design` (`versionOutput` from `claude --version`); nil when it is new enough.
    public static func versionProblem(_ versionOutput: String) -> String? {
        guard !ClaudeVersion.supportsDesign(versionOutput) else { return nil }
        let installed = ClaudeVersion.parse(versionOutput).map { $0.map(String.init).joined(separator: ".") }
            ?? "Fassung nicht erkennbar"
        return "Claude Design braucht Claude Code \(minimumVersion) oder neuer (installiert: \(installed)). Aktualisieren: claude update"
    }

    /// The line for the way Claude Code is signed in; nil for a claude.ai account.
    public static func loginOutcome(_ login: ClaudeLogin) -> Outcome {
        let needs = "Claude Design braucht eine Anmeldung mit claude.ai-Konto – Claude Code ist hier"
        switch login {
        case .claudeAi: return .ready
        case .other(let how): return .blocked("\(needs) mit \(how) angemeldet.")
        case .loggedOut: return .blocked("\(needs) nicht angemeldet. Anmelden: claude auth login")
        case .unknown:
            return .unchecked("Die Anmeldeart von Claude Code ließ sich nicht prüfen. Entwirft Claude ohne /design, die Sitzung bitte beenden.")
        }
    }

    /// Both checks: first the version (`claude --version`), then the sign-in (`claude auth status --json`, with the
    /// environment Claude Code starts in).
    public static func evaluate(versionOutput: String, statusOutput: String, environment: [String: String]) -> Outcome {
        if let problem = versionProblem(versionOutput) { return .blocked(problem) }
        return loginOutcome(ClaudeLogin.parse(statusJSON: statusOutput, environment: environment))
    }
}

/// The version of Claude Code (`claude --version`), as far as Claude Design needs it.
public enum ClaudeVersion {
    /// `/design` comes with Claude Code from this version on.
    public static let minimumForDesign = [2, 1, 265]

    /// The first version number in the output: „2.1.349 (Claude Code)“ → [2, 1, 349]; nil when there is none.
    public static func parse(_ output: String) -> [Int]? {
        for word in output.split(whereSeparator: { $0.isWhitespace }) {
            let token = word.hasPrefix("v") ? word.dropFirst() : word[...]
            let parts = token.split(separator: ".", omittingEmptySubsequences: false)
            guard parts.count >= 2 else { continue }
            let numbers = parts.compactMap { Int($0) }
            if numbers.count == parts.count { return numbers }
        }
        return nil
    }

    /// True when the output names a version from `minimumForDesign` on; false for an older one or none at all.
    public static func supportsDesign(_ output: String) -> Bool {
        guard let version = parse(output) else { return false }
        return atLeast(version, minimumForDesign)
    }

    static func atLeast(_ version: [Int], _ minimum: [Int]) -> Bool {
        for i in 0..<max(version.count, minimum.count) {
            let a = i < version.count ? version[i] : 0
            let b = i < minimum.count ? minimum[i] : 0
            if a != b { return a > b }
        }
        return true
    }
}

/// How Claude Code is signed in – Claude Design only works with a claude.ai account (not with an API key, a gateway
/// token or a cloud provider). Read from `claude auth status --json` and the environment Claude Code would start in.
public enum ClaudeLogin: Equatable, Sendable {
    case claudeAi
    /// Signed in some other way; the value says how in everyday words („API-Schlüssel“, „Amazon Bedrock“ …).
    case other(String)
    case loggedOut
    /// The answer couldn't be read – nothing is known.
    case unknown

    /// Environment variables that make Claude Code use something else than the claude.ai account, with their words.
    static let overridingEnvironment: [(String, String)] = [
        ("ANTHROPIC_API_KEY", "API-Schlüssel"),
        ("ANTHROPIC_AUTH_TOKEN", "Gateway-Token"),
        ("CLAUDE_CODE_USE_BEDROCK", "Amazon Bedrock"),
        ("CLAUDE_CODE_USE_VERTEX", "Google Vertex"),
        ("CLAUDE_CODE_USE_FOUNDRY", "Microsoft Foundry"),
    ]

    /// - An API key, gateway token or cloud provider in `environment` → `.other` (it wins over the account,
    ///   whatever the JSON says).
    /// - `loggedIn` false → `.loggedOut`.
    /// - `loggedIn` true, `authMethod` „claude.ai“ and `apiProvider` „firstParty“ → `.claudeAi`.
    /// - another `authMethod` or `apiProvider` → `.other(<Wert>)`.
    /// - no JSON, or the fields are missing → `.unknown`.
    public static func parse(statusJSON: String, environment: [String: String]) -> ClaudeLogin {
        for (key, name) in overridingEnvironment {
            let value = (environment[key] ?? "").trimmingCharacters(in: .whitespaces).lowercased()
            if !value.isEmpty, !["0", "false", "no", "off"].contains(value) { return .other(name) }
        }
        guard let object = jsonObject(statusJSON) else { return .unknown }
        guard let loggedIn = object["loggedIn"] as? Bool else { return .unknown }
        guard loggedIn else { return .loggedOut }
        guard let method = object["authMethod"] as? String, !method.isEmpty else { return .unknown }
        guard method == "claude.ai" else { return .other(words(forMethod: method)) }
        guard let provider = object["apiProvider"] as? String, !provider.isEmpty else { return .unknown }
        return provider == "firstParty" ? .claudeAi : .other(words(forProvider: provider))
    }

    /// The JSON object in the output – also when Claude Code writes a line before or after it.
    static func jsonObject(_ output: String) -> [String: Any]? {
        let trimmed = output.trimmingCharacters(in: .whitespacesAndNewlines)
        var candidates = [trimmed]
        if let open = trimmed.firstIndex(of: "{"), let close = trimmed.lastIndex(of: "}"), open < close {
            candidates.append(String(trimmed[open...close]))
        }
        for text in candidates {
            if let data = text.data(using: .utf8),
               let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
                return object
            }
        }
        return nil
    }

    static func words(forMethod method: String) -> String {
        let key = method.lowercased().filter { $0.isLetter }
        if key.contains("apikey") { return "API-Schlüssel" }
        if key.contains("token") { return "Token" }
        return method
    }

    static func words(forProvider provider: String) -> String {
        switch provider.lowercased() {
        case "bedrock": "Amazon Bedrock"
        case "vertex": "Google Vertex"
        case "foundry": "Microsoft Foundry"
        default: provider
        }
    }
}

/// Hard quality & vendor rules enforced everywhere in Relaybox (CLI + Mac app):
/// 1. Cross-review: the reviewer must NEVER come from the same provider family that developed the code.
/// 2. Design & Assets: GPT (Codex), Gemini (Antigravity) or Claude Design (Claude Code's `/design` command) — never
///    plain Claude Code.
public enum DriveRules {
    public enum ProviderFamily: String, Equatable, Hashable, Sendable {
        case anthropic
        case openai
        case google

        /// The vendor's name as said to the user.
        public var label: String {
            switch self {
            case .anthropic: "Anthropic"
            case .openai: "OpenAI"
            case .google: "Google"
            }
        }
    }

    /// The vendor of a model, judged from its name alone (case ignored): `claude…` → Anthropic; `gpt…`, `codex…`,
    /// `chatgpt…` or `o` followed by a digit (`o3`, `o4-mini`) → OpenAI; `gemini…` → Google. Anything else is nil –
    /// short names (`opus`), names with a provider in front (`anbieter/claude-x`), collective or automatic models
    /// (`auto`, `fusion`): Relaybox doesn't guess.
    public static func family(ofModel name: String) -> ProviderFamily? {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if n.hasPrefix("claude") { return .anthropic }
        if n.hasPrefix("gpt") || n.hasPrefix("codex") || n.hasPrefix("chatgpt") { return .openai }
        if n.hasPrefix("o"), let second = n.dropFirst().first, second.isASCII, second.isNumber { return .openai }
        if n.hasPrefix("gemini") { return .google }
        return nil
    }

    /// The vendors one session (an AI, and the model Relaybox handed it) may have run on. Claude Code and Codex: their
    /// vendor, whatever the model. Antigravity: Google, and with a model of a clear vendor (`family(ofModel:)`) that
    /// vendor too – `agy models` (1.5.32) also offers Claude models (`claude-opus-…`); without a model Google alone
    /// (Relaybox can't see what is set in agy itself). Copilot: with a model of a clear vendor (`family(ofModel:)`) the
    /// cautious set (`families(of: .copilot)`) **plus** that vendor – so a Gemini model also keeps `agy` from
    /// reviewing; only when the user confirmed that the model wasn't switched in the session
    /// (`confirmedCopilotFamily` equal to the model's vendor) that vendor alone. Without a model, or with one of no
    /// clear vendor, the cautious set.
    public static func families(ofSession session: DeveloperSession,
                                confirmedCopilotFamily: ProviderFamily? = nil) -> Set<ProviderFamily> {
        if session.drive == .agy {
            guard let model = session.model, let vendor = family(ofModel: model) else { return families(of: .agy) }
            return families(of: .agy).union([vendor])
        }
        guard session.drive == .copilot else { return families(of: session.drive) }
        guard let model = session.model, let vendor = family(ofModel: model) else { return families(of: .copilot) }
        if confirmedCopilotFamily == vendor { return [vendor] }
        return families(of: .copilot).union([vendor])
    }

    /// What `rb pruefen` has to settle for work built with Copilot before it can pick a reviewer.
    public enum CopilotCheck: Equatable, Sendable {
        /// No Copilot session among the builders.
        case none
        /// Every Copilot session was started with a model of this one vendor: with a terminal `rb pruefen` asks
        /// whether the model was switched in the session; no → the vendor alone counts (`confirmedCopilotFamily`).
        /// Without an answer the cautious set counts.
        case confirm(models: [String], family: ProviderFamily)
        /// Copilot sessions with models of different clear vendors: no question, the cautious sets count.
        case cautious
        /// A Copilot session without a model or with one of no clear vendor: only the user can say who built
        /// (`--entwickelt-mit`).
        case needsVendor
    }

    /// See `CopilotCheck`.
    public static func copilotCheck(_ sessions: [DeveloperSession]) -> CopilotCheck {
        let copilot = sessions.filter { $0.drive == .copilot }
        guard !copilot.isEmpty else { return .none }
        var models: [String] = []
        var vendors: Set<ProviderFamily> = []
        for session in copilot {
            guard let model = session.model, let vendor = family(ofModel: model) else { return .needsVendor }
            if !models.contains(model) { models.append(model) }
            vendors.insert(vendor)
        }
        guard vendors.count == 1, let vendor = vendors.first else { return .cautious }
        return .confirm(models: models, family: vendor)
    }

    /// The model vendors a drive may run on. GitHub Copilot is no vendor of its own: its CLI runs models of several
    /// vendors (Anthropic by default, OpenAI, Google and others), and Relaybox never sees which one was chosen.
    /// So Copilot never reviews (`canReview`), and for work built with it `rb pruefen` asks which vendor built
    /// (`--entwickelt-mit`). Without that answer it counts as Anthropic and OpenAI.
    public static func families(of kind: DriveKind) -> Set<ProviderFamily> {
        switch kind {
        case .claude: [.anthropic]
        case .codex: [.openai]
        case .agy: [.google]
        case .copilot: [.anthropic, .openai]
        }
    }

    /// The design AIs (GPT, Gemini or Claude Design – plain Claude Code is no design AI by type).
    public static let allowedDesignDrives: [DesignDrive] = DesignDrive.allCases

    /// Whether a drive may design on its own: only GPT or Gemini – Claude Code only through Claude Design
    /// (`DesignDrive.claudeDesign`), Copilot never.
    public static func isAllowedForDesign(_ kind: DriveKind) -> Bool {
        families(of: kind).isSubset(of: [.openai, .google])
    }

    /// Enforces that the reviewing drive shares no provider family with the developing drive. Copilot never reviews:
    /// its vendor depends on the model chosen in its CLI, which Relaybox can't see.
    public static func canReview(reviewer: DriveKind, developedWith: DriveKind?) -> Bool {
        guard reviewer != .copilot else { return false }
        guard let dev = developedWith else { return true }
        return families(of: reviewer).isDisjoint(with: families(of: dev))
    }

    /// The sentence when Copilot is to review (`rb antriebe setzen pruefen copilot`, `rb pruefen --mit copilot`, a
    /// project's entry).
    public static let copilotCannotReview = "GitHub Copilot kann nicht prüfen: Die Copilot-CLI kann mit Modellen mehrerer Hersteller laufen, und Relaybox sieht nicht, mit welchem. Erlaubt: claude, codex, agy (anderer Hersteller als gebaut)."

    public static func allowedReviewDrives(developedWith: DriveKind?) -> [DriveKind] {
        DriveKind.allCases.filter { canReview(reviewer: $0, developedWith: developedWith) }
    }

    // MARK: Documenting

    /// Whether a drive may document: only an AI Relaybox can set to „read only“ – the documenting AI must never change
    /// the project (the file is written by Relaybox). Copilot can't be, as far as known (until a switch for it is
    /// confirmed in a real run).
    public static func canDocument(_ drive: DriveKind) -> Bool {
        drive != .copilot
    }

    /// The sentence when `drive` is to document and can't; nil when it can.
    public static func documentProblem(_ drive: DriveKind) -> String? {
        canDocument(drive) ? nil
            : "GitHub Copilot kann Relaybox nicht auf „nur lesen“ stellen – bitte für Dokumentieren eine andere KI wählen."
    }

    /// The drives that may document, in the order of `DriveKind.allCases`.
    public static var allowedDocumentDrives: [DriveKind] {
        DriveKind.allCases.filter(canDocument)
    }

    /// The order in which a reviewer is picked when none is configured (or the configured one isn't allowed).
    static let reviewerPreference: [DriveKind] = [.codex, .agy, .claude]

    /// Picks a valid reviewer drive: prefers `configured` if valid, otherwise falls back cleanly.
    public static func defaultReviewer(forDevelopedWith dev: DriveKind?, configured: DriveKind?) -> DriveKind {
        if let configured, canReview(reviewer: configured, developedWith: dev) {
            return configured
        }
        return reviewerPreference.first { canReview(reviewer: $0, developedWith: dev) } ?? .codex
    }

    // MARK: Several builders

    /// Work several AIs built on (one after another since the last passed review): the reviewer must share a vendor
    /// with none of them. An empty list means „unknown“ – any reviewer but Copilot may check.
    public static func canReview(reviewer: DriveKind, developedWith devs: [DriveKind]) -> Bool {
        reviewer != .copilot && devs.allSatisfy { canReview(reviewer: reviewer, developedWith: $0) }
    }

    public static func allowedReviewDrives(developedWith devs: [DriveKind]) -> [DriveKind] {
        DriveKind.allCases.filter { canReview(reviewer: $0, developedWith: devs) }
    }

    /// Like the single-builder version, but nil when no drive may review work of all these builders (claude, codex
    /// and agy all built on it) – there is no fallback that would break the cross-review rule.
    public static func defaultReviewer(forDevelopedWith devs: [DriveKind], configured: DriveKind?) -> DriveKind? {
        if let configured, canReview(reviewer: configured, developedWith: devs) {
            return configured
        }
        return reviewerPreference.first { canReview(reviewer: $0, developedWith: devs) }
    }

    // MARK: Sessions (AI and model)

    /// Work built in these sessions: the reviewer must share a vendor with none of them (`families(ofSession:)`).
    /// Copilot never reviews. An empty list means „unknown“ – any reviewer but Copilot may check. `reviewerModel`: the
    /// model the reviewer would run with – its vendors count like a builder's (`families(ofSession:)`: Antigravity with
    /// a Claude model is Google **and** Anthropic).
    public static func canReview(reviewer: DriveKind, sessions: [DeveloperSession],
                                 confirmedCopilotFamily: ProviderFamily? = nil, reviewerModel: String? = nil) -> Bool {
        guard reviewer != .copilot else { return false }
        let mine = families(ofSession: DeveloperSession(drive: reviewer, model: reviewerModel))
        return sessions.allSatisfy {
            mine.isDisjoint(with: families(ofSession: $0, confirmedCopilotFamily: confirmedCopilotFamily))
        }
    }

    /// `reviewerModels`: the model each AI would review with (nil: none set).
    public static func allowedReviewDrives(sessions: [DeveloperSession], confirmedCopilotFamily: ProviderFamily? = nil,
                                           reviewerModels: (DriveKind) -> String? = { _ in nil }) -> [DriveKind] {
        DriveKind.allCases.filter {
            canReview(reviewer: $0, sessions: sessions, confirmedCopilotFamily: confirmedCopilotFamily, reviewerModel: reviewerModels($0))
        }
    }

    /// `configured` when it may review these sessions, else the first allowed in the usual order; nil when none may.
    public static func defaultReviewer(forSessions sessions: [DeveloperSession], configured: DriveKind?,
                                       confirmedCopilotFamily: ProviderFamily? = nil,
                                       reviewerModels: (DriveKind) -> String? = { _ in nil }) -> DriveKind? {
        func allowed(_ kind: DriveKind) -> Bool {
            canReview(reviewer: kind, sessions: sessions, confirmedCopilotFamily: confirmedCopilotFamily, reviewerModel: reviewerModels(kind))
        }
        if let configured, allowed(configured) { return configured }
        return reviewerPreference.first { allowed($0) }
    }

    /// The sentence when the reviewer may not check this work only because of the model it would run with (Antigravity
    /// with a Claude or OpenAI model over work of that vendor); nil otherwise – also when the AI itself is not allowed.
    public static func reviewerModelProblem(reviewer: DriveKind, model: String?, sessions: [DeveloperSession],
                                            confirmedCopilotFamily: ProviderFamily? = nil) -> String? {
        guard reviewer == .agy, let model, let vendor = family(ofModel: model), vendor != .google,
              canReview(reviewer: reviewer, sessions: sessions, confirmedCopilotFamily: confirmedCopilotFamily),
              !canReview(reviewer: reviewer, sessions: sessions, confirmedCopilotFamily: confirmedCopilotFamily, reviewerModel: model)
        else { return nil }
        return agyModelCannotReview(vendor)
    }

    /// „Antigravity läuft hier mit einem Claude-Modell und darf deshalb keine Arbeit von Claude prüfen.“
    public static func agyModelCannotReview(_ vendor: ProviderFamily) -> String {
        let (model, work) = switch vendor {
        case .anthropic: ("einem Claude-Modell", "Claude")
        case .openai: ("einem OpenAI-Modell", "OpenAI")
        case .google: ("einem Gemini-Modell", "Google")
        }
        return "Antigravity läuft hier mit \(model) und darf deshalb keine Arbeit von \(work) prüfen."
    }

    /// Whose work a review checks, with the models: like `reviewedBuilders`. `override` (`--entwickelt-mit`) replaces
    /// the list (no model); otherwise the sessions since the last passed review (`recorded`, from the item's notes)
    /// plus the one that has just ended (`session`); with neither, the builder `configured` for the project (no model –
    /// Relaybox doesn't know one was used).
    public static func reviewedSessions(recorded: [DeveloperSession], session: DeveloperSession?, override: DriveKind?,
                                        configured: DriveKind) -> [DeveloperSession] {
        if let override { return [DeveloperSession(drive: override)] }
        var sessions = recorded
        if let session {
            sessions.removeAll { $0 == session }
            sessions.append(session)
        }
        return sessions.isEmpty ? [DeveloperSession(drive: configured)] : sessions
    }

    /// Whose work a review checks. `override` (`--entwickelt-mit`) replaces the list. Otherwise every AI that built
    /// since the last passed review (`recorded`, from the item's notes) counts, plus the AI of the session that has just
    /// ended (`session` – it counts even if its note couldn't be written); with neither, the configured builder.
    public static func reviewedBuilders(recorded: [DriveKind], session: DriveKind?, override: DriveKind?,
                                        configured: DriveKind) -> [DriveKind] {
        if let override { return [override] }
        var builders = recorded
        if let session {
            builders.removeAll { $0 == session }
            builders.append(session)
        }
        return builders.isEmpty ? [configured] : builders
    }
}

/// Role-based AI configuration stored in `organize.json`.
public struct CLIDriveConfig: Codable, Equatable, Sendable {
    public var develop: DriveKind
    public var plan: DriveKind
    public var review: DriveKind
    public var design: DesignDrive
    /// The AI that documents (`document`); nil = no choice of its own – the builder documents (`effectiveDocument`).
    /// No vendor rule applies: the documenting AI only reads (the file is written by Relaybox), so its session doesn't
    /// count for the cross review. Only AIs `DriveRules.canDocument` allows can be chosen (`documentProblem`).
    public var document: DriveKind?
    public var autoMergeAfterGreenReview: Bool
    /// The reviewer may run commands in the project folder (needed for tests) – passed to the AI CLIs where their
    /// switches are confirmed (`AIRunner.arguments`). On by default: a verdict without tests is worth little.
    public var reviewMayRunCommands: Bool

    public init(
        develop: DriveKind = .claude,
        plan: DriveKind = .claude,
        review: DriveKind = .codex,
        design: DesignDrive = .codex,
        document: DriveKind? = nil,
        autoMergeAfterGreenReview: Bool = false,
        reviewMayRunCommands: Bool = true
    ) {
        self.develop = develop
        self.plan = plan
        // never Copilot, never the builder's vendor
        self.review = DriveRules.defaultReviewer(forDevelopedWith: develop, configured: review)
        self.design = design
        self.document = document
        self.autoMergeAfterGreenReview = autoMergeAfterGreenReview
        self.reviewMayRunCommands = reviewMayRunCommands
    }

    private enum CodingKeys: String, CodingKey {
        case develop, plan, review, design, document, autoMergeAfterGreenReview, reviewMayRunCommands
    }

    /// Field by field: an unknown AI name (a newer version on another machine) or a missing key falls back to the
    /// default for that one field only – the others keep their values. The cross review applies as in `init`; `design`
    /// is read as a `DesignDrive` – anything else (also „claude“) is Codex. A missing or unknown `document` is nil (the
    /// builder documents).
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let fallback = CLIDriveConfig()
        func drive(_ key: CodingKeys) -> DriveKind? { (try? c.decodeIfPresent(DriveKind.self, forKey: key)) ?? nil }
        self.init(
            develop: drive(.develop) ?? fallback.develop,
            plan: drive(.plan) ?? fallback.plan,
            review: drive(.review) ?? fallback.review,
            design: ((try? c.decodeIfPresent(DesignDrive.self, forKey: .design)) ?? nil) ?? fallback.design,
            document: drive(.document),
            autoMergeAfterGreenReview: ((try? c.decodeIfPresent(Bool.self, forKey: .autoMergeAfterGreenReview)) ?? nil)
                ?? fallback.autoMergeAfterGreenReview,
            reviewMayRunCommands: ((try? c.decodeIfPresent(Bool.self, forKey: .reviewMayRunCommands)) ?? nil)
                ?? fallback.reviewMayRunCommands
        )
    }

    /// The design AI that runs – every `DesignDrive` is allowed, so it is `design` itself.
    public var effectiveDesign: DesignDrive {
        design
    }

    /// The AI that documents: the own choice, else the builder.
    public var effectiveDocument: DriveKind {
        document ?? develop
    }

    /// The sentence when the AI that documents can't be used – also when it is inherited (no choice of its own, the
    /// builder is Copilot); nil otherwise.
    public var documentProblem: String? {
        DriveRules.documentProblem(effectiveDocument)
    }

    public func effectiveReview(developedWith: DriveKind?) -> DriveKind {
        DriveRules.defaultReviewer(forDevelopedWith: developedWith, configured: review)
    }

    /// Sets the builder. A reviewer that may no longer check its work is switched in the same step – to the first
    /// allowed one that is `installed` (order of `allowedReviewDrives`), else to the usual default reviewer – and
    /// returned as `changedReviewer` so the caller can say so; nil when the reviewer stays.
    public func settingDevelop(_ kind: DriveKind, installed: [DriveKind]) -> (config: CLIDriveConfig, changedReviewer: DriveKind?) {
        var config = self
        config.develop = kind
        guard !DriveRules.canReview(reviewer: review, developedWith: kind) else { return (config, nil) }
        let reviewer = DriveRules.allowedReviewDrives(developedWith: kind).first { installed.contains($0) }
            ?? DriveRules.defaultReviewer(forDevelopedWith: kind, configured: nil)
        config.review = reviewer
        return (config, reviewer)
    }

    /// The line that tells about a switched reviewer (`settingDevelop`), same in `rb` and the app.
    public static func reviewerSwitchedMessage(from old: DriveKind, to new: DriveKind, developer: DriveKind) -> String {
        "Zweit-KI-Prüfung auf \(new.label) umgestellt – \(old.label) darf Arbeit von \(developer.label) nicht prüfen."
    }

    /// The reviewer for work several AIs built on; nil when none may review it.
    public func effectiveReview(developedWith devs: [DriveKind]) -> DriveKind? {
        DriveRules.defaultReviewer(forDevelopedWith: devs, configured: review)
    }

    /// The reviewer for work built in these sessions (AI and model, `DriveRules.families(ofSession:)`); nil when none
    /// may review it.
    public func effectiveReview(sessions: [DeveloperSession],
                                confirmedCopilotFamily: DriveRules.ProviderFamily? = nil) -> DriveKind? {
        DriveRules.defaultReviewer(forSessions: sessions, configured: review, confirmedCopilotFamily: confirmedCopilotFamily)
    }
}

/// Reads the reviewer's verdict: the *last* line starting with `ERGEBNIS:` decides, so an echoed instruction
/// („ERGEBNIS: OK … oder ERGEBNIS: ZURUECK …“) earlier in the output can't count as a pass.
/// Without such a line – or with a word other than `OK`/`ZURUECK` after it (standing on its own: `OKAY` is no `OK`) –
/// the outcome is `.unclear`:
/// the review didn't yield a verdict and must not change the item.
public struct ReviewVerdict: Equatable, Sendable {
    public enum Outcome: Sendable, Equatable {
        case passed
        case rejected
        case unclear
    }

    public let outcome: Outcome
    public let summary: String
    /// The folder the reviewer says it worked in (last line `ORDNER: <Pfad>`), nil when it didn't say. A reviewer
    /// may silently work in some other project (`agy -p` in a folder it hasn't been allowed into yet): its verdict
    /// only counts when this folder is the project's (`sameFolder`).
    public var workFolder: String?

    public var passed: Bool { outcome == .passed }

    public init(outcome: Outcome, summary: String, workFolder: String? = nil) {
        self.outcome = outcome
        self.summary = summary
        self.workFolder = workFolder
    }

    public init(passed: Bool, summary: String) {
        self.init(outcome: passed ? .passed : .rejected, summary: summary)
    }

    public static func parse(_ output: String) -> ReviewVerdict {
        var verdict = parseResult(output)
        verdict.workFolder = parseWorkFolder(output)
        return verdict
    }

    /// The rest of the last line starting with `ORDNER:` (after Markdown marks at its start), without enclosing
    /// backticks or quotes; nil when there is none or it is empty.
    static func parseWorkFolder(_ output: String) -> String? {
        let marks = CharacterSet(charactersIn: "*`_#>- \t")
        let line = output.components(separatedBy: .newlines)
            .map { String($0.unicodeScalars.drop { marks.contains($0) }) }
            .last { $0.uppercased().hasPrefix("ORDNER:") }
        guard let line else { return nil }
        var rest = line.dropFirst("ORDNER:".count).trimmingCharacters(in: CharacterSet(charactersIn: "* \t"))
        let pairs: [(Character, Character)] = [("`", "`"), ("\"", "\""), ("'", "'"), ("„", "“"), ("“", "”"), ("‚", "‘")]
        var changed = true
        while changed {
            changed = false
            for (open, close) in pairs where rest.count >= 2 && rest.first == open && rest.last == close {
                rest = String(rest.dropFirst().dropLast()).trimmingCharacters(in: .whitespaces)
                changed = true
            }
        }
        return rest.isEmpty ? nil : rest
    }

    /// True when the folder a reviewer named is `expected`: both resolved (symlinks, `~`, `.`/`..`, so `/tmp/x` and
    /// `/private/tmp/x` are the same), without a closing `/`, case ignored. A relative path never matches – it
    /// says nothing about where the reviewer was. Under Windows the paths are compared as written (`windowsForm`):
    /// `\` and `/` alike, and the forms of Git Bash (`/c/…`) and WSL (`/mnt/c/…`) are the drive `c:/…`.
    public static func sameFolder(_ reported: String, _ expected: String, style: PathStyle = .current) -> Bool {
        if style == .windows {
            guard let a = windowsForm(reported), let b = windowsForm(expected) else { return false }
            return a == b
        }
        func normalized(_ path: String) -> String? {
            let full = RelayboxConfig.expandTilde(path.trimmingCharacters(in: .whitespaces))
            guard PathRules.isAbsolute(full, style: .posix) else { return nil }
            var p = URL(fileURLWithPath: full).resolvingSymlinksInPath().standardizedFileURL.path
            while p.count > 1, p.hasSuffix("/") { p.removeLast() }
            #if os(macOS)
            // symlinks are only resolved for paths that exist: `/tmp`, `/var`, `/etc` are `/private/…` either way
            for top in ["/tmp", "/var", "/etc"] where p == "/private" + top || p.hasPrefix("/private" + top + "/") {
                p.removeFirst("/private".count)
            }
            #endif
            return p.lowercased()
        }
        guard let a = normalized(reported), let b = normalized(expected) else { return false }
        return a == b
    }

    /// A Windows path for comparing, or nil when it isn't absolute: `~` expanded, `\` → `/`, `/c/…` (Git Bash) and
    /// `/mnt/c/…` (WSL) → `c:/…`, `.`/`..` resolved, no closing `/`, lower case. `C:\Users\Anna\p`,
    /// `/c/Users/anna/p/` and `/mnt/c/users/anna/p` all give `c:/users/anna/p`; `\\srv\frei\p` gives `//srv/frei/p`.
    static func windowsForm(_ path: String, home: String = RelayboxPaths.home) -> String? {
        var p = PathRules.expandTilde(path.trimmingCharacters(in: .whitespaces), home: home, style: .windows)
            .replacingOccurrences(of: "\\", with: "/")
        func driveForm(after prefix: String) -> String? {
            guard p.lowercased().hasPrefix(prefix) else { return nil }
            let rest = Array(p.dropFirst(prefix.count))
            guard let letter = rest.first, letter.isASCII, letter.isLetter, rest.count == 1 || rest[1] == "/" else { return nil }
            return "\(letter):/" + String(rest.dropFirst(min(2, rest.count)))
        }
        if let drive = driveForm(after: "/mnt/") ?? driveForm(after: "/") { p = drive }
        guard PathRules.isAbsolute(p, style: .windows) else { return nil }
        let raw = p.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        if PathRules.isNetworkPath(p) {
            return ("//" + PathRules.components(raw.joined(separator: "/"), style: .windows).joined(separator: "/")).lowercased()
        }
        // the drive stays: `C:/..` is `C:/`
        let rest = PathRules.components(raw.dropFirst().joined(separator: "/"), style: .windows)
        return (raw[0] + "/" + rest.joined(separator: "/")).lowercased()
    }

    static func parseResult(_ output: String) -> ReviewVerdict {
        let line = output.components(separatedBy: .newlines)
            .map {
                $0.replacingOccurrences(of: "*", with: "").replacingOccurrences(of: "`", with: "")
                    .trimmingCharacters(in: CharacterSet(charactersIn: "_ \t#>-"))
            }
            .last { $0.uppercased().hasPrefix("ERGEBNIS:") }
        guard let line else { return ReviewVerdict(outcome: .unclear, summary: "Kein klares Ergebnis der Prüfung") }
        let rest = line.dropFirst("ERGEBNIS:".count).trimmingCharacters(in: .whitespaces)
        let upper = rest.uppercased()
        // the verdict word stands on its own: „OKAY ist das nicht“ is no pass
        for (word, outcome) in [("OK", Outcome.passed), ("ZURUECK", .rejected), ("ZURÜCK", .rejected)]
        where upper.hasPrefix(word) && (upper.dropFirst(word.count).first.map { !$0.isLetter && !$0.isNumber } ?? true) {
            let summary = rest.dropFirst(word.count).trimmingCharacters(in: CharacterSet(charactersIn: " :–-"))
            return ReviewVerdict(outcome: outcome, summary: summary)
        }
        return ReviewVerdict(outcome: .unclear, summary: rest)
    }
}
