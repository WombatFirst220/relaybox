import Foundation
import RelayboxCore

/// `rb dienst …` and `rb freigeben …` (RF-63): rb writes only the permission (`dienst.json`) and markers, and shows the
/// state – it never starts a build. The daily limit belongs to the server (`rb-dienst laeufe`, its web page).
enum DienstCommands {
    static func run(ctx: CLIContext, call: CLIArguments.DienstCall, project: ProjectEntry?) -> Int32 {
        switch call {
        case .list:
            return list(ctx: ctx)
        case .show:
            guard let project = needProject(project, form: "rb -p <Projekt> dienst zeigen") else { return 2 }
            return show(ctx: ctx, project: project)
        case .allow(let raw):
            guard let project = needProject(project, form: "rb -p <Projekt> dienst erlauben \(UI.t(raw))") else { return 2 }
            guard let name = cleanName(raw) else { return 2 }
            return change(ctx: ctx, project: project) { permission in
                permission.allow(name, by: ctx.config.machineName)
                return { UI.ok(UI.t("\(project.name): „\(name)“ darf hier bauen. Auf dem Server muss das Projekt ebenfalls "
                    + "eingetragen sein (PROJEKTE in dienst.conf).")) }
            } after: {
                hintIfSilent(ctx: ctx, dienst: name, building: false)
            }
        case .forbid(let raw):
            guard let project = needProject(project, form: "rb -p <Projekt> dienst sperren \(UI.t(raw))") else { return 2 }
            guard let name = cleanName(raw) else { return 2 }
            return change(ctx: ctx, project: project) { permission in
                guard permission.isAllowed(name) else {
                    return { UI.info(UI.t("„\(name)“ war für \(project.name) nicht erlaubt – nichts geändert.")) }
                }
                permission.forbid(name, by: ctx.config.machineName)
                return { UI.ok(UI.t("\(project.name): „\(name)“ darf hier nicht mehr bauen.")) }
            }
        case .deploy(let on, let raw):
            guard let project = needProject(project, form: "rb -p <Projekt> dienst ausliefern \(on ? "an" : "aus") \(UI.t(raw))")
            else { return 2 }
            guard let name = cleanName(raw) else { return 2 }
            return change(ctx: ctx, project: project) { permission in
                guard permission.setDeploy(on, for: name) else {
                    throw DienstSentence("„\(name)“ darf in \(project.name) nicht bauen – erst erlauben: rb dienst erlauben \(name)")
                }
                if on {
                    return {
                        UI.ok(UI.t("\(project.name): „\(name)“ liefert nach bestandener Prüfung aus."))
                        UI.info(UI.t("Nach jeder bestandenen Prüfung führt „\(name)“ seinen hinterlegten Befehl aus – ohne weitere "
                            + "Rückfrage. Der Befehl steht nur auf dem Server (PROJEKT.\(project.name).AUSLIEFERN in dienst.conf)."))
                    }
                }
                return { UI.ok(UI.t("\(project.name): „\(name)“ liefert nicht mehr aus.")) }
            }
        case .drive(let role, let value):
            guard let project = needProject(project, form: "rb -p <Projekt> dienst ki \(role.rawValue) \(UI.t(value))") else { return 2 }
            let drives = ctx.pool.drives(project: project.name)
            let projectBuild = drives.problem(.bauen) == nil ? drives.config.develop : nil
            return change(ctx: ctx, project: project) { permission in
                let result = try permission.setDrive(role, to: value, projectBuild: projectBuild).get()
                return {
                    UI.ok(UI.t(DienstChoice.driveSaved(project: project.name, role: role, drive: result.drive)))
                    if let switched = result.switchedReviewer, let build = result.drive {
                        UI.warn(UI.t(DienstChoice.reviewerSwitched(from: switched.old, to: switched.new, build: build)))
                    }
                }
            }
        case .model(let name, let role, let value, let ki):
            guard let project = ctx.namedProject(name) else { return 1 }
            return setModel(ctx: ctx, project: project, role: role, value: value, ki: ki)
        case .target(let target):
            guard let project = needProject(project, form: "rb -p <Projekt> dienst ziel \(target.rawValue)") else { return 2 }
            return change(ctx: ctx, project: project) { permission in
                permission.target = target
                return {
                    UI.ok(UI.t(target == .vorschlag ? "\(project.name): Der Dienst legt einen Vorschlag zum Übernehmen an."
                        : "\(project.name): Der Dienst lädt nur einen Zweig hoch."))
                }
            }
        case .stop(let ref):
            return itemAction(ctx: ctx, project: project, ref: ref, command: "dienst abbrechen") { _, _ in .success(.stop) }
        case .document(let on):
            guard let project = needProject(project, form: "rb -p <Projekt> dienst doku \(on ? "an" : "aus")") else { return 2 }
            return change(ctx: ctx, project: project) { permission in
                permission.documentEnabled = on
                return { UI.ok(UI.t(DienstChoice.documentSaved(project: project.name, on: on))) }
            }
        }
    }

