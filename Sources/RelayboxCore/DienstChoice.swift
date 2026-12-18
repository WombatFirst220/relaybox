import Foundation

/// One sentence about the Relaybox-Dienst for the user – why a role can't run, why a setting isn't taken.
public struct DienstSentence: Error, Equatable, Sendable {
    public var sentence: String
    public init(_ sentence: String) { self.sentence = sentence }
}

extension DienstSentence: LocalizedError {
    public var errorDescription: String? { sentence }
}

/// Where the AI of a role comes from in the dienst.
public enum DienstDriveSource: Equatable, Sendable {
    /// `dienst.json` names it („für den Dienst eingestellt“).
    case dienst
    /// The project's AI roles in the dienst's pool – entered for the project, as in all projects, or adjusted
    /// (`DriveSource`) („aus den KI-Rollen von <Projekt>“).
    case pool(DriveSource)
    /// Documenting only: the builder of this run (no documenting AI named for the dienst or the project).
    case buildDrive

    /// `für den Dienst eingestellt` / `aus den KI-Rollen von <Projekt>` / `Bau-KI dieses Laufs` – as `rb dienst zeigen`,
    /// the app and the web page say it.
    public func text(project: String) -> String {
        switch self {
        case .dienst: "für den Dienst eingestellt"
        case .pool: "aus den KI-Rollen von \(project)"
        case .buildDrive: "Bau-KI dieses Laufs"
        }
    }
}

/// Where the model of a role comes from in the dienst.
public enum DienstModelOrigin: Equatable, Sendable {
    /// `dienst.json › modelle` (`""` there: the AI's own default).
    case dienst
    /// The dienst's pool: the project's entry, the one for all projects, or none (`.driveDefault`).
    case pool(ModelSource)
    /// A stored name that is no model name – nothing starts.
    case invalid(stored: String)
}

/// Which AI and which model the dienst uses for each role in a project (RF-84) – pure functions in the core, so `rb`,
/// the app and the dienst say the same (`rb` and the app never import the dienst's own target):
///
/// - **AI** per role: `dienst.json › bauen`/`pruefen` → the AI that applies to the project in the dienst's pool
///   (`TaskPool.drives(project:)`: `kiJeProjekt` → `cli`) → without a pool only `dienst.json`. Documenting (RF-97):
///   `dienst.json › dokumentieren` → the project's documenting AI from the pool → the builder of this run. The dienst's locks hold for the result, wherever it
///   comes from: Copilot never builds (its model's vendor can't be told), the reviewer is always of another vendor
///   (`ReviewRun.chooseReviewer` at review time), Copilot never documents.
/// - **Model** for the AI that applies: `dienst.json › modelle` → `modelleJeProjekt` → `modelle` of the dienst's pool →
///   the AI's own default.
public enum DienstChoice {
    /// The AIs of one project in the dienst. A role that can't be used carries the sentence for the item.
    public struct Resolved: Equatable, Sendable {
        public var build: Result<DriveKind, DienstSentence>
        /// The reviewer wished for; nil: none named (without a pool) – the first allowed one reviews.
        public var review: Result<DriveKind?, DienstSentence>
        public var document: Result<DriveKind, DienstSentence>
        public var sources: [DriveRole: DienstDriveSource]
    }

    /// The roles the dienst runs and `rb dienst ki`/`modell` set.
    public static let settableRoles: [DriveRole] = [.bauen, .pruefen, .doku]

    /// When a role other than these is asked for.
    public static let onlyTheseRoles = "Für den Dienst gibt es nur die Rollen bauen, pruefen und doku."

