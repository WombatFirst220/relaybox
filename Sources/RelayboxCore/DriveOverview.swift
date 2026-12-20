import Foundation

/// One AI as `rb antriebe` and the start lines name it: its short name (`codex`, `claude-design`), its label and the
/// program that runs (Claude Design runs in Claude Code).
public struct DriveName: Equatable, Sendable {
    public let slug: String
    public let label: String
    public let program: DriveKind

    public init(_ kind: DriveKind) {
        slug = kind.cliSlug
        label = kind.label
        program = kind
    }

    public init(_ design: DesignDrive) {
        slug = design.cliSlug
        label = design.label
        program = design.cli
    }

    /// The AI of `role` in `config` (the result of `DriveChoice.effective`): the reviewer that runs when nothing is
    /// recorded at an item (`effectiveReview(developedWith: develop)`), the documenting AI with the builder as fallback.
    public static func of(_ role: DriveRole, in config: CLIDriveConfig) -> DriveName {
        switch role {
        case .bauen: DriveName(config.develop)
        case .planen: DriveName(config.plan)
        case .pruefen: DriveName(config.effectiveReview(developedWith: config.develop))
        case .design: DriveName(config.effectiveDesign)
        case .doku: DriveName(config.effectiveDocument)
        }
    }

    /// The label of a short name as stored (`codex`, `claude-design`); a name Relaybox doesn't know stays as written.
    public static func label(ofSlug slug: String) -> String {
        if let design = DesignDrive(rawValue: slug), design == .claudeDesign { return design.label }
        return DriveKind.displayName(slug)
    }
}

extension DriveRole {
    /// What the AI does in this role, for „… wenn dort Claude Code baut“.
    public var verb: String {
        switch self {
        case .bauen: "baut"
        case .planen: "plant"
        case .pruefen: "prüft"
        case .design: "entwirft"
        case .doku: "dokumentiert"
        }
    }

    /// The explanation of the role in `rb antriebe` when nothing deviates.
    public var explanation: String {
        switch self {
        case .bauen: "Standard-KI zum Entwickeln"
        case .planen: label
        case .pruefen: "Zweit-KI, immer anderer Hersteller als „bauen“"
        case .design: label
        case .doku: "Dokumentieren (ohne eigene Wahl: die Bau-KI)"
        }
    }
}

/// The table of `rb antriebe [-p <Projekt>]`: per role the AI and its model – for all projects, or the values that
/// apply in one project with what deviates and what would apply otherwise. Pure, so the texts are tested.
public struct DriveOverview: Equatable, Sendable {
    public struct Row: Equatable, Sendable {
        public let role: DriveRole
        /// The AI that applies; nil when `problem` stands in its place.
        public let drive: DriveName?
        /// Instead of AI and model (shown in red): an invalid entry of the project, or a documenting AI that can't be
        /// used (Copilot).
        public let problem: String?
        /// The model's text: its name, „Standard der KI“ or „ungültig – neu setzen“ (`modelInvalid`).
        public let model: String
        public let modelInvalid: Bool
        /// The last column: the role's explanation, or with a project what deviates and what would apply otherwise.
        public let note: String
        /// With a project: the AI or the model differs from all projects (the role is named in the header).
        public let deviates: Bool
    }

    public let project: String?
    public let rows: [Row]

    /// The roles whose AI or model differs in the project, in the order of the table.
    public var deviatingRoles: [DriveRole] { rows.filter(\.deviates).map(\.role) }

    /// With a project, the line above the table.
    public var header: String? {
        guard let project else { return nil }
        let name = DriveChoice.shown(project)
        let roles = deviatingRoles
        if roles.isEmpty { return "KI-Rollen in \(name) · wie in allen Projekten" }
        return "KI-Rollen in \(name) · abweichend von allen Projekten: " + roles.map(\.rawValue).joined(separator: ", ")
    }

    public static let standardModel = "Standard der KI"
    public static let invalidModel = "ungültig – neu setzen"

