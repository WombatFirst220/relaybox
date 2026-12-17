import Foundation
import RelayboxCore

/// `rb doku` (RF-92) and the documentation step after a passed review and after `rb fertig` (RF-93). The documenting
/// AI only reads and answers with text; Relaybox puts the file together and writes it (`DocRun`). `rb` never starts it
/// on its own: only on `rb doku <V-Nr>`, or after a passed review as the person set it for herself (`rb doku wann`).
enum DocCommands {
    static func run(ctx: CLIContext, call: CLIArguments.DocCall, project: ProjectEntry) -> Int32 {
        switch call {
        case .overview:
            return overview(ctx: ctx, project: project)
        case .write(let ref, let drive, let model, let fresh):
            return writeCommand(ctx: ctx, project: project, ref: ref, explicitDrive: drive, explicitModel: model, fresh: fresh)
        case .show(let ref):
            return show(ctx: ctx, project: project, ref: ref)
        case .folder(let folder):
            return setFolder(ctx: ctx, project: project, folder: folder)
        case .when(let when):
            return setWhen(ctx: ctx, project: project, when: when)
        case .refresh:
            return refreshFeatures(ctx: ctx, project: project)
        }
    }

    // MARK: - Helpers

    /// The project's folder on this machine, or nil – without a message (the overview works without it).
    static func folderHere(_ ctx: CLIContext, _ project: ProjectEntry) -> URL? {
        guard !project.isForeignPath else { return nil }
        let path = project.localPath(projectsDir: ctx.config.projectsDir)
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue else { return nil }
        return URL(fileURLWithPath: path, isDirectory: true)
    }

    /// The documentation settings of `project`, or nil after saying why they can't be read.
    static func loadSettings(_ ctx: CLIContext, _ project: ProjectEntry) -> DocSettings? {
        do {
            return try ctx.pool.loadDocSettings(project: project.name)
        } catch {
            UI.err(UI.t(error.localizedDescription))
            return nil
        }
    }

    static func dimLine(_ text: String) {
        print("  \(UI.dim(UI.t(text)))")
    }

    /// The AI and model that document, or why there is none.
    enum DriveCheck {
        case usable(drive: DriveKind, model: ModelName?, source: ModelSource)
        case unusable(String)
    }

    /// The AI that documents in `project` (`--mit` goes first, else the project's, else all projects' – always through
    /// `TaskPool.drives(project:)`) and its model (`--modell` → project → all projects → the AI's own). Unusable: an
    /// invalid entry for the project, an AI that can't be set to „only read“ (Copilot), one that isn't installed here,
    /// an invalid stored model. `short`: the plain reason (for „Doku übersprungen: …“), else with the command that
    /// mends it.
    static func checkDrive(ctx: CLIContext, project: ProjectEntry, explicitDrive: DriveKind?, explicitModel: ModelName?,
                           short: Bool = false) -> DriveCheck {
        let drives = ctx.pool.drives(project: project.name)
        if explicitDrive == nil, let problem = drives.problem(.doku) {
            return .unusable(short ? problem : (DriveMessages.invalidProjectDrive(drives, role: .doku) ?? problem))
        }
        let drive = explicitDrive ?? drives.config.effectiveDocument
        if let problem = DocRun.problem(for: drive) {
            return .unusable(short ? problem : DocOverview.blockedSentence(problem))
        }
        guard AIRunner.findBinary(drive.binaryName) != nil else {
            return .unusable(DocFailure.notInstalled(drive).sentence)
        }
        let models = ctx.pool.loadOrganization().models
        let resolved = ModelChoice.resolve(role: .doku, drive: drive.cliSlug, project: project.name, explicit: explicitModel,
                                           settings: models)
        if case .invalid = resolved.source {
            let inProject = models.perProject[project.name]?[.doku]?[drive.cliSlug] != nil
            let roleDrive = DriveName.of(.doku, in: ctx.pool.drives(project: inProject ? project.name : nil).config).slug
            return .unusable(DriveMessages.invalidStoredModel(role: .doku, drive: DriveName(drive),
                                                               project: inProject ? project.name : nil, roleDrive: roleDrive))
        }
        return .usable(drive: drive, model: resolved.model, source: resolved.source)
    }