    /// The AIs of `project`: `permission` is its `dienst.json`, `poolDrives` what applies to it in the dienst's pool
    /// (`TaskPool.drives(project:)`; nil: the dienst runs without a pool).
    public static func resolve(project: String, permission: DienstPermission, poolDrives: EffectiveDrives?) -> Resolved {
        var sources: [DriveRole: DienstDriveSource] = [:]

        // building
        let build: Result<DriveKind, DienstSentence>
        if let raw = permission.buildDrive?.trimmingCharacters(in: .whitespaces), !raw.isEmpty {
            sources[.bauen] = .dienst
            build = permission.buildDriveKind.map { .success($0) } ?? .failure(invalidDrive(.bauen, project: project))
        } else if let pool = poolDrives {
            sources[.bauen] = .pool(pool.sources[.bauen] ?? .global)
            build = pool.problem(.bauen) == nil ? .success(pool.config.develop) : .failure(invalidDrive(.bauen, project: project))
        } else {
            build = .failure(noDrive(.bauen, project: project))
        }
        let checkedBuild: Result<DriveKind, DienstSentence> = build.flatMap { kind in
            // Copilot never builds in the dienst (Claude Design is no AI of this role at all)
            if let blocked = AIRunner.unattendedBuildProblem(kind) { return .failure(DienstSentence(blocked)) }
            return .success(kind)
        }

        // reviewing: only the wish – the cross review and who is ready decide at review time
        let review: Result<DriveKind?, DienstSentence>
        if let raw = permission.reviewDrive?.trimmingCharacters(in: .whitespaces), !raw.isEmpty {
            sources[.pruefen] = .dienst
            review = permission.reviewDriveKind.map { .success($0) } ?? .failure(invalidDrive(.pruefen, project: project))
        } else if let pool = poolDrives {
            sources[.pruefen] = .pool(pool.sources[.pruefen] ?? .global)
            review = pool.problem(.pruefen) == nil ? .success(pool.config.review) : .failure(invalidDrive(.pruefen, project: project))
        } else {
            review = .success(nil)
        }

        // documenting: the dienst's own, the project's documenting AI, else the builder of this run
        let document: Result<DriveKind, DienstSentence>
        if let raw = permission.documentDrive?.trimmingCharacters(in: .whitespaces), !raw.isEmpty {
            sources[.doku] = .dienst
            if let kind = permission.documentDriveKind {
                document = DriveRules.documentProblem(kind).map { .failure(DienstSentence($0)) } ?? .success(kind)
            } else {
                document = .failure(invalidDrive(.doku, project: project))
            }
        } else if let pool = poolDrives, pool.sources[.doku] != .buildDrive {
            sources[.doku] = .pool(pool.sources[.doku] ?? .global)
            if pool.problem(.doku) != nil {
                document = .failure(invalidDrive(.doku, project: project))
            } else if let kind = pool.config.document {
                document = DriveRules.documentProblem(kind).map { .failure(DienstSentence($0)) } ?? .success(kind)
            } else {
                sources[.doku] = .buildDrive
                document = documentByBuilder(build)
            }
        } else {
            sources[.doku] = .buildDrive
            document = documentByBuilder(build)
        }
        return Resolved(build: checkedBuild, review: review, document: document, sources: sources)
    }

    private static func documentByBuilder(_ build: Result<DriveKind, DienstSentence>) -> Result<DriveKind, DienstSentence> {
        build.flatMap { kind in DriveRules.documentProblem(kind).map { .failure(DienstSentence($0)) } ?? .success(kind) }
    }

    /// `Für <Rolle> ist in <Projekt> eine KI eingetragen, die hier nicht geht.`
    public static func invalidDrive(_ role: DriveRole, project: String) -> DienstSentence {
        DienstSentence("Für \(role.label) ist in \(project) eine KI eingetragen, die hier nicht geht.")
    }

    /// Without a pool and without an entry in `dienst.json` nobody named the AI.
    public static func noDrive(_ role: DriveRole, project: String) -> DienstSentence {
        DienstSentence("Für \(role.label) ist in \(project) keine KI für den Dienst eingestellt.")
    }

    // MARK: Models