    /// The line in the documenting row when the AI that documents can't be used.
    public static func documentNotPossible(_ drive: DriveKind) -> String {
        "nicht möglich mit \(drive.label) – eigene KI wählen: rb antriebe setzen doku <KI>"
    }

    /// The line in place of an invalid entry of the project.
    public static func invalidEntry(_ stored: String, role: DriveRole, project: String) -> String {
        "ungültig („\(DriveChoice.shown(stored))“) – neu setzen: rb antriebe setzen \(role.rawValue) <KI> -p \(DriveChoice.shown(project))"
    }

    /// The table for `project` (nil = for all projects).
    public static func make(org: Organization, project: String?) -> DriveOverview {
        let global = DriveChoice.effective(cli: org.cli, project: nil, settings: org.drives)
        let effective = project.map { DriveChoice.effective(cli: org.cli, project: $0, settings: org.drives) } ?? global
        let rows = DriveRole.allCases.map { role in
            row(role, effective: effective, global: global, models: org.models)
        }
        return DriveOverview(project: project, rows: rows)
    }

    private static func modelText(_ resolved: (model: ModelName?, source: ModelSource)) -> (String, Bool) {
        if case .invalid = resolved.source { return (invalidModel, true) }
        return (resolved.model?.value ?? standardModel, false)
    }

    private static func row(_ role: DriveRole, effective: EffectiveDrives, global: EffectiveDrives,
                            models: ModelSettings) -> Row {
        let project = effective.project
        let source = effective.sources[role]
        if let project, case .invalid(let stored)? = source {
            return Row(role: role, drive: nil, problem: invalidEntry(stored, role: role, project: project), model: "",
                       modelInvalid: false, note: "", deviates: true)
        }
        let drive = DriveName.of(role, in: effective.config)
        let (model, modelInvalid) = modelText(ModelChoice.resolve(role: role, drive: drive.slug, project: project,
                                                                  explicit: nil, settings: models))
        var problem: String?
        if role == .doku, effective.documentProblem != nil {
            problem = documentNotPossible(drive.program)
        }
        guard let project else {
            return Row(role: role, drive: problem == nil ? drive : nil, problem: problem, model: problem == nil ? model : "",
                       modelInvalid: problem == nil && modelInvalid, note: problem == nil ? role.explanation : "",
                       deviates: false)
        }

        let globalDrive = DriveName.of(role, in: global.config)
        let globalModel = ModelChoice.resolve(role: role, drive: globalDrive.slug, project: nil, explicit: nil,
                                              settings: models).model
        let otherwise = "sonst \(globalDrive.label)" + (globalModel.map { ", Modell \($0.value)" } ?? "")
        let modelEntered = models.perProject[project]?[role]?[drive.slug] != nil
        let buildDriveEntered = role == .doku
            && effective.entries[.doku]?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == DriveSettings.buildDriveWord

        let note: String
        var deviates = true
        switch source {
        case .adjusted(let from)?:
            note = "angepasst · \(DriveName.label(ofSlug: from)) ist vom Hersteller der Bau-KI"
        case .project?:
            note = "nur hier · \(otherwise)"
        case .buildDrive? where buildDriveEntered:
            note = "nur hier · die Bau-KI des Projekts · \(otherwise)"
        case .buildDrive? where drive.slug != globalDrive.slug:
            // no entry: the documenting AI only follows the project's builder
            note = "wie Bauen in diesem Projekt · sonst \(globalDrive.label)"
        default:
            if modelEntered {
                let sameDriveGlobal = ModelChoice.resolve(role: role, drive: drive.slug, project: nil, explicit: nil,
                                                          settings: models).model
                note = "nur hier (Modell) · sonst \(sameDriveGlobal?.value ?? standardModel)"
            } else {
                note = role.explanation
                deviates = false
            }
        }
        if problem != nil {
            return Row(role: role, drive: nil, problem: problem, model: "", modelInvalid: false, note: "", deviates: deviates)
        }
        return Row(role: role, drive: drive, problem: nil, model: model, modelInvalid: modelInvalid, note: note,
                   deviates: deviates)
    }
}