    /// The feature `ref` names (`F-3`), when it names one.
    static func feature(_ ref: String, in features: [Feature]) -> Feature? {
        let q = ref.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard q.hasPrefix("f-") else { return nil }
        return features.first { !$0.isDiscarded && $0.tag.lowercased() == q }
    }

    // MARK: - rb doku (overview)

    static func overview(ctx: CLIContext, project: ProjectEntry) -> Int32 {
        guard let settings = loadSettings(ctx, project) else { return 1 }
        let drives = ctx.pool.drives(project: project.name)
        let words = DocOverview.driveWords(project: project.name, drives: drives, all: ctx.pool.drives(project: nil),
                                           models: ctx.pool.loadOrganization().models)
        let head = DocOverview.head(project: project.name, settings: settings, driveWords: words)
        let dir = folderHere(ctx, project)
        let rows = DocOverview.rows(items: ctx.pool.loadItems(project: project.name),
                                    features: ctx.pool.loadFeatures(project: project.name), projectDir: dir, settings: settings)
        print()
        print("  \(UI.bold(UI.t(head.title)))   \(UI.dim(UI.t(head.details)))")
        print()
        if dir == nil, !rows.isEmpty {
            dimLine("Der Projektordner fehlt auf diesem Rechner – gezeigt wird, was im Verlauf der Vorhaben steht.")
        }
        guard !rows.isEmpty else {
            UI.info(DocOverview.nothingYet)
            return 0
        }
        for row in rows {
            let columns = DocOverview.columns(row)
            let tag = UI.cyan(UI.pad(UI.t(row.tag), to: 5))
            let title = TerminalText.fit(UI.t(row.title), width: 30)
            let stateText = UI.pad(UI.t(columns.state), to: 14)
            let state: String
            switch row.state {
            case .written: state = UI.green(stateText)
            case .outdated, .notHere: state = UI.yellow(stateText)
            case .missing: state = stateText
            }
            let detail = columns.detail.isEmpty ? "" : " " + UI.dim(UI.t(columns.detail))
            print("  \(tag) \(title) \(state)\(detail)")
        }
        print()
        if DocOverview.hasOutdatedFeature(rows) { dimLine(DocOverview.refreshHint) }
        dimLine(DocOverview.writeHint)
        return 0
    }

    // MARK: - rb doku <V-Nr>

    static func writeCommand(ctx: CLIContext, project: ProjectEntry, ref: String, explicitDrive: DriveKind?,
                             explicitModel: ModelName?, fresh: Bool) -> Int32 {
        if let feature = feature(ref, in: ctx.pool.loadFeatures(project: project.name)) {
            return writeFeature(ctx: ctx, project: project, feature: feature, explicitDrive: explicitDrive,
                                explicitModel: explicitModel, fresh: fresh)
        }
        let items = ctx.pool.loadItems(project: project.name).filter { !$0.isDiscarded }
        guard let item = WorkflowCommands.resolveItem(ctx, ref, in: items, places: [project.name], command: "doku") else { return 1 }
        guard let cwd = WorkflowCommands.localFolder(ctx, project) else { return 1 }
        guard let settings = loadSettings(ctx, project) else { return 1 }
        let choice: (drive: DriveKind, model: ModelName?, source: ModelSource)
        switch checkDrive(ctx: ctx, project: project, explicitDrive: explicitDrive, explicitModel: explicitModel) {
        case .unusable(let sentence):
            UI.err(UI.t(sentence))
            return 1
        case .usable(let drive, let model, let source):
            choice = (drive, model, source)
        }
        // the note goes into the pool: when it can't be written there, don't spend a run on it
        if let problem = ctx.pool.writeProblem() {
            UI.err("\(item.tag): \(UI.t(problem))")
            return 1
        }
        if !DocOverview.isDocumentable(item),
           !UI.confirm(DocOverview.stillInWorkQuestion(tag: item.tag), defaultYes: false, onEOF: false) {
            UI.info("Keine Doku geschrieben – \(item.tag) bleibt, wie es ist.")
            return 1
        }
        return perform(ctx: ctx, project: project, item: item, projectDir: URL(fileURLWithPath: cwd, isDirectory: true),
                       settings: settings, drive: choice.drive, model: choice.model, source: choice.source, fresh: fresh,
                       afterReview: false)
    }

