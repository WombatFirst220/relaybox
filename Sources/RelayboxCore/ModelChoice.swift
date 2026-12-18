import Foundation

/// A role an AI plays – the word in `organize.json` (`modelle`, `modelleJeProjekt`, `kiJeProjekt`) and in `rb`.
/// The AI of each role for all projects stays in `organize.json › cli` (`CLIDriveConfig`), so older versions read it.
public enum DriveRole: String, CaseIterable, Sendable {
    case bauen, planen, pruefen, design, doku

    /// The role a word in `rb` names – the German words (also with „ü“) and the field names of `cli`.
    public static func fromCLI(_ word: String) -> DriveRole? {
        switch word.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "bauen", "develop", "umsetzen": .bauen
        case "planen", "plan", "ausarbeiten": .planen
        case "pruefen", "prüfen", "review": .pruefen
        case "design", "asset", "bilder": .design
        case "doku", "dokumentieren", "document": .doku
        default: nil
        }
    }

    /// The role in everyday words.
    public var label: String {
        switch self {
        case .bauen: "Bauen"
        case .planen: "Planen & Ausarbeiten"
        case .pruefen: "Prüfen"
        case .design: "Design & Bilder"
        case .doku: "Dokumentieren"
        }
    }
}

/// A model name that is safe to hand to an AI CLI as a start option (`--model <Name>`, `-m <Name>`). Relaybox checks
/// only the form, never whether the model exists – the AI says that itself. The name comes from the pool (written by
/// other machines), so it is checked on every read, not only when it is typed.
public struct ModelName: Equatable, Hashable, Sendable {
    public let value: String

    /// The longest name accepted.
    public static let maxLength = 100

    /// The characters a name may hold besides ASCII letters and digits.
    static let extraCharacters: Set<Character> = [".", "_", "-", ":", "/", "@", "+", "[", "]"]

    /// nil when the form doesn't fit: after trimming whitespace 1 – 100 characters, only `A–Z a–z 0–9` and
    /// `. _ - : / @ + [ ]`, starting with a letter or digit (so never `-`), no `..`. Spaces and round brackets are left
    /// out on purpose although they would be harmless as an argument of their own (whether names of `agy` or Copilot
    /// need them is open).
    public init?(_ raw: String) {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.count <= Self.maxLength, !text.contains("..") else { return nil }
        guard let first = text.first, Self.isASCIILetterOrDigit(first) else { return nil }
        guard text.allSatisfy({ Self.isASCIILetterOrDigit($0) || Self.extraCharacters.contains($0) }) else { return nil }
        value = text
    }

    private static func isASCIILetterOrDigit(_ c: Character) -> Bool {
        guard c.unicodeScalars.count == 1, let v = c.unicodeScalars.first?.value else { return false }
        return (0x30...0x39).contains(v) || (0x41...0x5A).contains(v) || (0x61...0x7A).contains(v)
    }

    /// The sentence for the user when `raw` is no model name; nil when it is one.
    public static func problem(_ raw: String) -> String? {
        guard ModelName(raw) == nil else { return nil }
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty {
            return "Bitte einen Modellnamen angeben – oder „standard“ für das Modell, das in der KI eingestellt ist."
        }
        if text.hasPrefix("-") { return "Ein Modellname kann nicht mit „-“ beginnen." }
        return "„\(DriveChoice.shown(raw))“ ist kein Modellname: erlaubt sind Buchstaben, Ziffern und . _ - : / @ + [ ] "
            + "ohne Leerzeichen (höchstens \(maxLength) Zeichen)."
    }
}

/// The models per role, as stored in `organize.json`: `modelle` (all projects) and `modelleJeProjekt`. Stored per role
/// **and AI**, so a model name of one AI never reaches another when the AI of a role changes. Names are kept as written
/// (a broken one too) – `ModelChoice.resolve` checks them.
public struct ModelSettings: Equatable, Sendable {
    /// Role → AI short name → model.
    public var global: [DriveRole: [String: String]]
    /// Project → role → AI short name → model (`""` = the AI's own default, also when all projects have another).
    public var perProject: [String: [DriveRole: [String: String]]]

    public init(global: [DriveRole: [String: String]] = [:], perProject: [String: [DriveRole: [String: String]]] = [:]) {
        self.global = global
        self.perProject = perProject
    }