    /// The model for `role` when `drive` runs it in `project`: `dienst.json › modelle` → `modelleJeProjekt` → `modelle`
    /// of the dienst's pool (`poolModels`; nil without a pool) → the AI's own default (nil).
    public static func model(role: DriveRole, drive: DriveKind, project: String, permission: DienstPermission,
                             poolModels: ModelSettings?) -> (model: ModelName?, origin: DienstModelOrigin) {
        if let stored = permission.model(role: role, drive: drive.cliSlug) {
            if stored.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return (nil, .dienst) }
            guard let model = ModelName(stored) else { return (nil, .invalid(stored: stored)) }
            return (model, .dienst)
        }
        guard let poolModels else { return (nil, .pool(.driveDefault)) }
        let resolved = ModelChoice.resolve(role: role, drive: drive.cliSlug, project: project, explicit: nil, settings: poolModels)
        if case .invalid(let stored) = resolved.source { return (nil, .invalid(stored: stored)) }
        return (resolved.model, .pool(resolved.source))
    }

    /// One line per role: `Bauen: Claude Code · Modell opus` (without a model only the AI).
    public static func line(role: DriveRole, drive: DriveKind, model: ModelName?) -> String {
        "\(role.label): \(drive.label)" + (model.map { " · Modell \($0.value)" } ?? "")
    }

    // MARK: Setting the AI of a role (`rb dienst ki`, the app)

    /// The word that empties `bauen`/`pruefen` in `dienst.json` (the project's AI applies then).
    public static let defaultWord = "standard"

    /// Claude Design never runs in the dienst (it needs a session someone leads in the terminal).
    public static let claudeDesignNever = "Claude Design gibt es im Relaybox-Dienst nicht – es braucht eine Sitzung, die du im Terminal führst."

    /// The AIs the dienst may build with, in the order of `DriveKind.allCases` (Copilot is locked).
    public static var buildDrives: [DriveKind] { DriveKind.allCases.filter { AIRunner.unattendedBuildProblem($0) == nil } }

    /// The AIs that may review work of `build` (another vendor; never Copilot); every one but Copilot without `build`.
    public static func reviewDrives(build: DriveKind?) -> [DriveKind] {
        DriveRules.allowedReviewDrives(developedWith: build)
    }

    /// The answer to `rb dienst ki`: „wetterstation: Der Dienst baut mit Claude Code.“, „… prüft mit …“, and for
    /// `standard` „wetterstation: Der Dienst nimmt die KI, die in rb antriebe für wetterstation gilt.“
    public static func driveSaved(project: String, role: DriveRole, drive: DriveKind?) -> String {
        guard let drive else { return "\(project): Der Dienst nimmt die KI, die in rb antriebe für \(project) gilt." }
        return "\(project): Der Dienst \(verb(role, plural: false)) mit \(drive.label)."
    }

    /// „baut“/„prüft“/„dokumentiert“ (plural: „bauen“ …).
    public static func verb(_ role: DriveRole, plural: Bool) -> String {
        switch role {
        case .bauen: plural ? "bauen" : "baut"
        case .doku: plural ? "dokumentieren" : "dokumentiert"
        default: plural ? "prüfen" : "prüft"
        }
    }

    /// The answer to `rb dienst doku an|aus` (RF-97).
    public static func documentSaved(project: String, on: Bool) -> String {
        on ? "\(project): Der Dienst schreibt nach bestandener Prüfung die Doku."
            : "\(project): Der Dienst schreibt keine Doku."
    }

    /// The answer to `rb dienst modell`: „Gespeichert: bauserver baut wetterstation mit dem Modell „opus“.“; for
    /// `standard` (nil) „… mit dem Modell, das in rb antriebe für wetterstation gilt.“ `dienste`: the allowed ones (none:
    /// „Der Dienst“; several: all, with the verb in the plural).
    public static func modelSaved(dienste: [String], role: DriveRole, project: String, model: ModelName?) -> String {
        let who: String
        switch dienste.count {
        case 0: who = "Der Dienst"
        case 1: who = dienste[0]
        default: who = dienste.dropLast().joined(separator: ", ") + " und " + (dienste.last ?? "")
        }
        let verb = verb(role, plural: dienste.count > 1)
        let what = model.map { "dem Modell „\($0.value)“" } ?? "dem Modell, das in rb antriebe für \(project) gilt"
        return "Gespeichert: \(who) \(verb) \(project) mit \(what)."
    }

    /// „Prüfen im Dienst auf ChatGPT (Codex) umgestellt – Antigravity (Gemini) darf Arbeit von Antigravity (Gemini) nicht
    /// prüfen.“ – after `setDrive(.bauen, …)` switched the reviewer of `dienst.json`.
    public static func reviewerSwitched(from old: DriveKind, to new: DriveKind, build: DriveKind) -> String {
        "Prüfen im Dienst auf \(new.label) umgestellt – \(old.label) darf Arbeit von \(build.label) nicht prüfen."
    }

    /// `Prüfen muss eine KI eines anderen Herstellers als <Bau-KI> sein.`
    public static func reviewerSameVendor(_ build: DriveKind) -> String {
        "Prüfen muss eine KI eines anderen Herstellers als \(build.label) sein."
    }
}