    /// The common way of `rb doku <V-Nr>` and of the step after a passed review: a documentation changed by hand only
    /// with `--neu` or a yes; before the project's first documentation once the question that it becomes part of the
    /// repository; then the run (`DocRun`), the note at the item and what came of it. `afterReview`: failures are
    /// warnings (the review stays passed, its exit code counts) and declining isn't one.
    @discardableResult
    static func perform(ctx: CLIContext, project: ProjectEntry, item: WorkItem, projectDir: URL, settings: DocSettings,
                        drive: DriveKind, model: ModelName?, source: ModelSource, fresh: Bool, afterReview: Bool) -> Int32 {
        func fail(_ sentence: String) {
            if afterReview { UI.warn(UI.t(sentence)) } else { UI.err(UI.t(sentence)) }
        }
        var overwrite = fresh
        if !fresh, let existing = DocPaths.existing(id: item.id, kind: .vorhaben, projectDir: projectDir, settings: settings),
           !DocPaths.isUntouched(existing) {
            let path = DocPaths.folder(.vorhaben, settings: settings) + "/" + existing.lastPathComponent
            guard UI.confirm(UI.t(DocOverview.manualEditQuestion(tag: item.tag, path: path)), defaultYes: false, onEOF: false) else {
                fail(DocFailure.manualEdits(tag: item.tag, path: path).sentence)
                return 1
            }
            overwrite = true
        }
        if !DocOverview.hasAnyDoc(projectDir: projectDir, settings: settings),
           !UI.confirm(UI.t(DocOverview.firstDocQuestion(project: project.name, folder: settings.folder)), defaultYes: true,
                       onEOF: false) {
            if afterReview {
                dimLine(DocOverview.laterLine(tag: item.tag))
            } else {
                UI.info("Keine Doku geschrieben.")
            }
            return 1
        }

        UI.info(UI.t(DocOverview.startLine(tag: item.tag, drive: drive, model: model)))
        if model != nil, !AIRunner.takesModel(drive) { dimLine(AIRunner.modelNotTakenMessage(drive)) }
        // the AI answers only at the end: say so now, even when the output goes into a pipe
        Console.flush()

        let feature = item.featureID.flatMap { id in ctx.pool.loadFeatures(project: project.name).first { $0.id == id } }
        let started = Date()
        let outcome = DocRun.run(item: item, feature: feature, project: project, projectDir: projectDir, drive: drive,
                                 model: model, settings: settings, overwriteManualEdits: overwrite)
        if case .failed(.interrupted) = outcome {
            print()
            fail(DocFailure.interrupted.sentence)
            return 130
        }
        let note = DocRun.note(for: outcome, drive: drive, model: model, machine: ctx.config.machineName)
        var noteSaved = true
        do {
            _ = try ctx.pool.update(id: item.id, project: item.project) { $0.notes.append(note) }
            ctx.pool.syncBacklogFile(project: project, projectsDir: ctx.config.projectsDir)
        } catch {
            noteSaved = false
        }
        let code: Int32
        switch outcome {
        case .written(let result, _):
            UI.ok("Doku geschrieben: \(UI.t(result.path))")
            dimLine(DocOverview.travelsWithProject)
            if let kept = result.keptOldSentence { UI.info(UI.t(kept)) }
            code = 0
        case .failed(let failure):
            fail(failure.sentence)
            if case .exit(_, let exitCode, _) = failure {
                WorkflowCommands.hintIfModelRejected(ctx: ctx, role: .doku, drive: DriveName(drive), project: project.name,
                                                     model: (model, source), interactive: false, exitCode: exitCode,
                                                     since: started)
            }
            code = 1
        }
        if !noteSaved { UI.warn("\(item.tag): Die Notiz zur Doku ließ sich nicht im Backlog speichern.") }
        if case .written = outcome, let feature {
            // the feature's documentation follows without an AI (RF-94) – with the note just saved
            let items = ctx.pool.loadItems(project: project.name)
            reportRefresh(FeatureDoc.refresh(feature: feature, items: items.isEmpty ? [item] : items, projectDir: projectDir,
                                             settings: settings, createIfMissing: true),
                          tag: feature.tag)
        }
        return code
    }