/// The sentences of `rb antriebe setzen`/`modell` and of the start lines – in one place, so they are tested.
public enum DriveMessages {
    static func name(_ project: String) -> String { DriveChoice.shown(project) }

    // MARK: setting the AI of a project

    /// After `rb antriebe setzen <Rolle> <KI> -p <Projekt>`.
    public static func savedProjectDrive(role: DriveRole, project: String, drive: DriveName, global: DriveName) -> String {
        if drive.slug == global.slug {
            return "Gespeichert: In \(name(project)) läuft \(role.label) mit \(drive.label) – auch wenn du die KI für alle "
                + "Projekte später änderst."
        }
        return "Gespeichert: In \(name(project)) läuft \(role.label) mit \(drive.label) – in allen anderen Projekten weiter "
            + "mit \(global.label)."
    }

    /// After `rb antriebe setzen doku bau-ki -p <Projekt>`.
    public static func savedProjectDocumentByBuilder(project: String, builder: DriveName) -> String {
        "Gespeichert: In \(name(project)) dokumentiert die Bau-KI des Projekts (\(builder.label))."
    }

    /// After `rb antriebe setzen <Rolle> wie-alle -p <Projekt>`.
    public static func removedProjectDrive(role: DriveRole, project: String, global: DriveName) -> String {
        "Gespeichert: \(name(project)) nutzt für \(role.label) wieder die KI aller Projekte (\(global.label))."
    }

    /// Said after the builder of `project` went back to the one for all projects and the project's reviewer entry went
    /// along (`TaskPool.reviewerEntryIsSpare`).
    public static func reviewerBackToGlobal(reviewer: DriveName) -> String {
        "Prüfen läuft dort wieder wie in allen Projekten (\(reviewer.label))."
    }

    /// The reviewer was switched in the project's step of setting the builder.
    public static func reviewerSwitchedInProject(from old: DriveKind, to new: DriveKind, developer: DriveKind,
                                                 project: String) -> String {
        CLIDriveConfig.reviewerSwitchedMessage(from: old, to: new, developer: developer) + " (nur in \(name(project)))"
    }

    /// A model entered for the AI the project used before doesn't go along to the new one.
    public static func modelStaysWithItsDrive(model: String, old: DriveName, new: DriveName, newModel: ModelName?,
                                              role: DriveRole, project: String) -> String {
        let runs = newModel.map { "das Modell „\($0.value)“" } ?? "das Modell, das in \(new.label) eingestellt ist"
        return "Das Modell „\(DriveChoice.shown(model))“ gehört zu \(old.label) und gilt für \(new.label) nicht – dort läuft "
            + "\(runs). Ändern: rb antriebe modell \(role.rawValue) <Modell> -p \(name(project))"
    }

    /// After setting an AI for all projects: projects with an entry of their own for this role.
    public static func projectsKeepTheirOwn(_ projects: [String]) -> String? {
        guard let first = projects.first else { return nil }
        return "Eigene Einstellung behalten: \(projects.map(name).joined(separator: ", ")) "
            + "(ansehen: rb antriebe -p \(name(first)))."
    }

    /// After setting an AI for all projects inside a project folder.
    public static func onlyForProjectHint(role: DriveRole, value: String, project: String) -> String {
        "Nur für \(name(project)) ändern: rb antriebe setzen \(role.rawValue) \(DriveChoice.shown(value)) -p \(name(project))"
    }

    /// `rb antriebe` without `-p` inside a project folder whose AIs or models deviate.
    public static func projectDeviates(_ project: String) -> String {
        "\(name(project)) weicht ab – ansehen: rb antriebe -p \(name(project))"
    }

    /// The app's settings, after „Das gilt für alle Projekte. …“: the projects with AIs or models of their own – at most
    /// three names, then „und <n> weitere“; nil without any.
    public static func projectsDeviatingNote(_ projects: [String]) -> String? {
        guard !projects.isEmpty else { return nil }
        let shown = projects.prefix(3).map(name).joined(separator: ", ")
        let more = projects.count > 3 ? " und \(projects.count - 3) weitere" : ""
        return "Abweichend zurzeit: \(shown)\(more)."
    }