    /// Read tolerantly from the raw values of `modelle` and `modelleJeProjekt`: unknown role words and entries that
    /// aren't texts are passed over (they stay in the file – only `TaskPool.setModel` writes, and only its one entry).
    public init(rawGlobal: Any?, rawPerProject: Any?) {
        global = Self.roles(rawGlobal)
        var projects: [String: [DriveRole: [String: String]]] = [:]
        for (project, value) in (rawPerProject as? [String: Any]) ?? [:] {
            let roles = Self.roles(value)
            if !roles.isEmpty { projects[project] = roles }
        }
        perProject = projects
    }

    private static func roles(_ raw: Any?) -> [DriveRole: [String: String]] {
        var out: [DriveRole: [String: String]] = [:]
        for (word, value) in (raw as? [String: Any]) ?? [:] {
            guard let role = DriveRole(rawValue: word), let drives = value as? [String: Any] else { continue }
            var models: [String: String] = [:]
            for (drive, model) in drives {
                if let model = model as? String { models[drive] = model }
            }
            if !models.isEmpty { out[role] = models }
        }
        return out
    }
}

/// Where the model of a start comes from.
public enum ModelSource: Equatable, Sendable {
    /// Named at the call (`--modell`).
    case call
    /// Entered for the project (`""` there = the AI's own default).
    case project
    /// Entered for all projects.
    case global
    /// Nothing entered: the AI runs with the model set in it – nothing is passed.
    case driveDefault
    /// A stored name that isn't a model name (changed by hand, damaged, from another version). It is never passed on,
    /// and nothing starts with the AI's default instead – the caller says so and stops.
    case invalid(stored: String)
}

public enum ModelChoice {
    /// The model for `role` when `drive` runs it – `drive` is always the AI that really runs (after `--mit`, else from
    /// `TaskPool.drives(project:)`), so the model follows the AI of the project. Order: `explicit` → the project's entry
    /// for (role, AI) → the entry for all projects → the AI's own default.
    public static func resolve(role: DriveRole, drive: String, project: String?, explicit: ModelName?,
                               settings: ModelSettings) -> (model: ModelName?, source: ModelSource) {
        if let explicit { return (explicit, .call) }
        if let project, let stored = settings.perProject[project]?[role]?[drive] {
            if stored.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return (nil, .project) }
            guard let model = ModelName(stored) else { return (nil, .invalid(stored: stored)) }
            return (model, .project)
        }
        // an empty text is only meaningful in a project; for all projects it is the same as no entry
        if let stored = settings.global[role]?[drive], !stored.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            guard let model = ModelName(stored) else { return (nil, .invalid(stored: stored)) }
            return (model, .global)
        }
        return (nil, .driveDefault)
    }
}

// MARK: - The AI per project (owner's answer to F-14)

/// The AIs a project uses instead of those for all projects, as stored in `organize.json › kiJeProjekt`:
/// project → role word → AI short name as text (`claude`, `codex`, `agy`, `copilot`; for `design` `codex`, `agy`,
/// `claude-design`; for `doku` also `bau-ki` – the project's builder documents). Text, not a type, so an AI of a newer version on another machine isn't lost. Missing entry = the AI
/// for all projects (`cli`).
public struct DriveSettings: Equatable, Sendable {
    public var perProject: [String: [DriveRole: String]]

    /// The word under `doku` for „in this project the project's builder documents“ (also when all projects have an AI
    /// of their own for documenting).
    public static let buildDriveWord = "bau-ki"

    public init(perProject: [String: [DriveRole: String]] = [:]) {
        self.perProject = perProject
    }

    /// Read tolerantly from the raw value of `kiJeProjekt`: unknown role words and values that aren't texts are passed
    /// over (they stay in the file).
    public init(raw: Any?) {
        var projects: [String: [DriveRole: String]] = [:]
        for (project, value) in (raw as? [String: Any]) ?? [:] {
            var roles: [DriveRole: String] = [:]
            for (word, drive) in (value as? [String: Any]) ?? [:] {
                if let role = DriveRole(rawValue: word), let drive = drive as? String { roles[role] = drive }
            }
            if !roles.isEmpty { projects[project] = roles }
        }
        perProject = projects
    }
}