    /// `rb freigeben <V-Nr> [--dienst <Name>]` / `rb freigeben <V-Nr> --zurueck`. The stage stays as it is.
    static func release(ctx: CLIContext, project: ProjectEntry?, call: CLIArguments.ReleaseCall) -> Int32 {
        itemAction(ctx: ctx, project: project, ref: call.ref, command: "freigeben") { item, projectName in
            if call.withdraw { return .success(.withdraw) }
            let permission: DienstPermission
            do {
                permission = try ctx.pool.dienstPermission(project: projectName)
            } catch {
                return .failure(DienstSentence(error.localizedDescription))
            }
            return DienstActions.target(permission: permission, named: call.dienst, project: projectName, tag: item.tag)
                .map { .release(dienst: $0) }
        }
    }

    // MARK: - Items

    /// Resolves `ref` (in the project, else everywhere), decides the action with `decide` and writes its note.
    private static func itemAction(ctx: CLIContext, project: ProjectEntry?, ref: String, command: String,
                                   decide: (WorkItem, String) -> Result<DienstItemAction, DienstSentence>) -> Int32 {
        let items = (project.map { ctx.pool.loadItems(project: $0.name) } ?? ctx.pool.loadAllItems()).filter { !$0.isDiscarded }
        guard let item = WorkflowCommands.resolveItem(ctx, ref, in: items, places: project.map { [$0.name] }, command: command)
        else { return 1 }
        guard let projectName = item.project else {
            UI.err("\(item.tag) liegt im Eingang – erst einem Projekt zuordnen: rb zuordnen \(item.tag) <Projekt>")
            return 1
        }
        let action: DienstItemAction
        switch decide(item, projectName) {
        case .success(let chosen): action = chosen
        case .failure(let problem):
            UI.err(UI.t(problem.sentence))
            return 1
        }
        do {
            guard let done = try ctx.pool.applyDienstAction(action, id: item.id, project: projectName,
                                                             machine: ctx.config.machineName) else {
                UI.err("\(item.tag) gibt es nicht mehr.")
                return 1
            }
            UI.ok(UI.t(DienstActions.doneText(action, tag: done.item.tag, dienst: done.dienst)))
            if let owner = ctx.projects.first(where: { $0.name == projectName }) {
                ctx.pool.syncBacklogFile(project: owner, projectsDir: ctx.config.projectsDir)
            }
            if case .release = action { hintIfSilent(ctx: ctx, dienst: done.dienst, building: true) }
            return 0
        } catch let problem as DienstSentence {
            UI.err(UI.t(problem.sentence))
            return 1
        } catch {
            UI.err("\(item.tag): \(UI.t(error.localizedDescription))")
            return 1
        }
    }

    /// After allowing or releasing: a dienst that doesn't show in the pool or is silent gets one dimmed line.
    private static func hintIfSilent(ctx: CLIContext, dienst: String, building: Bool) {
        let tail = building ? " Gebaut wird, sobald er wieder läuft." : ""
        guard let statuses = try? ctx.pool.dienstStatuses() else { return }
        if let status = statuses.first(where: { $0.name == dienst }) {
            if let notice = status.silentNotice(now: Date()) { print("  \(UI.dim(UI.t(notice + tail)))") }
        } else {
            let notice = "„\(dienst)“ hat sich im Pool noch nicht gemeldet." + (building ? " Gebaut wird, sobald er läuft." : "")
            print("  \(UI.dim(UI.t(notice)))")
        }
    }

    // MARK: - Permission

    /// Read-modify-write of `dienst.json`: `body` changes the permission and returns what to say afterwards; a
    /// `DienstSentence` it throws is a refusal (exit 1, nothing written).
    private static func change(ctx: CLIContext, project: ProjectEntry,
                               _ body: (inout DienstPermission) throws -> () -> Void, after: () -> Void = {}) -> Int32 {
        var say: () -> Void = {}
        do {
            try ctx.pool.updateDienstPermission(project: project.name) { permission in
                say = try body(&permission)
            }
        } catch let problem as DienstSentence {
            UI.err(UI.t(problem.sentence))
            return 1
        } catch {
            UI.err(UI.t("Konnte die Einstellung des Relaybox-Dienstes für \(project.name) nicht speichern: \(error.localizedDescription)"))
            return 1
        }
        say()
        after()
        return 0
    }