    public static let wieAlleNeedsProject = "„wie-alle“ gibt es nur mit -p <Projekt>."
    public static let switchesForAllProjects = "auto-merge und pruef-befehle gelten für alle Projekte – bitte ohne -p setzen."
    public static func unknownProject(_ raw: String) -> String { "Unbekanntes Projekt „\(DriveChoice.shown(raw))“." }
    public static func unknownRole(_ raw: String) -> String {
        "Unbekannte Rolle „\(DriveChoice.shown(raw))“. Möglich: \(DriveRole.allCases.map(\.rawValue).joined(separator: ", "))."
    }

    public static let possibleForms = "Möglich: rb antriebe [-p <Projekt>] · rb antriebe setzen <Rolle> <KI> [-p <Projekt>] · "
        + "rb antriebe modell <Rolle> <Modell> [-p <Projekt>] · rb antriebe modelle [<KI>] · "
        + "rb antriebe rechte <Rolle> <Stufe> [-p <Projekt>]"
    public static let changeDriveHint = "KI ändern: rb antriebe setzen <Rolle> <KI> [-p <Projekt>]"
    public static let changeModelHint = "Modell ändern: rb antriebe modell <Rolle> <Modell|standard> [-p <Projekt>]"

    // MARK: setting a model

    /// After `rb antriebe modell <Rolle> <Modell|standard> [-p <Projekt>]` (`model` nil = the AI's own default).
    public static func savedModel(role: DriveRole, drive: DriveName, model: ModelName?, project: String?) -> String {
        let with = model.map { "mit dem Modell „\($0.value)“" } ?? "mit dem Modell, das in \(drive.label) eingestellt ist"
        if let project { return "Gespeichert: In \(name(project)) läuft \(role.label) mit \(drive.label) \(with)." }
        return "Gespeichert: \(role.label) mit \(drive.label) läuft \(with)."
    }

    /// After `rb antriebe modell <Rolle> wie-alle -p <Projekt>` (`global` = the model for all projects, if any).
    public static func removedProjectModel(role: DriveRole, drive: DriveName, global: ModelName?, project: String) -> String {
        let model = global.map { "„\($0.value)“" } ?? "das Modell, das in \(drive.label) eingestellt ist"
        return "Gespeichert: \(name(project)) nutzt für \(role.label) wieder das Modell aller Projekte (\(model))."
    }

    public static func modelNotChecked(_ drive: DriveName) -> String {
        "Relaybox prüft nicht, ob es das Modell gibt – das sagt \(drive.label) beim Start."
    }

    /// The model was set for another AI than the one the role uses right now (`--ki`).
    public static func modelForOtherDrive(role: DriveRole, current: DriveName, chosen: DriveName, project: String?) -> String {
        if let project {
            return "In \(name(project)) läuft \(role.label) zurzeit mit \(current.label) – dieses Modell gilt erst, wenn dort "
                + "\(chosen.label) \(role.verb)."
        }
        return "\(role.label) läuft zurzeit mit \(current.label) – dieses Modell gilt erst, wenn \(chosen.label) \(role.verb)."
    }

    public static let modelUsage = "Nutzung: rb antriebe modell <bauen|planen|pruefen|design|doku> <Modell|standard|wie-alle> "
        + "[--ki <KI>] [-p <Projekt>]"

    // MARK: before and after a start

    /// The line before a start when the AI comes from the project (nil when nothing deviates): entered there, or – for
    /// the reviewer – switched because the entered or inherited one is of the vendor of the project's builder.
    public static func startDriveLine(role: DriveRole, drive: DriveName, source: DriveSource?, project: String?) -> String? {
        guard let project else { return nil }
        switch source {
        case .project?:
            return "KI: \(drive.label) (eingestellt für \(role.label) in \(name(project)))"
        case .adjusted(let from)?:
            return "KI: \(drive.label) (Prüfer in \(name(project)) umgestellt – \(DriveName.label(ofSlug: from)) ist vom "
                + "Hersteller der Bau-KI)"
        default:
            return nil
        }
    }