    /// The line for one refreshed (or not refreshed) feature documentation; true when it was written or stays as it is.
    @discardableResult
    static func reportRefresh(_ result: FeatureDoc.RefreshResult, tag: String) -> Bool {
        switch result {
        case .written(let written):
            UI.info(UI.t(FeatureDoc.refreshedLine(tag: tag, path: written.path)))
            if let kept = written.keptOldSentence { UI.info(UI.t(kept)) }
        case .changedByHand:
            UI.info(UI.t(FeatureDoc.changedByHandLine(tag: tag)))
        case .failed(let reason):
            UI.warn(UI.t("Feature-Doku \(tag): \(reason)"))
            return false
        case .current, .nothing:
            break
        }
        return true
    }

    // MARK: - rb doku <F-Nr> and rb doku auffrischen (RF-94)

    /// `rb doku F-3`: the documentation AI writes the overview (read only, `DocRun.runFeature`), Relaybox the file.
    /// Without a documented item of the feature: a sentence, no run. Features carry no history: no note.
    static func writeFeature(ctx: CLIContext, project: ProjectEntry, feature: Feature, explicitDrive: DriveKind?,
                             explicitModel: ModelName?, fresh: Bool) -> Int32 {
        guard let cwd = WorkflowCommands.localFolder(ctx, project) else { return 1 }
        guard let settings = loadSettings(ctx, project) else { return 1 }
        let projectDir = URL(fileURLWithPath: cwd, isDirectory: true)
        let items = ctx.pool.loadItems(project: project.name)
        let own = FeatureDoc.members(of: feature, in: items)
        guard !FeatureDoc.itemFiles(for: own, projectDir: projectDir, settings: settings).isEmpty else {
            UI.err(UI.t(DocFailure.noItemDocs(tag: feature.tag).sentence))
            return 1
        }
        let choice: (drive: DriveKind, model: ModelName?, source: ModelSource)
        switch checkDrive(ctx: ctx, project: project, explicitDrive: explicitDrive, explicitModel: explicitModel) {
        case .unusable(let sentence):
            UI.err(UI.t(sentence))
            return 1
        case .usable(let drive, let model, let source):
            choice = (drive, model, source)
        }
        var overwrite = fresh
        if !fresh, let existing = DocPaths.existing(id: feature.id, kind: .feature, projectDir: projectDir, settings: settings),
           !DocPaths.isUntouched(existing) {
            let path = DocPaths.folder(.feature, settings: settings) + "/" + existing.lastPathComponent
            guard UI.confirm(UI.t(DocOverview.manualEditQuestion(tag: feature.tag, path: path)), defaultYes: false, onEOF: false) else {
                UI.err(UI.t(DocFailure.manualEdits(tag: feature.tag, path: path).sentence))
                return 1
            }
            overwrite = true
        }
        UI.info(UI.t(DocOverview.startLine(tag: feature.tag, drive: choice.drive, model: choice.model)))
        if choice.model != nil, !AIRunner.takesModel(choice.drive) { dimLine(AIRunner.modelNotTakenMessage(choice.drive)) }
        Console.flush()
        let started = Date()
        let outcome = DocRun.runFeature(feature: feature, items: items, project: project, projectDir: projectDir,
                                        drive: choice.drive, model: choice.model, settings: settings,
                                        overwriteManualEdits: overwrite)
        switch outcome {
        case .written(let result, _):
            UI.ok("Doku geschrieben: \(UI.t(result.path))")
            dimLine(DocOverview.travelsWithProject)
            if let kept = result.keptOldSentence { UI.info(UI.t(kept)) }
            return 0
        case .failed(.interrupted):
            print()
            UI.err(DocFailure.interrupted.sentence)
            return 130
        case .failed(let failure):
            UI.err(UI.t(failure.sentence))
            if case .exit(_, let exitCode, _) = failure {
                WorkflowCommands.hintIfModelRejected(ctx: ctx, role: .doku, drive: DriveName(choice.drive), project: project.name,
                                                     model: (choice.model, choice.source), interactive: false,
                                                     exitCode: exitCode, since: started)
            }
            return 1
        }
    }