    /// `rb dienst modell <Projekt> bauen|pruefen|doku <Modell|standard> [--ki <KI>]`: writes `dienst.json › modelle` for the
    /// AI the dienst uses for the role in the project (or the one named with `--ki`); `standard` removes the entry (the
    /// model from `rb antriebe` applies).
    private static func setModel(ctx: CLIContext, project: ProjectEntry, role: DriveRole, value: String, ki: String?) -> Int32 {
        let permission: DienstPermission
        do {
            permission = try ctx.pool.dienstPermission(project: project.name)
        } catch {
            UI.err(UI.t(error.localizedDescription))
            return 1
        }
        let drive: DriveKind
        if let ki {
            guard let kind = DriveKind.fromCLI(ki) else {
                UI.err(UI.t(DesignDrive.fromCLI(ki) == .claudeDesign ? DienstChoice.claudeDesignNever : DriveChoice.unknownDrive(ki)))
                return 2
            }
            if role == .bauen, let blocked = AIRunner.unattendedBuildProblem(kind) { UI.err(blocked); return 2 }
            if role == .pruefen, kind == .copilot { UI.err(DriveRules.copilotCannotReview); return 2 }
            if role == .doku, let problem = DriveRules.documentProblem(kind) { UI.err(UI.t(problem)); return 2 }
            drive = kind
        } else {
            let resolved = DienstChoice.resolve(project: project.name, permission: permission,
                                                poolDrives: ctx.pool.drives(project: project.name))
            let result: Result<DriveKind, DienstSentence>
            switch role {
            case .bauen: result = resolved.build
            case .doku: result = resolved.document
            default:
                result = resolved.review.flatMap { $0.map { .success($0) } ?? .failure(DienstChoice.noDrive(.pruefen, project: project.name)) }
            }
            switch result {
            case .success(let kind): drive = kind
            case .failure(let problem):
                UI.err(UI.t(problem.sentence))
                return 1
            }
        }
        guard AIRunner.takesModel(drive) else {
            UI.err(AIRunner.modelNotTakenMessage(drive))
            return 2
        }
        let model: ModelName?
        if value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == DienstChoice.defaultWord {
            model = nil
        } else {
            guard let parsed = ModelName(value) else {
                UI.err(UI.t(ModelName.problem(value) ?? ""))
                return 2
            }
            model = parsed
        }
        var allowed: [String] = []
        let code = change(ctx: ctx, project: project) { permission in
            guard permission.setModel(model?.value, role: role, drive: drive) else {
                throw DienstSentence(ModelName.problem(value) ?? "„\(value)“ ist kein Modellname.")
            }
            allowed = permission.allowedServices
            return {}
        }
        guard code == 0 else { return code }
        UI.ok(UI.t(DienstChoice.modelSaved(dienste: allowed, role: role, project: project.name, model: model)))
        let verb = DienstChoice.verb(role, plural: false)
        let note = "Gilt, wenn der Dienst mit \(drive.label) \(verb). Ob das Modell auf dem Server laufen darf, "
            + "entscheidet dort MODELLE_ERLAUBT."
        print("  \(UI.dim(UI.t(note)))")
        return 0
    }

    // MARK: - Showing

    /// `rb dienst`: one line per dienst in the pool.
    static func list(ctx: CLIContext) -> Int32 {
        UI.header("Relaybox-Dienste", subtitle: "im Pool")
        let lines: [String]
        do {
            lines = try statusLines(ctx: ctx)
        } catch {
            UI.err(UI.t("Der Ordner der Dienste im Pool ist nicht lesbar: \(error.localizedDescription)"))
            return 1
        }
        if lines.isEmpty {
            UI.info("Kein Relaybox-Dienst im Pool gefunden.")
            print("  \(UI.dim("Einrichten auf einem Server: docs/dienst.md"))")
        } else {
            for line in lines { print("  \(UI.cyan("•")) \(UI.t(line))") }
            print()
            print("  \(UI.dim("Für ein Projekt erlauben: rb dienst erlauben <Name> · Vorhaben freigeben: rb freigeben <V-Nr>"))")
            print("  \(UI.dim("Die Tagesgrenze stellt nur der Server ein (rb-dienst laeufe oder seine Web-Seite)."))")
        }
        print("  \(UI.dim(DienstStatus.withoutPoolHint))")
        print()
        return 0
    }

    /// The lines of `rb dienst` (also under `rb status`): per dienst `DienstStatus.line`, with the V-Nr of the item it
    /// builds and how long its phase runs (from the project's run file).
    static func statusLines(ctx: CLIContext, now: Date = Date()) throws -> [String] {
        try ctx.pool.dienstStatuses().map { status in
            guard let running = status.running, ctx.projects.contains(where: { $0.name == running.project }) else {
                return status.line(now: now)
            }
            let tag = ctx.pool.loadItem(id: running.item, project: running.project)?.tag
            let since = (try? ctx.pool.dienstRuns(project: running.project))?
                .first { $0.itemID == running.item && $0.dienst == status.name }?.since
            return status.line(now: now, itemTag: tag, phaseSince: since)
        }
    }