/// Where the AI of a role comes from in a project.
public enum DriveSource: Equatable, Sendable {
    /// As in all projects (`cli`).
    case global
    /// Entered for the project.
    case project
    /// Only `pruefen`: the entered or inherited reviewer is of the vendor of the project's builder – switched to an
    /// allowed one (the cross review comes first). `from` is the AI's short name before the switch.
    case adjusted(from: String)
    /// Only `doku`: the project's builder documents – entered as `bau-ki`, or no choice of its own in the project nor
    /// for all projects (`EffectiveDrives.entries` tells the two apart).
    case buildDrive
    /// The project names an AI this version doesn't know or the role's rule forbids. It is never silently replaced:
    /// `config` holds the AI for all projects for this role (so display and rules can work), but every start checks
    /// `EffectiveDrives.problem` first and stops.
    case invalid(stored: String)
}

/// The AIs that apply in one project (or for all projects) – the result of `DriveChoice.effective`.
public struct EffectiveDrives: Equatable, Sendable {
    public let project: String?
    /// `cli` with the project's deviations – all rules applied. Its two switches always come from `cli`.
    public let config: CLIDriveConfig
    public let sources: [DriveRole: DriveSource]
    /// The project's entries as written (`kiJeProjekt › <Projekt>`, also `bau-ki` and invalid ones) – for display.
    public let entries: [DriveRole: String]

    public init(project: String?, config: CLIDriveConfig, sources: [DriveRole: DriveSource],
                entries: [DriveRole: String] = [:]) {
        self.project = project
        self.config = config
        self.sources = sources
        self.entries = entries
    }

    /// The sentence when the AI that documents in this project can't be used (Copilot – also inherited from the
    /// project's builder without a choice of its own); nil otherwise. An invalid entry is `problem(.doku)`.
    public var documentProblem: String? {
        config.documentProblem
    }

    /// The sentence for the user when the project names an AI for `role` that can't be used; nil otherwise.
    public func problem(_ role: DriveRole) -> String? {
        guard case .invalid(let stored) = sources[role] else { return nil }
        return "Für \(role.label) ist in \(project.map(DriveChoice.shown) ?? "diesem Projekt") eine KI eingetragen, "
            + "die hier nicht geht („\(DriveChoice.shown(stored))“)."
    }

    /// The roles whose AI isn't simply the one for all projects (entered, adjusted or invalid – for `doku` also the
    /// entered `bau-ki`), in the order of `DriveRole.allCases`.
    public var deviatingRoles: [DriveRole] {
        DriveRole.allCases.filter { role in
            switch sources[role] {
            case .project?, .adjusted?, .invalid?: true
            case .buildDrive?: entries[role] != nil
            default: false
            }
        }
    }
}

/// The one place that says which AI a role uses in a project: call (`--mit`, decided by the caller) → project
/// (`kiJeProjekt`) → all projects (`cli`). `rb`, cockpit, app and service learn it only through
/// `TaskPool.drives(project:)`, which calls this.
public enum DriveChoice {
    /// Text from the pool or the command line in a sentence: one line (no control characters), at most 40 columns.
    static func shown(_ raw: String) -> String {
        TerminalText.fit(TerminalText.line(raw), width: 40, fill: nil)
    }