/// What changed when the dienst's AI of a role was set (`DienstPermission.setDrive`).
public struct DienstDriveChange: Equatable, Sendable {
    /// The AI now named (nil: emptied – the project's AI applies).
    public var drive: DriveKind?
    /// Setting the builder switched a reviewer of the same vendor in `dienst.json`: (old, new).
    public var switchedReviewer: (old: DriveKind, new: DriveKind)?

    public static func == (a: DienstDriveChange, b: DienstDriveChange) -> Bool {
        a.drive == b.drive && a.switchedReviewer?.old == b.switchedReviewer?.old && a.switchedReviewer?.new == b.switchedReviewer?.new
    }
}

public extension DienstPermission {
    /// Sets the AI the dienst uses for `role` (`bauen`, `pruefen` or `doku`) from what was typed: a short name of an AI or
    /// `standard` (empties the field – the AI that applies to the project in the dienst's pool). Checked here, the same
    /// for `rb dienst ki` and the app: Claude Design and Copilot never build; Copilot never reviews; the reviewer is of
    /// another vendor than the builder – `dienst.json › bauen`, or else `projectBuild` (the project's builder in the pool);
    /// Copilot never documents (`DriveRules.documentProblem`) – for documenting there is no vendor rule.
    /// Setting a builder whose vendor a reviewer in `dienst.json` shares switches that reviewer in the same step (like
    /// `rb antriebe setzen bauen`). Nothing changes on a failure.
    mutating func setDrive(_ role: DriveRole, to value: String, projectBuild: DriveKind?) -> Result<DienstDriveChange, DienstSentence> {
        let word = value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard DienstChoice.settableRoles.contains(role) else {
            return .failure(DienstSentence(DienstChoice.onlyTheseRoles))
        }
        if word == DienstChoice.defaultWord {
            switch role {
            case .bauen: buildDrive = nil
            case .doku: documentDrive = nil
            default: reviewDrive = nil
            }
            return .success(DienstDriveChange(drive: nil))
        }
        guard let kind = DriveKind.fromCLI(word) else {
            if DesignDrive.fromCLI(word) == .claudeDesign { return .failure(DienstSentence(DienstChoice.claudeDesignNever)) }
            let names = (DriveKind.allCases.map(\.cliSlug) + [DienstChoice.defaultWord]).joined(separator: ", ")
            return .failure(DienstSentence("Unbekannte KI „\(value)“. Erlaubt: \(names)."))
        }
        switch role {
        case .bauen:
            if let blocked = AIRunner.unattendedBuildProblem(kind) { return .failure(DienstSentence(blocked)) }
            var change = DienstDriveChange(drive: kind)
            if let reviewer = reviewDriveKind, !DriveRules.canReview(reviewer: reviewer, developedWith: kind) {
                let next = DriveRules.defaultReviewer(forDevelopedWith: kind, configured: nil)
                reviewDrive = next.cliSlug
                change.switchedReviewer = (reviewer, next)
            }
            buildDrive = kind.cliSlug
            return .success(change)
        case .doku:
            if let problem = DriveRules.documentProblem(kind) { return .failure(DienstSentence(problem)) }
            documentDrive = kind.cliSlug
            return .success(DienstDriveChange(drive: kind))
        default:
            if kind == .copilot { return .failure(DienstSentence(DriveRules.copilotCannotReview)) }
            if let build = buildDriveKind ?? projectBuild, !DriveRules.canReview(reviewer: kind, developedWith: build) {
                return .failure(DienstSentence(DienstChoice.reviewerSameVendor(build)))
            }
            reviewDrive = kind.cliSlug
            return .success(DienstDriveChange(drive: kind))
        }
    }
}