    /// `rb dienst zeigen`: what applies to the project.
    static func show(ctx: CLIContext, project: ProjectEntry) -> Int32 {
        let name = project.name
        let permission: DienstPermission
        do {
            permission = try ctx.pool.dienstPermission(project: name)
        } catch {
            UI.err(UI.t(error.localizedDescription))
            return 1
        }
        UI.header("Relaybox-Dienst · \(UI.t(name))")
        let width = 16
        func row(_ label: String, _ value: String) { print("  \(UI.pad(label, to: width)) \(value)") }
        let allowed = permission.allowedServices
        if allowed.isEmpty {
            row("Erlaubt", UI.dim("keiner – erlauben: rb dienst erlauben <Name>"))
        } else {
            row("Erlaubt", allowed.map { d in
                UI.t(d) + UI.dim(permission.deployEnabled(for: d) ? " (liefert aus)" : " (liefert nicht aus)")
            }.joined(separator: ", "))
        }
        let statuses = (try? ctx.pool.dienstStatuses()) ?? []
        let others = statuses.map(\.name).filter { !allowed.contains($0) }
        if !others.isEmpty { row("Im Pool", UI.dim(UI.t(others.joined(separator: ", ") + " (hier nicht erlaubt)"))) }

        let models = ctx.pool.loadOrganization().models
        let resolved = DienstChoice.resolve(project: name, permission: permission, poolDrives: ctx.pool.drives(project: name))
        func driveText(_ role: DriveRole, _ result: Result<DriveKind?, DienstSentence>) -> String {
            switch result {
            case .success(let drive?):
                let model = DienstChoice.model(role: role, drive: drive, project: name, permission: permission, poolModels: models)
                var text = drive.label
                if case .invalid(let stored) = model.origin {
                    text += " · " + UI.red(UI.t("ungültiger Modellname „\(stored)“"))
                } else if AIRunner.takesModel(drive), let m = model.model {
                    text += " · Modell \(UI.t(m.value))"
                }
                let source = resolved.sources[role].map { " (\($0.text(project: name)))" } ?? ""
                return UI.t(text) + UI.dim(UI.t(source))
            case .success(nil):
                return UI.dim("eine KI eines anderen Herstellers")
            case .failure(let problem):
                return UI.red(UI.t(problem.sentence))
            }
        }
        row("Bauen", driveText(.bauen, resolved.build.map { Optional($0) }))
        var review = driveText(.pruefen, resolved.review)
        if case .success(let build) = resolved.build, case .success(let reviewer?) = resolved.review,
           !DriveRules.canReview(reviewer: reviewer, developedWith: build) {
            review += UI.dim(UI.t(" – darf \(build.label) nicht prüfen, der Dienst nimmt dann "
                + DriveRules.defaultReviewer(forDevelopedWith: build, configured: nil).label))
        }
        row("Prüfen", review)
        if permission.documentEnabled {
            row("Dokumentieren", driveText(.doku, resolved.document.map { Optional($0) }))
        } else {
            row("Dokumentieren", UI.dim("aus – der Dienst schreibt keine Doku (einschalten: rb dienst doku an)"))
        }
        row("Ergebnis", permission.target == .vorschlag ? "Vorschlag zum Übernehmen" : "Nur hochladen (Zweig)")
        print()
        let changeLine = "Ändern: rb dienst ki bauen|pruefen|doku <KI|standard> · rb dienst modell \(UI.t(name)) bauen|pruefen|doku <Modell|standard>"
        print("  \(UI.dim(changeLine))")
        print("  \(UI.dim("        rb dienst ziel vorschlag|zweig · rb dienst ausliefern an|aus <Dienst> · rb dienst doku an|aus"))")
        print("  \(UI.dim("Die Tagesgrenze stellt nur der Server ein (rb-dienst laeufe oder seine Web-Seite)."))")
        print()
        return 0
    }

    // MARK: - Helpers

    /// The project a setting is for: `-p` or the current folder's; without one the form with `-p` (exit 2).
    private static func needProject(_ project: ProjectEntry?, form: String) -> ProjectEntry? {
        if let project { return project }
        UI.err("Für welches Projekt? \(form)")
        return nil
    }

    /// A dienst's name as typed must be a clean marker name (`DienstMarker.validName` gives it back unchanged).
    private static func cleanName(_ raw: String) -> String? {
        let name = raw.trimmingCharacters(in: .whitespaces)
        if DienstMarker.validName(name) == name { return name }
        UI.err(UI.t("„\(raw)“ ist kein gültiger Name für einen Dienst (Buchstaben, Ziffern, - _ .)."))
        return nil
    }
}