    /// The AIs for `project`: without a project or without entries `cli` (all sources `.global`). With entries, per role:
    /// - `bauen`, `planen`: every name `DriveKind.fromCLI` knows → `.project`.
    /// - `pruefen`: the candidate is the project's entry, else `cli.review`; the result is
    ///   `DriveRules.defaultReviewer(forDevelopedWith: <project's builder>, configured: <candidate>)`. When it differs
    ///   from the candidate → `.adjusted(from:)`. An entered `copilot` → `.invalid` (Copilot never reviews).
    /// - `design`: only `codex`, `agy`, `claude-design` → `.project`; `claude`, `copilot` and anything else → `.invalid`.
    /// - `doku`: the project's entry (an AI `DriveRules.canDocument` allows → `.project`; `bau-ki` → the project's
    ///   builder, `.buildDrive`) → `cli.document` (`.global`) → the project's builder (`.buildDrive`). `config.document`
    ///   is set so that `config.effectiveDocument` is the AI that documents. An entered `copilot` → `.invalid`.
    /// - an unknown name in any role → `.invalid(stored:)`; `config` keeps the AI for all projects for that role.
    public static func effective(cli: CLIDriveConfig, project: String?, settings: DriveSettings) -> EffectiveDrives {
        var sources: [DriveRole: DriveSource] = [.bauen: .global, .planen: .global, .pruefen: .global, .design: .global,
                                                 .doku: cli.document == nil ? .buildDrive : .global]
        guard let project, let entries = settings.perProject[project], !entries.isEmpty else {
            return EffectiveDrives(project: project, config: cli, sources: sources)
        }
        var config = cli

        if let raw = entries[.bauen] {
            if let kind = DriveKind.fromCLI(raw) { config.develop = kind; sources[.bauen] = .project }
            else { sources[.bauen] = .invalid(stored: raw) }
        }
        if let raw = entries[.planen] {
            if let kind = DriveKind.fromCLI(raw) { config.plan = kind; sources[.planen] = .project }
            else { sources[.planen] = .invalid(stored: raw) }
        }

        var candidate = cli.review
        var reviewSource: DriveSource = .global
        if let raw = entries[.pruefen] {
            if let kind = DriveKind.fromCLI(raw), kind != .copilot {
                candidate = kind
                reviewSource = .project
            } else {
                reviewSource = .invalid(stored: raw)
            }
        }
        let reviewer = DriveRules.defaultReviewer(forDevelopedWith: config.develop, configured: candidate)
        config.review = reviewer
        if reviewer != candidate {
            // an invalid entry stays invalid (the start stops); otherwise say that the rule switched the reviewer
            if case .invalid = reviewSource {} else { reviewSource = .adjusted(from: candidate.cliSlug) }
        }
        sources[.pruefen] = reviewSource

        if let raw = entries[.design] {
            if let design = DesignDrive(rawValue: raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()) {
                config.design = design
                sources[.design] = .project
            } else {
                sources[.design] = .invalid(stored: raw)
            }
        }
        // after `bauen`: without a choice of its own the project's builder documents
        if let raw = entries[.doku] {
            let word = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if word == DriveSettings.buildDriveWord {
                config.document = nil
                sources[.doku] = .buildDrive
            } else if let kind = DriveKind.fromCLI(raw), DriveRules.canDocument(kind) {
                config.document = kind
                sources[.doku] = .project
            } else {
                sources[.doku] = .invalid(stored: raw)
            }
        }
        // the two switches are the same for all projects
        config.autoMergeAfterGreenReview = cli.autoMergeAfterGreenReview
        config.reviewMayRunCommands = cli.reviewMayRunCommands
        return EffectiveDrives(project: project, config: config, sources: sources, entries: entries)
    }

    /// Why `raw` can't be entered for `role` in the project of `base` (checked before saving); nil when it can.
    public static func problem(setting role: DriveRole, to raw: String, base: EffectiveDrives) -> String? {
        switch role {
        case .bauen, .planen:
            return DriveKind.fromCLI(raw) == nil ? unknownDrive(raw) : nil
        case .pruefen:
            guard let kind = DriveKind.fromCLI(raw) else { return unknownDrive(raw) }
            guard kind != .copilot else { return DriveRules.copilotCannotReview }
            let builder = base.config.develop
            guard DriveRules.canReview(reviewer: kind, developedWith: builder) else {
                if let project = base.project {
                    return "Prüfen muss in \(shown(project)) eine KI eines anderen Herstellers sein als Bauen (dort: \(builder.label))."
                }
                return "Prüfen muss eine KI eines anderen Herstellers sein als Bauen (\(builder.label))."
            }
            return nil
        case .design:
            if DesignDrive.fromCLI(raw) != nil { return nil }
            if let kind = DriveKind.fromCLI(raw) { return CLIArguments.designRule(kind) }
            return CLIArguments.unknownDesignDrive(shown(raw))
        case .doku:
            if raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == DriveSettings.buildDriveWord { return nil }
            guard let kind = DriveKind.fromCLI(raw) else { return unknownDrive(raw) }
            return DriveRules.documentProblem(kind)
        }
    }

    public static func unknownDrive(_ raw: String) -> String {
        "Unbekannte KI „\(shown(raw))“. Erlaubt: \(CLIArguments.driveNames)."
    }
}

extension Organization {
    /// `project` enters an AI or a model of its own (`kiJeProjekt`, `modelleJeProjekt` – entries this version reads).
    public func hasOwnDrivesOrModels(_ project: String) -> Bool {
        drives.perProject[project] != nil || models.perProject[project] != nil
    }
}

// MARK: - Suggestions for model names (RF-83)

