import Foundation
import RelayboxCore

/// Which AI and which model the dienst uses for each role in a project (RF-84) – pure functions, the same rules as
/// `rb`, only with the dienst's own settings in front:
///
/// - **AI** per role: `dienst.json › bauen`/`pruefen` → the AI that applies to the project in the dienst's pool
///   (`TaskPool.drives(project:)`: `kiJeProjekt` → `cli`) → without a pool only `dienst.json`. Documenting (used from
///   RF-97 on): the project's documenting AI from the pool, else the builder of this run. The dienst's locks hold for
///   the result, wherever it comes from: Copilot never builds (its model's vendor can't be told), the reviewer is
///   always of another vendor (`ReviewRun.chooseReviewer` at review time), Copilot never documents.
/// - **Model** for the AI that applies: `dienst.json › modelle` → `modelleJeProjekt` → `modelle` of the dienst's pool →
///   the AI's own default. A broken name is never passed on and nothing starts with the default instead; a model not in
///   `MODELLE_ERLAUBT` (when that is set) doesn't run.
public enum DienstDrives {
    /// Where the AI of a role comes from.
    public enum Source: Equatable, Sendable {
        /// `dienst.json` names it („für den Dienst eingestellt“).
        case dienst
        /// The project's AI roles in the dienst's pool – entered for the project, as in all projects, or adjusted
        /// (`DriveSource`) („aus den KI-Rollen von <Projekt>“).
        case pool(DriveSource)
        /// Documenting only: the builder of this run.
        case buildDrive
    }

    /// The AIs of one project in the dienst. A role that can't be used carries the sentence for the item.
    public struct Resolved: Equatable, Sendable {
        public var build: Result<DriveKind, DienstRunProblem>
        /// The reviewer wished for; nil: none named (without a pool) – the first allowed one reviews.
        public var review: Result<DriveKind?, DienstRunProblem>
        public var document: Result<DriveKind, DienstRunProblem>
        public var sources: [DriveRole: Source]
    }