    /// `rb doku auffrischen`: every feature documentation that no longer fits its items is put together anew – without
    /// an AI, its overview part stays. One changed by hand stays as it is (a line says so).
    static func refreshFeatures(ctx: CLIContext, project: ProjectEntry) -> Int32 {
        guard let cwd = WorkflowCommands.localFolder(ctx, project) else { return 1 }
        guard let settings = loadSettings(ctx, project) else { return 1 }
        let projectDir = URL(fileURLWithPath: cwd, isDirectory: true)
        let items = ctx.pool.loadItems(project: project.name)
        let index = DocIndex.read(kind: .feature, projectDir: projectDir, settings: settings)
        let features = ctx.pool.loadFeatures(project: project.name)
            .filter { !$0.isDiscarded && index.files[$0.id] != nil }
            .sorted { ($0.number ?? .max, $0.id) < ($1.number ?? .max, $1.id) }
        var said = false
        var ok = true
        for feature in features {
            let result = FeatureDoc.refresh(feature: feature, items: items, projectDir: projectDir, settings: settings,
                                            createIfMissing: false)
            switch result {
            case .current, .nothing: continue
            default: said = true
            }
            if !reportRefresh(result, tag: feature.tag) { ok = false }
        }
        if !said { UI.ok(FeatureDoc.allCurrent) }
        return ok ? 0 : 1
    }

    // MARK: - After a passed review and after `rb fertig` (RF-93)

    /// After a passed review of `item` (note and stage are saved): as the person set it for this project
    /// (`organize.json › dokuWann`) – `fragen`: ask (Enter = yes, end of input = no), `immer`: write without asking,
    /// `nie`: only the grey line with the command. An AI that can't document here: no question, a grey line with the
    /// reason. Whatever happens, the review stays passed – a failed documentation is a warning.
    static func offerAfterReview(ctx: CLIContext, project: ProjectEntry, item: WorkItem) {
        let settings: DocSettings
        do {
            settings = try ctx.pool.loadDocSettings(project: project.name)
        } catch {
            dimLine(DocOverview.skippedLine(reason: error.localizedDescription, tag: item.tag))
            return
        }
        if settings.when == .nie {
            dimLine(DocOverview.laterLine(tag: item.tag))
            return
        }
        guard let dir = folderHere(ctx, project) else {
            dimLine(DocOverview.skippedLine(reason: DocFailure.noProject.sentence, tag: item.tag))
            return
        }
        let choice: (drive: DriveKind, model: ModelName?, source: ModelSource)
        switch checkDrive(ctx: ctx, project: project, explicitDrive: nil, explicitModel: nil, short: true) {
        case .unusable(let reason):
            dimLine(DocOverview.skippedLine(reason: reason, tag: item.tag))
            return
        case .usable(let drive, let model, let source):
            choice = (drive, model, source)
        }
        if let problem = ctx.pool.writeProblem() {
            dimLine(DocOverview.skippedLine(reason: problem, tag: item.tag))
            return
        }
        if settings.when == .fragen,
           !UI.confirm(UI.t(DocOverview.afterReviewQuestion(tag: item.tag, drive: choice.drive, model: choice.model)),
                       defaultYes: true, onEOF: false) {
            dimLine(DocOverview.laterLine(tag: item.tag))
            return
        }
        perform(ctx: ctx, project: project, item: item, projectDir: dir, settings: settings, drive: choice.drive,
                model: choice.model, source: choice.source, fresh: false, afterReview: true)
    }