/// Suggestions for model names – a help, never the only choice and never a list Relaybox checks against (any name of
/// the right form goes, `ModelName`). Pure functions: `rb antriebe modelle`, the cockpit and the app show them.
public enum ModelSuggestions {
    /// At most this many suggestions.
    public static let limit = 12

    /// Vorschläge, keine Prüfliste: the short names an AI CLI names itself. `claude --help` (2.1.349) names `fable`,
    /// `opus` and `sonnet`; `haiku` isn't named there, but was taken in the trial run (RF-86: „Haiku 5.5“). For `codex`, `agy` and `copilot` nothing is
    /// built in – their names change too often and aren't documented here.
    static let builtIn: [String: [String]] = [
        "claude": ["fable", "opus", "sonnet", "haiku"],
    ]

    /// The AI whose model names `drive` takes: Claude Design (`claude-design`) runs in `claude`.
    static func program(_ drive: String) -> String {
        let slug = drive.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return slug == DesignDrive.claudeDesign.cliSlug ? DriveKind.claude.cliSlug : slug
    }

    /// The suggestions for `drive` (an AI short name as stored: `claude`, `codex`, `agy`, `copilot`, `claude-design`),
    /// in this order, without duplicates, at most `limit`: (1) the names already entered for this AI – in `modelle`
    /// (roles in their order), then in `modelleJeProjekt` (projects by name); a stored name of the wrong form and the
    /// empty text („Standard der KI“) are left out; Claude Code and Claude Design share their names; (2) the short names
    /// the AI names in its own help (only `claude`).
    public static func list(for drive: String, settings: ModelSettings) -> [String] {
        let program = program(drive)
        let keys = program == DriveKind.claude.cliSlug ? [DriveKind.claude.cliSlug, DesignDrive.claudeDesign.cliSlug] : [program]
        var out: [String] = []
        func add(_ raw: String?) {
            guard out.count < limit, let raw, let name = ModelName(raw), !out.contains(name.value) else { return }
            out.append(name.value)
        }
        func addUsed(_ roles: [DriveRole: [String: String]]) {
            for role in DriveRole.allCases {
                for key in keys { add(roles[role]?[key]) }
            }
        }
        addUsed(settings.global)
        for project in settings.perProject.keys.sorted() { addUsed(settings.perProject[project] ?? [:]) }
        for name in builtIn[program] ?? [] { add(name) }
        return out
    }

    /// The line under the suggestions: where the AI shows its names. nil for an AI this version doesn't know.
    public static func hint(for drive: String) -> String? {
        switch program(drive) {
        case "claude": "Auch volle Modellnamen gehen."
        case "codex": "Modellnamen stehen in der Hilfe von Codex."
        // `agy models` also lists Claude models: with one agy counts as that vendor too (`DriveRules.families(ofSession:)`)
        case "agy": "Alle Modelle zeigt: agy models – mit einem Claude- oder GPT-Modell zählt agy bei der Kreuz-Prüfung auch als dieser Hersteller."
        case "copilot": "Modellnamen zeigt: copilot help"
        default: nil
        }
    }

    /// Heading over the output of `agy models` (shown as it is, never read: its form isn't documented).
    public static let agyListHeading = "Das meldet agy selbst:"
    /// Said when `agy models` fails or gives nothing.
    public static let agyListFailed = "agy hat keine Liste geliefert (angemeldet?)."
    /// How long `agy models` may take.
    public static let agyListTimeout: TimeInterval = 15

    /// What `rb antriebe modelle agy` shows from `agy models`: the output with control characters made harmless
    /// (`TerminalText`), one line each, trailing empty lines cut – or nil when the call failed or gave nothing (the
    /// caller says `agyListFailed` then).
    public static func agyListLines(exitCode: Int32, stdout: String, timedOut: Bool = false) -> [String]? {
        guard exitCode == 0, !timedOut else { return nil }
        // „\r\n“ is one Character in Swift: unify the line ends before splitting
        let unified = stdout.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        var lines = unified.split(separator: "\n", omittingEmptySubsequences: false).map { TerminalText.line(String($0)) }
        while let last = lines.last, last.trimmingCharacters(in: .whitespaces).isEmpty { lines.removeLast() }
        while let first = lines.first, first.trimmingCharacters(in: .whitespaces).isEmpty { lines.removeFirst() }
        return lines.isEmpty ? nil : lines
    }
}