    /// Where a model comes from, as the lines before and after a start say it (nil: nothing was set).
    public static func modelSourceText(role: DriveRole, source: ModelSource, project: String?) -> String? {
        switch source {
        case .call: "--modell"
        case .global: "eingestellt für \(role.label)"
        case .project: "eingestellt für \(role.label)" + (project.map { " in \(name($0))" } ?? "")
        case .driveDefault, .invalid: nil
        }
    }

    /// The line before a start when a model is set (nil without one): `Modell: opus (eingestellt für Bauen)`. An empty
    /// text in the project says „Standard der KI“.
    public static func startModelLine(role: DriveRole, model: ModelName?, source: ModelSource, project: String?) -> String? {
        guard let from = modelSourceText(role: role, source: source, project: project) else { return nil }
        return "Modell: \(model?.value ?? DriveOverview.standardModel) (\(from))"
    }

    /// ` --ki <KI>` when `drive` isn't the AI `rb antriebe modell <Rolle>` writes for without it (`roleDrive`: the AI of
    /// the role – in the project when the command says `-p`, else for all projects); otherwise the model of another AI
    /// would be set and the entry of `drive` would stay as it is.
    static func kiOption(drive: DriveName, roleDrive: String?) -> String {
        guard let roleDrive, roleDrive != drive.slug else { return "" }
        return " --ki \(drive.slug)"
    }

    /// A stored model name of the wrong form – nothing starts. `project`: the broken entry is the project's.
    /// `roleDrive`: see `kiOption`.
    public static func invalidStoredModel(role: DriveRole, drive: DriveName, project: String?, roleDrive: String? = nil) -> String {
        let p = project.map { " -p \(name($0))" } ?? ""
        return "Für \(role.label) mit \(drive.label) ist ein ungültiger Modellname gespeichert. Neu setzen: rb antriebe modell "
            + "\(role.rawValue) <Modell>\(kiOption(drive: drive, roleDrive: roleDrive))\(p)  (oder: … standard)"
    }

    /// The project names an AI for `role` that can't be used – nothing starts.
    public static func invalidProjectDrive(_ drives: EffectiveDrives, role: DriveRole) -> String? {
        guard let problem = drives.problem(role), let project = drives.project else { return nil }
        return problem + " Neu setzen: rb antriebe setzen \(role.rawValue) <KI> -p \(name(project))  (oder: … wie-alle)"
    }

    /// After a start with a model that ended badly: the AI may not know the model. No second try.
    /// `roleDrive`: see `kiOption` (the role's AI in the project when the model came from there, else for all projects).
    public static func modelMayBeUnknown(drive: DriveName, model: ModelName, role: DriveRole, source: ModelSource,
                                         project: String?, roleDrive: String? = nil) -> String {
        let from = modelSourceText(role: role, source: source, project: project) ?? "--modell"
        let p: String
        if case .project = source, let project { p = " -p \(name(project))" } else { p = "" }
        return "Hinweis: \(drive.label) wurde mit dem Modell „\(model.value)“ gestartet (\(from)). Kennt \(drive.label) es nicht, "
            + "ändere es: rb antriebe modell \(role.rawValue) <Modell>\(kiOption(drive: drive, roleDrive: roleDrive))\(p)  – oder „standard“."
    }

    /// Whether a start that ended so says `modelMayBeUnknown`: a model was set, the AI ran (not 126/127) and ended with
    /// an error – a one-time answer always, an interactive session only within 5 seconds.
    public static func mayHaveRejectedModel(modelGiven: Bool, interactive: Bool, exitCode: Int32, seconds: Double) -> Bool {
        guard modelGiven, exitCode != 0, exitCode != 126, exitCode != 127 else { return false }
        return interactive ? seconds < 5 : true
    }
}