    /// The state of `item`'s documentation and its line for `rb show` and the cockpit's details (RF-95); nil without
    /// a project, when the project's documentation settings can't be read, or when there is nothing to say.
    static func stateLine(ctx: CLIContext, item: WorkItem) -> (DocItemState, String)? {
        guard let name = item.project, let project = ctx.projects.first(where: { $0.name == name }),
              let settings = try? ctx.pool.loadDocSettings(project: name) else { return nil }
        let state = DocOverview.state(of: item, projectDir: folderHere(ctx, project), settings: settings)
        return state.line(tag: item.tag, documentable: DocOverview.isDocumentable(item)).map { (state, $0) }
    }

    /// After `rb fertig`: no AI – only, when the documentation is missing or older than the last state and the person
    /// didn't set `nie`, the grey line with the command.
    static func hintAfterDone(ctx: CLIContext, item: WorkItem) {
        guard let name = item.project, let project = ctx.projects.first(where: { $0.name == name }),
              let settings = try? ctx.pool.loadDocSettings(project: name), settings.when != .nie else { return }
        let state = DocOverview.state(of: item, projectDir: folderHere(ctx, project), settings: settings)
        if let line = DocOverview.doneHint(state: state, tag: item.tag) { dimLine(line) }
    }

    // MARK: - rb doku zeigen | ordner | wann

    static func show(ctx: CLIContext, project: ProjectEntry, ref: String) -> Int32 {
        let id: String
        let tag: String
        let kind: DocKind
        if let feature = feature(ref, in: ctx.pool.loadFeatures(project: project.name)) {
            (id, tag, kind) = (feature.id, feature.tag, .feature)
        } else {
            let items = ctx.pool.loadItems(project: project.name).filter { !$0.isDiscarded }
            guard let item = WorkflowCommands.resolveItem(ctx, ref, in: items, places: [project.name], command: "doku zeigen")
            else { return 1 }
            (id, tag, kind) = (item.id, item.tag, .vorhaben)
        }
        guard let cwd = WorkflowCommands.localFolder(ctx, project) else { return 1 }
        guard let settings = loadSettings(ctx, project) else { return 1 }
        guard let file = DocPaths.existing(id: id, kind: kind, projectDir: URL(fileURLWithPath: cwd, isDirectory: true),
                                           settings: settings) else {
            UI.err(UI.t(DocOverview.noDocYet(tag: tag)))
            return 1
        }
        guard let data = try? Data(contentsOf: file) else {
            UI.err(UI.t("Die Doku zu \(tag) lässt sich nicht lesen (\(DocPaths.folder(kind, settings: settings))/\(file.lastPathComponent))."))
            return 1
        }
        // without the first line (Relaybox's mark)
        let text = DocPaths.unixLineEnds(String(decoding: data, as: UTF8.self))
        let body = text.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false).dropFirst().first.map(String.init) ?? ""
        print(UI.tb(body.hasSuffix("\n") ? String(body.dropLast()) : body))
        return 0
    }

    static func setFolder(ctx: CLIContext, project: ProjectEntry, folder: String) -> Int32 {
        let before = try? ctx.pool.loadDocSettings(project: project.name)
        do {
            try ctx.pool.saveDocFolder(folder, project: project.name)
        } catch {
            UI.err(UI.t(error.localizedDescription))
            return 1
        }
        let now = DocPaths.normalizedFolder(folder)
        UI.ok(UI.t(DocOverview.savedFolder(project: project.name, folder: now)))
        if SharedBacklog.status(project: project.name, pool: ctx.pool).isShared { UI.info(DocOverview.forEveryone) }
        if let before, before.folder != now, let dir = folderHere(ctx, project),
           DocOverview.hasAnyDoc(projectDir: dir, settings: before) {
            UI.info(UI.t(DocOverview.oldFolderKept(before.folder)))
        }
        return 0
    }

    static func setWhen(ctx: CLIContext, project: ProjectEntry, when: DocSettings.When) -> Int32 {
        do {
            try ctx.pool.setDocWhen(when, project: project.name)
        } catch {
            UI.err(UI.t(error.localizedDescription))
            return 1
        }
        UI.ok(DocOverview.savedWhen(when))
        if SharedBacklog.status(project: project.name, pool: ctx.pool).isShared { UI.info(DocOverview.onlyForYou) }
        return 0
    }
}
