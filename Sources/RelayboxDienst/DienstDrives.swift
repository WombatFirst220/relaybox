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
    /// Where the AI of a role comes from (`DienstDriveSource` in the core – `rb` and the app say it the same way).
    public typealias Source = DienstDriveSource

    /// The AIs of one project in the dienst. A role that can't be used carries the sentence for the item.
    public struct Resolved: Equatable, Sendable {
        public var build: Result<DriveKind, DienstRunProblem>
        /// The reviewer wished for; nil: none named (without a pool) – the first allowed one reviews.
        public var review: Result<DriveKind?, DienstRunProblem>
        public var document: Result<DriveKind, DienstRunProblem>
        public var sources: [DriveRole: Source]
    }

    /// The AIs of `project`: `permission` is its `dienst.json`, `poolDrives` what applies to it in the dienst's pool
    /// (`TaskPool.drives(project:)`; nil: the dienst runs without a pool). The rules live in `DienstChoice.resolve`.
    public static func resolve(project: String, permission: DienstPermission, poolDrives: EffectiveDrives?) -> Resolved {
        let core = DienstChoice.resolve(project: project, permission: permission, poolDrives: poolDrives)
        func problem(_ s: DienstSentence) -> DienstRunProblem { DienstRunProblem(s.sentence) }
        return Resolved(build: core.build.mapError(problem), review: core.review.mapError(problem),
                        document: core.document.mapError(problem), sources: core.sources)
    }

    /// What applies to `project` in the dienst's pool (`TaskPool.drives(project:)`) – nil without a pool (RF-66): then
    /// the AI roles come only from `dienst.json`.
    public static func poolDrives(_ pool: TaskPool, project: String, withoutPool: Bool) -> EffectiveDrives? {
        withoutPool ? nil : pool.drives(project: project)
    }

    /// The models of the dienst's pool (`organize.json › modelle`, `modelleJeProjekt`) – nil without a pool.
    public static func poolModels(_ pool: TaskPool, withoutPool: Bool) -> ModelSettings? {
        withoutPool ? nil : pool.loadOrganization().models
    }

    /// `Für <Rolle> ist in <Projekt> eine KI eingetragen, die hier nicht geht.`
    static func invalidDrive(_ role: DriveRole, project: String) -> DienstRunProblem {
        DienstRunProblem(DienstChoice.invalidDrive(role, project: project).sentence)
    }

    /// Without a pool and without an entry in `dienst.json` nobody named the AI.
    static func noDrive(_ role: DriveRole, project: String) -> DienstRunProblem {
        DienstRunProblem(DienstChoice.noDrive(role, project: project).sentence)
    }

    /// `(für den Dienst eingestellt)` / `(aus den KI-Rollen von <Projekt>)` / `(Bau-KI dieses Laufs)` – where an AI comes
    /// from, as `rb dienst zeigen` and the web page say it.
    public static func sourceText(_ source: Source, project: String) -> String {
        source.text(project: project)
    }

    // MARK: Models

    /// Where the model of a role comes from in the dienst (`DienstModelOrigin` in the core).
    public typealias ModelOrigin = DienstModelOrigin

    /// The model for `role` when `drive` runs it in `project` (`DienstChoice.model`).
    public static func model(role: DriveRole, drive: DriveKind, project: String, permission: DienstPermission,
                             poolModels: ModelSettings?) -> (model: ModelName?, origin: ModelOrigin) {
        DienstChoice.model(role: role, drive: drive, project: project, permission: permission, poolModels: poolModels)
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
        DienstChoice.line(role: role, drive: drive, model: model)
    }
}