    /// The AIs of `project`: `permission` is its `dienst.json`, `poolDrives` what applies to it in the dienst's pool
    /// (`TaskPool.drives(project:)`; nil: the dienst runs without a pool).
    public static func resolve(project: String, permission: DienstPermission, poolDrives: EffectiveDrives?) -> Resolved {
        var sources: [DriveRole: Source] = [:]

        // building
        let build: Result<DriveKind, DienstRunProblem>
        if let raw = permission.buildDrive?.trimmingCharacters(in: .whitespaces), !raw.isEmpty {
            sources[.bauen] = .dienst
            build = permission.buildDriveKind.map { .success($0) } ?? .failure(invalidDrive(.bauen, project: project))
        } else if let pool = poolDrives {
            sources[.bauen] = .pool(pool.sources[.bauen] ?? .global)
            build = pool.problem(.bauen) == nil ? .success(pool.config.develop) : .failure(invalidDrive(.bauen, project: project))
        } else {
            build = .failure(noDrive(.bauen, project: project))
        }
        let checkedBuild: Result<DriveKind, DienstRunProblem> = build.flatMap { kind in
            // Copilot never builds in the dienst (Claude Design is no AI of this role at all)
            if let blocked = AIRunner.unattendedBuildProblem(kind) { return .failure(DienstRunProblem(blocked)) }
            return .success(kind)
        }

        // reviewing: only the wish – the cross review and who is ready decide at review time
        let review: Result<DriveKind?, DienstRunProblem>
        if let raw = permission.reviewDrive?.trimmingCharacters(in: .whitespaces), !raw.isEmpty {
            sources[.pruefen] = .dienst
            review = permission.reviewDriveKind.map { .success($0) } ?? .failure(invalidDrive(.pruefen, project: project))
        } else if let pool = poolDrives {
            sources[.pruefen] = .pool(pool.sources[.pruefen] ?? .global)
            review = pool.problem(.pruefen) == nil ? .success(pool.config.review) : .failure(invalidDrive(.pruefen, project: project))
        } else {
            review = .success(nil)
        }

        // documenting: the project's documenting AI, else the builder of this run
        let document: Result<DriveKind, DienstRunProblem>
        if let pool = poolDrives, pool.sources[.doku] != .buildDrive {
            sources[.doku] = .pool(pool.sources[.doku] ?? .global)
            if pool.problem(.doku) != nil {
                document = .failure(invalidDrive(.doku, project: project))
            } else if let kind = pool.config.document {
                document = DriveRules.documentProblem(kind).map { .failure(DienstRunProblem($0)) } ?? .success(kind)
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

    private static func documentByBuilder(_ build: Result<DriveKind, DienstRunProblem>) -> Result<DriveKind, DienstRunProblem> {
        build.flatMap { kind in DriveRules.documentProblem(kind).map { .failure(DienstRunProblem($0)) } ?? .success(kind) }
    }

    /// `Für <Rolle> ist in <Projekt> eine KI eingetragen, die hier nicht geht.`
    static func invalidDrive(_ role: DriveRole, project: String) -> DienstRunProblem {
        DienstRunProblem("Für \(role.label) ist in \(project) eine KI eingetragen, die hier nicht geht.")
    }

    /// Without a pool and without an entry in `dienst.json` nobody named the AI.
    static func noDrive(_ role: DriveRole, project: String) -> DienstRunProblem {
        DienstRunProblem("Für \(role.label) ist in \(project) keine KI für den Dienst eingestellt.")
    }

    /// `(für den Dienst eingestellt)` / `(aus den KI-Rollen von <Projekt>)` / `(Bau-KI dieses Laufs)` – where an AI comes
    /// from, as `rb dienst zeigen` and the web page say it.
    public static func sourceText(_ source: Source, project: String) -> String {
        switch source {
        case .dienst: "für den Dienst eingestellt"
        case .pool: "aus den KI-Rollen von \(project)"
        case .buildDrive: "Bau-KI dieses Laufs"
        }
    }

    // MARK: Models

    /// Where the model of a role comes from in the dienst.
    public enum ModelOrigin: Equatable, Sendable {
        /// `dienst.json › modelle` (`""` there: the AI's own default).
        case dienst
        /// The dienst's pool: the project's entry, the one for all projects, or none (`.driveDefault`).
        case pool(ModelSource)
        /// A stored name that is no model name – nothing starts.
        case invalid(stored: String)
    }

    /// The model for `role` when `drive` runs it in `project`: `dienst.json › modelle` → `modelleJeProjekt` → `modelle`
    /// of the dienst's pool (`poolModels`; nil without a pool) → the AI's own default (nil).
    public static func model(role: DriveRole, drive: DriveKind, project: String, permission: DienstPermission,
                             poolModels: ModelSettings?) -> (model: ModelName?, origin: ModelOrigin) {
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

    /// The model for `role` that may run here, or the sentence for the item: a broken stored name, or a model not in
    /// `MODELLE_ERLAUBT`. A model is only handed to an AI that takes one (`AIRunner.takesModel`).
    public static func checkedModel(role: DriveRole, drive: DriveKind, project: String, permission: DienstPermission,
                                    poolModels: ModelSettings?, config: DienstConfig) -> Result<ModelName?, DienstRunProblem> {
        let resolved = model(role: role, drive: drive, project: project, permission: permission, poolModels: poolModels)
        if case .invalid = resolved.origin {
            return .failure(DienstRunProblem("Für \(role.label) ist ein ungültiger Modellname eingestellt."))
        }
        let model = AIRunner.takesModel(drive) ? resolved.model : nil
        guard config.allowsModel(model) else {
            return .failure(DienstRunProblem("Das Modell „\(model?.value ?? "")“ ist auf diesem Dienst nicht erlaubt."))
        }
        return .success(model)
    }

    /// One line per role as the web page shows it: `Bauen: Claude Code · Modell opus` (without a model only the AI).
    public static func line(role: DriveRole, drive: DriveKind, model: ModelName?) -> String {
        "\(role.label): \(drive.label)" + (model.map { " · Modell \($0.value)" } ?? "")
    }
}
