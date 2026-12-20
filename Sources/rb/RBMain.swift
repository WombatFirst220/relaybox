import Foundation
import RelayboxCore

@main
struct RBMain {
    static let version = RelayboxVersion.current

    static func main() {
        let args = Array(CommandLine.arguments.dropFirst())
        // Windows: UTF-8 and escape sequences for every command, put back at the end (POSIX: nothing to do)
        Console.prepare()
        let code = run(args: args)
        Console.restore()
        exit(code)
    }

    /// Runs the call, then – the one place for it – carries what waits in the shared backlogs (RF-23b).
    static func run(args: [String]) -> Int32 {
        let code = runCommand(args: args)
        guard code != 2, case .success(let split) = CLIArguments.splitProjectOption(args),
              CLIArguments.carriesBacklogAfterwards(split.rest),
              ProcessInfo.processInfo.environment[SharedBacklog.holdBackVariable] == nil else { return code }
        carryPendingBacklogs()
        return code
    }

    /// For every shared project with something waiting in its copy: `SharedBacklog.sync` once (time limit 20 s).
    /// Without network the command's exit code stays (what was changed is saved here) and a `!` line says so.
    static func carryPendingBacklogs() {
        guard let cfg = RelayboxConfig.load(), cfg.poolFolderExists, !PoolFile.stalled else { return }
        let pool = TaskPool(config: cfg)
        for project in pool.loadProjects() {
            let status = SharedBacklog.status(project: project.name, pool: pool)
            guard status.isShared, status.issue == nil, status.pending > 0 else { continue }
            let folder = project.localPath(projectsDir: cfg.projectsDir)
            let result = SharedBacklog.sync(project: project.name,
                                            in: SharedBacklog.copyDir(project: project.name, stateDir: pool.stateDir),
                                            branch: status.branch, pool: pool,
                                            projectFolder: GitSync.isGitProject(at: folder) ? URL(fileURLWithPath: folder) : nil)
            BacklogCommands.report(project, result)
            pool.syncBacklogFile(project: project, projectsDir: cfg.projectsDir)
        }
    }

    static func runCommand(args: [String]) -> Int32 {
        guard let split = checked(CLIArguments.splitProjectOption(args)) else { return 2 }
        let explicitProject = split.project
        let rest = split.rest
        // after `-p` is taken out: the cockpit's `:version` arrives as `rb -p <Projekt> version`
        if let first = rest.first, ["--version", "-v", "version"].contains(first.lowercased()) {
            print("relaybox \(version)")
            return 0
        }
        // called by the hooks of a running AI session: quiet, fast, never the pool (`PhoneNotice`)
        if rest.first?.lowercased() == "melden" {
            if rest.count == 2, let event = PhoneNotice.Event(rawValue: rest[1].lowercased()) { PhoneNotice.handle(event) }
            return 0
        }
        if let first = rest.first, ["hilfe", "help", "-h", "--help"].contains(first.lowercased()) {
            printHelp()
            return 0
        }
        // options are checked before anything is read: `rb sync --help` works without a pool, a typo starts nothing
        if let first = rest.first, let command = CLICommands.find(first) {
            switch CLIArguments.checkOptions(Array(rest.dropFirst()), for: command, typed: first.lowercased()) {
            case .success(.help):
                printUsage(command)
                return 0
            case .success(.proceed):
                break
            case .failure(let error):
                UI.err(error.message)
                return 2
            }
        }
        // a typo in a script must never make rb read or write the real configuration
        if let problem = RelayboxConfig.configVariableProblem ?? RelayboxPaths.stateVariableProblem {
            UI.err(problem)
            return 2
        }
        if rest.first?.lowercased() == "install" {
            return installSymlink()
        }
        if rest.first?.lowercased() == "pool" {
            return poolCommand(args: Array(rest.dropFirst()))
        }
        if ["update", "aktualisieren"].contains(rest.first?.lowercased() ?? "") {
            return updateCommand()
        }
        if ["meldungen", "notices"].contains(rest.first?.lowercased() ?? "") {
            return WorkflowCommands.noticesCommand(args: Array(rest.dropFirst()))
        }
        if ["rechner", "machine"].contains(rest.first?.lowercased() ?? "") {
            return machineCommand(args: Array(rest.dropFirst()))
        }

        guard let ctx = UI.whilePoolLoads({ CLIContext.load() }) else {
            UI.header("Willkommen bei Relaybox", subtitle: "Schnelle Ersteinrichtung")
            UI.info("Noch kein Pool-Ordner eingerichtet (\(RelayboxConfig.configURL.map { ProjectArchive.displayPath($0.path) } ?? "RELAYBOX_CONFIG")).")
            let detected = PoolMigration.detectSyncFolders()
            if !detected.isEmpty {
                UI.section("Erkannte Sync-Ordner")
                for d in detected {
                    print("  \(UI.cyan("•")) \(UI.pad(d.service, to: 16)) \(UI.dim(d.path))")
                }
            }
            print()
            if detected.isEmpty { UI.info(PoolMigration.noSyncFolderHint) }
            UI.info("Einrichten:  rb pool setzen \(PoolMigration.examplePoolPath(detected: detected))")
            #if os(macOS)
            UI.info("Oder öffne einmal Relaybox.app.")
            #endif
            print()
            return 1
        }
        // A sync folder that isn't there (not set up on this machine, drive not mounted) is no empty pool:
        // stop before anything is read or a local shadow pool is created.
        guard ctx.config.poolFolderExists else {
            UI.err("Pool-Ordner nicht gefunden: \(ctx.config.poolPath)")
            UI.errHint("Ist der Sync-Ordner auf diesem Rechner eingerichtet und verbunden? Anderen Ordner wählen: rb pool setzen <Pfad>")
            return 1
        }

        // A pool that doesn't answer or a project list that lies only online: stop here (exit 1); files that lie only
        // online elsewhere: the warning block once (stderr), then the command shows what is there. The cockpit says
        // it in its own lines and stays usable.
        let mayOpenCockpit = rest.isEmpty
            || (explicitProject == nil && rest.count == 1 && !CLICommands.words.contains(rest[0].lowercased()))
        if !mayOpenCockpit, let code = ctx.checkPool() { return code }

        // `-p` names a project explicitly: it must fit exactly one – never fall back to the current folder.
        let active: ProjectEntry?
        if let explicitProject {
            // without a readable project list no name can be found: say why instead of „nicht gefunden“
            if ctx.stalledFile != nil || ctx.listNotLocal != nil, let code = ctx.checkPool() { return code }
            if ["antriebe", "drives"].contains(rest.first?.lowercased() ?? "") {
                // `rb antriebe -p` writes into the project's settings: a name that fits none is a wrong call
                let hits = ctx.matchProjects(explicitProject)
                guard hits.count == 1 else {
                    UI.err(hits.isEmpty ? DriveMessages.unknownProject(explicitProject)
                        : "Projekt „\(UI.t(explicitProject))“ ist nicht eindeutig: \(UI.t(hits.map(\.name).joined(separator: ", "))).")
                    return 2
                }
                active = hits[0]
            } else {
                guard let named = ctx.namedProject(explicitProject) else { return 1 }
                active = named
            }
        } else {
            active = ctx.projectOfCurrentFolder()
        }

        if rest.isEmpty {
            return RelayboxTUI(ctx: ctx, initialProject: active).run()
        }

        let cmd = rest[0].lowercased()
        let sub = Array(rest.dropFirst())

        // `rb <Projekt>` jumps into the cockpit – but only for words that aren't commands (`rb sync` must sync).
        if explicitProject == nil, sub.isEmpty, !CLICommands.words.contains(cmd) {
            let hits = ctx.matchProjects(rest[0])
            if hits.count == 1 { return RelayboxTUI(ctx: ctx, initialProject: hits[0]).run() }
            if hits.count > 1 {
                UI.err("„\(rest[0])“ passt auf mehrere Projekte: \(UI.t(hits.map(\.name).joined(separator: ", "))).")
                return 2
            }
        }

        if mayOpenCockpit, let code = ctx.checkPool() { return code }  // a word that is no project: on as a command

        switch cmd {
        case "sync", "pull", "holen", "park", "sichern":
            // `active` is the -p project when one was given, otherwise the current folder's
            guard let scope = checked(CLIArguments.syncScope(sub, explicitProject: explicitProject != nil ? active?.name : nil,
                                                             folderProject: explicitProject == nil ? active?.name : nil)) else { return 2 }
            return ["park", "sichern"].contains(cmd)
                ? WorkflowCommands.park(ctx: ctx, project: scope.project, scopedByFolder: scope.scopedByFolder)
                : WorkflowCommands.sync(ctx: ctx, project: scope.project, scopedByFolder: scope.scopedByFolder)

        case "status", "st":
            return WorkflowCommands.status(ctx: ctx)

        case "projekt", "project":
            return projectCommand(ctx: ctx, args: sub, explicitProject: explicitProject != nil ? active?.name : nil)

        case "kategorie", "kategorien", "category":
            guard let call = checked(CategoryEdit.parse(CLIArguments.positionals(sub))) else { return 2 }
            return WorkflowCommands.categoryCommand(ctx: ctx, call: call)

        case "ideen", "backlog", "ls", "liste":
            let all = CLIArguments.has(anyOf: ["--alle", "-a"], in: sub)
            return WorkflowCommands.listIdeas(ctx: ctx, project: active, all: all)

        case "neu", "new", "idee", "bug":
            let isBug = cmd == "bug" || CLIArguments.has("--bug", in: sub)
            guard let parsed = checked(CLIArguments.titleAndDetails(sub)) else { return 2 }
            return WorkflowCommands.createIdea(ctx: ctx, project: active, title: parsed.title, details: parsed.details, isBug: isBug)

        case "zuordnen", "assign":
            let pos = CLIArguments.positionals(sub)
            guard pos.count >= 2 else { return usageError(cmd) }
            guard let target = ctx.namedProject(pos[1]) else { return 1 }
            return WorkflowCommands.assignInboxItem(ctx: ctx, ref: pos[0], to: target)

        case "show", "zeigen", "info":
            guard let ref = CLIArguments.positionals(sub).first else { return usageError(cmd) }
            return WorkflowCommands.showItem(ctx: ctx, project: active, ref: ref)

        case "uebergabe", "übergabe", "handover":
            let pos = CLIArguments.positionals(sub)
            guard let ref = pos.first else { return usageError(cmd) }
            let text = pos.dropFirst().joined(separator: " ")
            return WorkflowCommands.handoverCommand(ctx: ctx, project: active, ref: ref, text: text.isEmpty ? nil : text)

        case "kriterium", "kriterien":
            let pos = CLIArguments.positionals(sub)
            guard let ref = pos.first else { return usageError(cmd) }
            return WorkflowCommands.criterionCommand(ctx: ctx, project: active, ref: ref, args: Array(pos.dropFirst()))

        case "fertig", "done":
            // several at once: rb fertig V-3 V-4 V-7 – each on its own, the worst exit code counts
            let refs = CLIArguments.positionals(sub)
            guard !refs.isEmpty else { return usageError(cmd) }
            return refs.map { WorkflowCommands.markDone(ctx: ctx, project: active, ref: $0) }.max() ?? 0

        case "claude", "codex", "agy", "antigravity", "copilot", "start":
            guard let model = checked(CLIArguments.modelFlag("--modell", in: sub)) else { return 2 }
            guard let proj = requireProject(ctx: ctx, current: active) else { return 1 }
            let drive = (cmd == "start") ? nil : DriveKind.fromCLI(cmd)
            return WorkflowCommands.launchAI(ctx: ctx, project: proj, explicitDrive: drive,
                                             itemRef: firstPositional(in: sub, valueFlags: ["--modell"]), model: model,
                                             askIfOthersWork: !CLIArguments.has("--trotzdem", in: sub))

        case "weiter", "fortsetzen", "resume":
            guard let model = checked(CLIArguments.modelFlag("--modell", in: sub)) else { return 2 }
            guard let proj = requireProject(ctx: ctx, current: active) else { return 1 }
            guard let ref = firstPositional(in: sub, valueFlags: ["--modell"]) else { return usageError(cmd) }
            return WorkflowCommands.resumeAI(ctx: ctx, project: proj, ref: ref, model: model)

        case "verbrauch", "usage", "kontingent":
            return WorkflowCommands.usageCommand(ctx: ctx)

        case "vorschlagen", "propose":
            guard let mit = checked(CLIArguments.driveFlag("--mit", in: sub)),
                  let model = checked(CLIArguments.modelFlag("--modell", in: sub)) else { return 2 }
            guard let proj = requireProject(ctx: ctx, current: active) else { return 1 }
            return WorkflowCommands.proposeIdeas(ctx: ctx, project: proj, driveOverride: mit, model: model)

        case "ausarbeiten", "plan", "refine":
            guard let mit = checked(CLIArguments.driveFlag("--mit", in: sub)),
                  let model = checked(CLIArguments.modelFlag("--modell", in: sub)) else { return 2 }
            guard let proj = requireProject(ctx: ctx, current: active) else { return 1 }
            guard let ref = firstPositional(in: sub, valueFlags: ["--mit", "--modell"]) else { return usageError(cmd) }
            return WorkflowCommands.elaborateItem(ctx: ctx, project: proj, ref: ref, driveOverride: mit, model: model)

        case "pruefen", "prüfen", "review":
            guard let reviewer = checked(CLIArguments.driveFlag("--mit", in: sub)),
                  let dev = checked(CLIArguments.driveFlag("--entwickelt-mit", in: sub)),
                  let model = checked(CLIArguments.modelFlag("--modell", in: sub)) else { return 2 }
            guard let proj = requireProject(ctx: ctx, current: active) else { return 1 }
            let auto = CLIArguments.has("--auto", in: sub)
            let ref = firstPositional(in: sub, valueFlags: ["--mit", "--entwickelt-mit", "--modell"])
            return WorkflowCommands.reviewAndMerge(ctx: ctx, project: proj, itemRef: ref, autoMergeFlag: auto, reviewerOverride: reviewer,
                                                   developedWithOverride: dev, model: model)

        case "design", "entwurf":
            guard let mit = checked(CLIArguments.designFlag("--mit", in: sub)),
                  let model = checked(CLIArguments.modelFlag("--modell", in: sub)) else { return 2 }
            guard let proj = requireProject(ctx: ctx, current: active) else { return 1 }
            guard let ref = firstPositional(in: sub, valueFlags: ["--mit", "--modell"]) else { return usageError(cmd) }
            return WorkflowCommands.runDesign(ctx: ctx, project: proj, ref: ref, driveOverride: mit, model: model)

        case "bild", "asset":
            guard let mit = checked(CLIArguments.designFlag("--mit", in: sub)),
                  let model = checked(CLIArguments.modelFlag("--modell", in: sub)) else { return 2 }
            guard let proj = requireProject(ctx: ctx, current: active) else { return 1 }
            let desc = CLIArguments.positionals(sub, valueOptions: ["--mit", "--modell"]).joined(separator: " ")
            guard !desc.isEmpty else { return usageError(cmd) }
            return WorkflowCommands.runAsset(ctx: ctx, project: proj, description: desc, driveOverride: mit, model: model)

        case "release", "veroeffentlichen", "veröffentlichen":
            guard let override = checked(CLIArguments.driveFlag("--mit", in: sub)),
                  let model = checked(CLIArguments.modelFlag("--modell", in: sub)) else { return 2 }
            guard let proj = requireProject(ctx: ctx, current: active) else { return 1 }
            let ver = firstPositional(in: sub, valueFlags: ["--mit", "--modell"])
            return WorkflowCommands.releaseWithAI(ctx: ctx, project: proj, versionHint: ver, explicitDrive: override, model: model)

        case "doku":
            guard let call = checked(CLIArguments.docCall(sub)) else { return 2 }
            guard let proj = requireProject(ctx: ctx, current: active) else { return 1 }
            return DocCommands.run(ctx: ctx, call: call, project: proj)

        case "antriebe", "drives":
            // only an explicit -p aims at a project; the current folder only adds hints
            return WorkflowCommands.drivesCommand(ctx: ctx, args: sub, project: explicitProject != nil ? active : nil,
                                                  folderProject: explicitProject == nil ? active : nil)

        case "dienst":
            guard let call = checked(CLIArguments.dienstCall(sub)) else { return 2 }
            return DienstCommands.run(ctx: ctx, call: call, project: active)

        case "freigeben":
            guard let call = checked(CLIArguments.releaseCall(sub)) else { return 2 }
            return DienstCommands.release(ctx: ctx, project: active, call: call)

        case "archivieren":
            // destructive: only a project named here or with -p (the cockpit's `:archivieren`), never the current folder
            let yes = CLIArguments.has(anyOf: ["--ja", "-j", "--yes", "-y"], in: sub)
            guard let name = CLIArguments.positionals(sub).first ?? (explicitProject != nil ? active?.name : nil) else {
                return usageError(cmd)
            }
            return ArchiveCommands.archive(ctx: ctx, name: name, skipConfirmation: yes)

        case "archiv":
            return ArchiveCommands.list(ctx: ctx)

        case "reaktivieren":
            guard let query = CLIArguments.positionals(sub).first else { return usageError(cmd) }
            return ArchiveCommands.reactivate(ctx: ctx, query: query)

        default:
            // `rb <Projekt> <Befehl>` is close to `rb <Projekt>` (cockpit): name the call that was meant, change nothing
            if explicitProject == nil, !sub.isEmpty {
                let hits = ctx.matchProjects(rest[0])
                if hits.count == 1 {
                    UI.err(UI.t(CLIArguments.projectFirstHint(typed: rest, project: hits[0].name)))
                    return 2
                }
            }
            UI.err("Unbekannter Befehl „rb \(UI.t(rest[0]))“. `rb hilfe` zeigt alle Möglichkeiten.")
            return 2
        }
    }

    // MARK: - Project & Pool Management

    private static func projectCommand(ctx: CLIContext, args: [String], explicitProject: String?) -> Int32 {
        let sub = args.first?.lowercased() ?? "list"
        if sub == "backlog" {
            guard let call = checked(CLIArguments.backlogCall(Array(args.dropFirst()), explicitProject: explicitProject)) else {
                return 2
            }
            return BacklogCommands.run(ctx: ctx, call: call)
        }
        // the switches of `rb projekt backlog` mean nothing elsewhere – never ignore them without a word
        if let flag = ["--zweig", "--wiederherstellen", "--neu-verbinden"].first(where: { CLIArguments.has($0, in: args) }) {
            UI.err("\(flag) gibt es nur bei rb projekt backlog <Projekt> gemeinsam.")
            return 2
        }
        if sub == "add" || sub == "hinzufuegen" || sub == "hinzufügen" {
            let rawPath = args.count >= 2 ? RelayboxConfig.expandTilde(args[1]) : FileManager.default.currentDirectoryPath
            let url = PathRules.standardizedFileURL(URL(fileURLWithPath: rawPath))
            let name = url.lastPathComponent
            guard PoolPath.isSafeComponent(name) else {
                UI.err(PoolPath.invalidNameMessage(name))
                return 1
            }
            let remote = GitSync.remoteURL(in: url.path)
            guard GitSync.isGitProject(at: url.path) else {
                UI.err("\(url.path) ist kein Git-Projekt (kein .git-Ordner).")
                return 1
            }
            let entry = ProjectEntry(name: name, remote: remote, relativePath: ProjectEntry.portablePath(for: url.path, name: name, projectsDir: ctx.config.projectsDir))
            do {
                try ctx.pool.addProject(entry)
                ctx.pool.syncBacklogFile(project: entry, projectsDir: ctx.config.projectsDir)
                UI.ok("Projekt \(UI.bold(name)) hinzugefügt (\(url.path)).")
                BacklogCommands.offeredHint(ctx, entry)
                return 0
            } catch {
                UI.err(UI.t(error.localizedDescription))
                return 1
            }
        }
        if sub == "remove" || sub == "entfernen" {
            guard args.count >= 2 else {
                UI.err("Nutzung: rb projekt entfernen <Projekt>")
                return 2
            }
            guard let target = ctx.namedProject(args[1]) else { return 1 }
            do {
                guard try ctx.pool.removeProject(named: target.name) else {
                    UI.err("Projekt „\(UI.t(args[1]))“ nicht gefunden. `rb status` zeigt alle Projekte.")
                    return 1
                }
                UI.ok("Projekt \(UI.bold(UI.t(target.name))) aus Relaybox entfernt – auf allen Rechnern. Ordner und Backlog bleiben erhalten.")
                return 0
            } catch {
                UI.err(UI.t(error.localizedDescription))
                return 1
            }
        }
        if sub != "list" {
            UI.err("Unbekannt: „rb projekt \(UI.t(args[0]))“. Möglich: rb projekt add [Pfad] · rb projekt entfernen <Projekt> · "
                + "rb projekt backlog [Projekt]")
            return 2
        }
        return WorkflowCommands.status(ctx: ctx)
    }

    /// After `rb pool setzen`/`umziehen`: once, where the new pool folder lies – when a sync service or a network or
    /// cloud drive is recognized there.
    private static func showLocationOnce(of path: String) {
        let location = PoolFile.location(of: URL(fileURLWithPath: path))
        if let line = PoolPresenceNotice.locationLine(location) { UI.info(UI.t(line)) }
    }

    private static func poolCommand(args: [String]) -> Int32 {
        let current = RelayboxConfig.load()?.poolPath
        let sub = args.first?.lowercased() ?? ""
        // `--projekte` belongs to `setzen` only – elsewhere it would be ignored without a word
        if sub != "setzen", sub != "set", CLIArguments.has("--projekte", in: args) {
            UI.err("--projekte gibt es nur bei rb pool setzen. Nur den Projekte-Ordner ändern: rb pool projekte <Ordner>")
            return 2
        }
        let details = CLIArguments.has("--details", in: args)
        if details, !sub.isEmpty, sub != "--details" {
            UI.err("--details gibt es nur bei rb pool (ohne weiteren Befehl).")
            return 2
        }

        if sub == "setzen" || sub == "set" {
            let rest = Array(args.dropFirst())
            guard let projectsOption = checked(CLIArguments.optionValue("--projekte", in: rest, what: "der Ordner der Projekte"))
            else { return 2 }
            guard let path = CLIArguments.positionals(rest, valueOptions: ["--projekte"]).first else {
                UI.err("Nutzung: rb pool setzen <Pfad> [--projekte <Ordner>]")
                return 2
            }
            do {
                // the projects folder is checked first: when it is missing, nothing changes
                let projects = try projectsOption.map(PoolMigration.projectsFolder)
                if let marker = PoolMigration.movedMarker(in: path) {
                    guard UI.confirm(marker.reuseQuestion, defaultYes: false, onEOF: false) else {
                        UI.info("Nichts geändert.")
                        return 1
                    }
                    try PoolMigration.clearMovedMarker(in: path)
                }
                try PoolMigration.setPool(path: path, projectsDir: projects)
                UI.ok("Pool gesetzt auf: \(UI.t(RelayboxConfig.expandTilde(path)))")
                showLocationOnce(of: RelayboxConfig.expandTilde(path))
                if let projects { projectsFolderSet(projects) }
                return 0
            } catch {
                UI.err(UI.t(error.localizedDescription))
                return 1
            }
        }

        if sub == "projekte" || sub == "projects" {
            let rest = CLIArguments.positionals(Array(args.dropFirst()))
            guard let folder = rest.first else { UI.err("Nutzung: rb pool projekte <Ordner>"); return 2 }
            do {
                projectsFolderSet(try PoolMigration.setProjectsDir(folder))
                return 0
            } catch PoolMigration.ProjectsFolderError.noPool {
                UI.err("Noch kein Pool eingerichtet.")
                UI.errHint("Einrichten: rb pool setzen <Pfad> [--projekte <Ordner>]")
                return 1
            } catch {
                UI.err(UI.t(error.localizedDescription))
                return 1
            }
        }

        if sub == "umziehen" || sub == "move" {
            guard args.count >= 2 else { UI.err("Nutzung: rb pool umziehen <Zielpfad>"); return 2 }
            guard let from = current else { UI.err("Noch kein Pool eingerichtet."); return 1 }
            do {
                let rep = try PoolMigration.movePool(from: from, to: args[1])
                UI.ok("\(rep.copiedFiles) Dateien kopiert, geprüft und umgestellt → \(rep.to)")
                showLocationOnce(of: rep.to)
                UI.info("Auf anderen Rechnern einfach ausführen: rb pool setzen \"\(rep.to)\"")
                if rep.markerWritten {
                    UI.info("Der alte Ordner ist als umgezogen markiert; andere Rechner bekommen dort einen Hinweis.")
                } else {
                    UI.warn("Der alte Ordner ließ sich nicht als umgezogen markieren – bitte den anderen Rechnern Bescheid geben.")
                }
                return 0
            } catch PoolMigration.MigrationError.notAllLocal(let count, let service) {
                UI.err(UI.t(PoolPresenceNotice.moveRefused(count: count, service: service)))
                UI.errHint(UI.t(PoolPresenceNotice.howToKeepLocal(service: service)) + " Es wurde nichts geändert.")
                return 1
            } catch {
                UI.err(UI.t(error.localizedDescription))
                return 1
            }
        }

        if sub == "importieren" || sub == "import" {
            guard args.count >= 2 else { UI.err("Nutzung: rb pool importieren <alter-Pool>"); return 2 }
            guard let cfg = RelayboxConfig.load() else {
                UI.err("Erst einen (neuen, leeren) Pool setzen: rb pool setzen <Pfad>")
                return 1
            }
            if LegacyPoolImport.isLegacyPool(cfg.poolPath) {
                UI.err("Der aktuelle Pool ist selbst ein älterer Pool. Bitte zuerst einen neuen Ordner setzen: rb pool setzen <Pfad>")
                return 1
            }
            do {
                let rep = try LegacyPoolImport.run(from: args[1], into: TaskPool(poolPath: cfg.poolPath, machineName: cfg.machineName))
                UI.ok("Übernommen: \(rep.projects) Projekte, \(rep.items) Vorhaben, \(rep.features) Features, \(rep.categories) Kategorien.")
                if rep.unchanged > 0 { UI.info("\(rep.unchanged) schon vorhanden und hier nicht älter – unverändert gelassen.") }
                if !rep.skipped.isEmpty { UI.warn("\(rep.skipped.count) Einträge ohne task.md oder mit ungültigem Namen übersprungen.") }
                UI.info("Der alte Pool bleibt unverändert. Ein zweiter Lauf holt nur Neueres nach und überschreibt nichts, was hier geändert wurde.")
                return 0
            } catch LegacyPoolImport.ImportError.notAllLocal(let count, let service) {
                UI.err(UI.t(PoolPresenceNotice.importRefused(count: count, service: service)))
                UI.errHint(UI.t(PoolPresenceNotice.howToKeepLocal(service: service)) + " Es wurde nichts geändert.")
                return 1
            } catch {
                UI.err(UI.t(error.localizedDescription))
                return 1
            }
        }

        if sub == "laden" || sub == "load" {
            guard args.count == 1 else { UI.err("Nutzung: rb pool laden"); return 2 }
            return fetchPoolCommand()
        }

        UI.header("Relaybox Pool", subtitle: "Sync-Ordner für alle Macs & Linux-Rechner")
        let missing = RelayboxConfig.load().map { !$0.poolFolderExists } ?? false
        var serviceKnown = false  // the pool lies in a sync service already: no „Kein Sync-Ordner erkannt“
        print("  \(UI.pad("Aktueller Pool", to: 20)) \(current.map(UI.bold) ?? UI.dim("nicht eingerichtet"))\(missing ? " " + UI.yellow("(Ordner fehlt)") : "")")
        if let current, !missing {
            // where the pool lies (service, kind of drive) – from what can be observed, within 2 seconds
            let root = URL(fileURLWithPath: RelayboxConfig.expandTilde(current))
            let availability = UI.whilePoolLoads { () -> TaskPool.PoolAvailability in
                try? PoolFile.probe(root)  // knock first (see `CLIContext.load`)
                return TaskPool(poolPath: current).availability()
            }
            let location = PoolFile.location(of: root, availability: availability)
            serviceKnown = location.service != nil
            var lines: [String] = []
            if details {
                if location.service != nil, let line = PoolPresenceNotice.locationLine(PoolLocation(service: location.service,
                                                                                                  onDemand: location.onDemand)) {
                    lines.append(line)
                }
                if let line = PoolPresenceNotice.mountDetailLine(location) { lines.append(line) }
            } else if let line = PoolPresenceNotice.locationLine(location) {
                lines.append(line)
            }
            for line in lines { print("  \(UI.pad("", to: 20)) \(UI.dim(UI.t(line)))") }
            // what the sync service keeps only online, and how the folder stays on this machine
            if PoolFile.stalled {
                print("  \(UI.pad("Verfügbarkeit", to: 20)) \(UI.yellow(UI.t(PoolPresenceNotice.notAnswering(file: root.lastPathComponent))))")
            } else {
                let words = PoolPresenceNotice.availabilityWords(availability)
                print("  \(UI.pad("Verfügbarkeit", to: 20)) \(availability.isComplete ? UI.green(words) : UI.yellow(UI.t(words)))")
                if availability.notLocalCount > 0 {
                    let help = PoolFile.keptLocal(folder: root) == true
                        ? PoolPresenceNotice.stillLoading(availability.service)
                        : PoolPresenceNotice.howToKeepLocal(service: availability.service)
                    // the line of the sync service may carry the same instructions already
                    if !lines.contains(where: { $0.contains(help) }) { print("  \(UI.pad("", to: 20)) \(UI.dim(UI.t(help)))") }
                }
            }
        }
        if let projects = RelayboxConfig.load()?.projectsDir {
            var isDir: ObjCBool = false
            let exists = FileManager.default.fileExists(atPath: projects, isDirectory: &isDir) && isDir.boolValue
            print("  \(UI.pad("Projekte-Ordner", to: 20)) \(UI.bold(UI.t(projects)))\(exists ? "" : " " + UI.yellow("(Ordner fehlt)"))")
        }
        // data of this machine only (e.g. copies of shared backlogs) – neither in the pool nor in a project
        print("  \(UI.dim("Zustand dieses Rechners: " + UI.t(RelayboxPaths.tildePath(RelayboxPaths.stateDir.path))))")
        let detected = PoolMigration.detectSyncFolders()
        if !detected.isEmpty {
            UI.section("Erkannte Sync-Ordner", count: detected.count)
            for d in detected { print("  \(UI.cyan("•")) \(UI.pad(d.service, to: 16)) \(UI.dim(d.path))") }
        }
        print()
        let example = PoolMigration.examplePoolPath(detected: detected)
        if detected.isEmpty, !serviceKnown { print("  \(UI.dim(PoolMigration.noSyncFolderHint))") }
        print("  \(UI.dim("Umziehen:  rb pool umziehen \(example)"))")
        print("  \(UI.dim("Verbinden: rb pool setzen \(example)"))")
        #if os(Windows)
        print("  \(UI.dim("Projekte:  rb pool projekte ~\\code"))")
        #else
        print("  \(UI.dim("Projekte:  rb pool projekte ~/code"))")
        #endif
        print()
        return 0
    }

    /// `rb pool laden`: has the sync service load every pool file it keeps only online – each in a child process
    /// (`PoolFile.fetch`), so a service that stops the reader (kDrive) never stops `rb`. Only on this command.
    private static func fetchPoolCommand() -> Int32 {
        guard let cfg = RelayboxConfig.load() else {
            UI.err("Noch kein Pool eingerichtet.")
            UI.errHint("Einrichten: rb pool setzen <Pfad>")
            return 1
        }
        guard cfg.poolFolderExists else {
            UI.err("Pool-Ordner nicht gefunden: \(UI.t(cfg.poolPath))")
            return 1
        }
        let root = URL(fileURLWithPath: RelayboxConfig.expandTilde(cfg.poolPath))
        let scan = UI.whilePoolLoads { () -> (availability: TaskPool.PoolAvailability, entries: [TaskPool.NotLocalEntry]) in
            try? PoolFile.probe(root)  // knock first (see `CLIContext.load`)
            return TaskPool(poolPath: cfg.poolPath).notLocalEntries()
        }
        let notAnswering = PoolFile.stalled
        if scan.entries.isEmpty {
            if notAnswering {
                UI.errBlock(PoolPresenceNotice.fetchNotAnswering(location: PoolFile.location(of: root)), mark: "✗")
                return 1
            }
            UI.ok(PoolPresenceNotice.fetchNothing)
            return 0
        }
        let service = scan.availability.service
        // placeholders of Nextcloud/ownCloud aren't loaded from outside – the summary says so
        let loadable = scan.entries.filter { !$0.isPlaceholderFile }.count
        let loadableFolders = scan.entries.filter { !$0.isPlaceholderFile && $0.isFolder }.count
        if loadable > 0 {
            UI.info(UI.t(PoolPresenceNotice.fetchStart(count: loadable, folders: loadableFolders, service: service)))
        }
        let live = UI.isTerminal && Console.virtualTerminalEnabled  // the counting line clears itself with an escape sequence
        let report = PoolFile.fetch(scan.entries, progress: { done, total in
            guard live else { return }
            print("\r  \(UI.cyan("•")) \(PoolPresenceNotice.fetchProgress(done: done, total: total))", terminator: "")
            Console.flush()
        })
        // the counting line makes room for the summary (which says how far it got)
        if live, report.loaded + report.started > 0 { print("\r\u{1B}[2K", terminator: ""); Console.flush() }
        var failed = false
        for line in PoolPresenceNotice.fetchSummary(report, service: service) {
            switch line.kind {
            case .ok: UI.ok(UI.t(line.text))
            case .info: if failed { UI.errHint(UI.t(line.text)) } else { UI.info(UI.t(line.text)) }
            case .error: failed = true; UI.err(UI.t(line.text))
            }
        }
        if notAnswering {
            UI.errBlock(PoolPresenceNotice.stalled(file: root.lastPathComponent, location: PoolFile.location(of: root)), mark: "!")
            return 1
        }
        return failed ? 1 : 0
    }

    /// `rb update`: asks GitHub (only on this command, never by itself) whether there is a newer version and says how to
    /// get it. Loads and replaces nothing.
    private static func updateCommand() -> Int32 {
        UI.announce("GitHub")
        switch GitHubUpdater.checkViaGit(currentVersion: version) {
        case .failure(let problem):
            UI.err("GitHub war nicht erreichbar (\(UI.t(problem.reason))).")
            return 1
        case .success(nil):
            UI.ok("rb \(version) ist aktuell.")
        case .success(let newer?):
            UI.info("Neue Fassung \(UI.bold(UI.t(newer))) verfügbar (installiert: \(version)).")
            #if os(Linux)
            print("    Aktualisieren: im Relaybox-Ordner  git pull && ./scripts/install-linux.sh")
            #elseif os(Windows)
            print("    Laden: https://github.com/\(GitHubUpdater.defaultRepo)/releases/latest (Relaybox-windows-x64.zip) – oder das Installationsskript erneut ausführen.")
            #else
            print("    Laden: https://github.com/\(GitHubUpdater.defaultRepo)/releases/latest")
            #endif
        }
        return 0
    }

    /// `rb rechner [Name] [--von <alter Name>]`: shows this machine's name or gives it a new one – the parked states of
    /// the projects on this machine move along (`MachineRename`).
    private static func machineCommand(args: [String]) -> Int32 {
        guard let from = checked(CLIArguments.optionValue("--von", in: args, what: "der alte Name, z. B.: rb rechner <Name> --von <alter Name>"))
        else { return 2 }
        let typed = CLIArguments.positionals(args, valueOptions: ["--von"]).joined(separator: " ")
        // without a pool there are no projects, but the name can still be set
        let loaded = RelayboxConfig.load()
        let fileName = RelayboxConfig.loadFile()["MACHINE"].map(RelayboxConfig.sanitizedMachineName) ?? ""
        let config = loaded ?? RelayboxConfig(poolPath: "", projectsDir: "", machineName: fileName)
        if typed.isEmpty {
            guard from == nil else {
                UI.err("Nutzung: rb rechner <Name> --von <alter Name>")
                return 2
            }
            print()
            print("  Dieser Rechner heißt: \(UI.bold(UI.t(config.machineName)))")
            print("  \(UI.dim("Unter diesem Namen sichert „rb park“ deine Arbeit. Ändern: rb rechner <neuer Name>"))")
            print()
            return 0
        }
        var projects: [ProjectEntry] = []
        if let loaded, loaded.poolFolderExists {
            let pool = TaskPool(poolPath: loaded.poolPath, machineName: loaded.machineName)
            if let problem = pool.projectsProblem() {
                // without the list nobody knows which states to move: change nothing
                UI.err(UI.t(problem))
                UI.errHint("Es wurde nichts geändert.")
                return 1
            }
            projects = UI.whilePoolLoads { pool.loadProjects() }
        }
        var askedFree = false
        let old = UI.t(from.map(RelayboxConfig.sanitizedMachineName) ?? config.machineName)
        let report = MachineRename.run(config: config, projects: projects, newName: typed, oldName: from) { step in
            switch step {
            case .checking:
                guard !askedFree, UI.isTerminal else { return }
                askedFree = true
                print("  \(UI.dim("• Frage die Git-Server, ob der Name frei ist …"))")
                Console.flush()
            case .renamed(let name, let cleaned):
                if cleaned { UI.info("Als Name gilt: \(UI.bold(UI.t(name)))") }
            case .moving(let project):
                UI.announce(project)
            case .done(let p):
                printMoved(p, old: old, new: UI.t(RelayboxConfig.sanitizedMachineName(typed)))
            }
        }
        switch report.problem {
        case .emptyName?:
            UI.err("Der Name darf nicht leer sein.")
            return 2
        case .notOwnName(let current)?:
            UI.err("--von überträgt nur auf den jetzigen Namen dieses Rechners („\(UI.t(current))“): rb rechner \(UI.t(current)) --von <alter Name>")
            return 2
        case .nameTaken(let project)?:
            UI.err("Unter dem Namen „\(UI.t(report.name))“ liegen auf dem Server schon gesicherte Stände (Projekt \(UI.t(project))) – "
                + "heißt ein anderer Rechner so? Bitte einen anderen Namen wählen. Es wurde nichts geändert.")
            return 1
        case .saveFailed(let reason)?:
            UI.err("Konnte den Namen nicht speichern (\(UI.t(reason))). Es wurde nichts geändert.")
            return 1
        case nil:
            break
        }
        if report.unchanged {
            if report.nameWasCleaned { UI.info("Als Name gilt: \(UI.bold(UI.t(report.name)))") }
            UI.info(from == nil ? "Dieser Rechner heißt schon „\(UI.t(report.name))“."
                                : "Alter und neuer Name sind gleich – nichts zu übertragen.")
            return 0
        }
        let new = UI.t(report.name)
        UI.ok(from == nil ? "Dieser Rechner heißt jetzt „\(new)“." : "Von „\(old)“ auf „\(new)“ übertragen.")
        return report.hasFailures ? 1 : 0
    }

    /// One project's line after `rb rechner`.
    private static func printMoved(_ p: MachineRename.ProjectResult, old: String, new: String) {
        let name = UI.t(p.name)
        switch p.outcome {
        case .moved(0) where p.notOurs == 0:
            UI.info("\(name): nichts gesichert.")
        case .moved(let n):
            if n > 0 { UI.ok("\(name): \(n == 1 ? "1 gesicherter Stand" : "\(n) gesicherte Stände") auf den neuen Namen übertragen.") }
            if p.oldKept > 0 {
                UI.warn("\(name): \(UI.t(GitSync.oldParkedRefsKeptMessage(new: new, old: old, reason: p.oldKeptReason)))")
            }
            if p.notOurs > 0 {
                let one = p.notOurs == 1
                UI.info("\(name): \(one ? "1 gesicherter Stand stammt" : "\(p.notOurs) gesicherte Stände stammen") nicht aus diesem "
                    + "Ordner – \(one ? "bleibt" : "bleiben") unter „\(old)“ („rb sync“ holt \(one ? "ihn" : "sie") wie die eines anderen Rechners).")
            }
        case .notHere:
            UI.info("\(name): liegt nicht auf diesem Rechner – übersprungen.")
        case .failed(let reason):
            UI.warn("\(name): \(UI.t(reason)) – der Stand bleibt unter „\(old)“ liegen. Nachholen: rb rechner \(new) --von \(old)")
        }
        if p.nameUnchecked {
            UI.warn("\(name): Ob „\(new)“ dort schon ein anderer Rechner nutzt, ließ sich nicht prüfen – falls ja, "
                + "meldet „rb park“ das und überschreibt nichts.")
        }
    }

    /// After the projects folder changed: where rb now looks – and that a `RELAYBOX_PROJECTS` still wins.
    private static func projectsFolderSet(_ path: String) {
        UI.ok("Projekte-Ordner gesetzt auf: \(UI.t(path)) (hier sucht und klont rb deine Projekte)")
        if let env = ProcessInfo.processInfo.environment["RELAYBOX_PROJECTS"] {
            UI.warn("RELAYBOX_PROJECTS ist gesetzt (\(UI.t(env))) – solange gilt für rb dieser Ordner.")
        }
    }

    /// `rb install`: brings `rb` to `~/.local/bin`. macOS links to the running binary (in the app bundle, so app
    /// updates bring a new `rb` along); Linux copies it, so a later `rm -rf .build` doesn't take `rb` away. Windows puts
    /// the folder of the running `rb.exe` into the user's search path (`UserSearchPath`).
    private static func installSymlink() -> Int32 {
        // argv[0] is just "rb" when started via PATH, or the link itself when started as ~/.local/bin/rb:
        // only the real, resolved binary is a valid source.
        guard let exe = ownExecutablePath() else { UI.err("Konnte eigenen Pfad nicht ermitteln."); return 1 }
        #if os(Windows)
        let folder = UserSearchPath.programFolder(ofExecutable: exe)
        let processPath = AIRunner.environmentValue("PATH", in: ProcessInfo.processInfo.environment) ?? ""
        switch UserSearchPath.install(folder: folder, processPath: processPath) {
        case .added:
            UI.ok(UI.t(UserSearchPath.addedMessage(folder: folder)))
            return 0
        case .already:
            UI.ok(UI.t(UserSearchPath.alreadyMessage(folder: folder)))
            return 0
        case .failed(let reason):
            UI.err(UI.t(UserSearchPath.failedMessage(folder: folder, reason: reason)))
            return 1
        }
        #else
        let fm = FileManager.default
        let binDir = URL(fileURLWithPath: RelayboxPaths.home).appendingPathComponent(".local/bin")
        let target = binDir.appendingPathComponent("rb")
        #if os(Linux)
        let targetIsLink = (try? fm.destinationOfSymbolicLink(atPath: target.path)) != nil
        if !targetIsLink, fm.fileExists(atPath: target.path), target.resolvingSymlinksInPath().path == exe {
            UI.ok("Befehl `rb` ist schon eingerichtet: \(target.path)")
            warnIfNotInPath(binDir.path)
            return 0
        }
        // copy next to the target first and swap it in by renaming: a running `rb` is never overwritten,
        // and a half-written copy never sits at ~/.local/bin/rb
        let fresh = binDir.appendingPathComponent("rb.neu")
        do {
            try fm.createDirectory(at: binDir, withIntermediateDirectories: true)
            if (try? fm.attributesOfItem(atPath: fresh.path)) != nil { try fm.removeItem(at: fresh) }
            try fm.copyItem(atPath: exe, toPath: fresh.path)
            try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fresh.path)
            guard rename(fresh.path, target.path) == 0 else {
                try? fm.removeItem(at: fresh)
                UI.err("Konnte \(target.path) nicht ersetzen.")
                return 1
            }
            UI.ok("Befehl `rb` installiert: \(target.path) (Kopie von \(exe))")
            warnIfNotInPath(binDir.path)
            return 0
        } catch {
            try? fm.removeItem(at: fresh)
            UI.err(UI.t(error.localizedDescription))
            return 1
        }
        #else
        if fm.fileExists(atPath: target.path), target.resolvingSymlinksInPath().path == exe {
            UI.ok("Befehl `rb` ist schon eingerichtet: \(target.path) → \(exe)")
            warnIfNotInPath(binDir.path)
            return 0
        }
        do {
            try fm.createDirectory(at: binDir, withIntermediateDirectories: true)
            if (try? fm.attributesOfItem(atPath: target.path)) != nil { try fm.removeItem(at: target) }
            try fm.createSymbolicLink(atPath: target.path, withDestinationPath: exe)
            UI.ok("Befehl `rb` eingerichtet: \(target.path) → \(exe)")
            warnIfNotInPath(binDir.path)
            return 0
        } catch {
            UI.err(UI.t(error.localizedDescription))
            return 1
        }
        #endif
        #endif
    }

    /// After `rb install` (macOS, Linux): if the folder isn't in `$PATH`, the shell won't find `rb` there – say so and
    /// how to fix it.
    private static func warnIfNotInPath(_ dir: String) {
        let path = AIRunner.environmentValue("PATH", in: ProcessInfo.processInfo.environment) ?? ""
        guard !PathCheck.contains(dir: dir, in: path) else { return }
        UI.warn("\(ProjectArchive.displayPath(dir)) ist noch nicht im Suchpfad (PATH) – `rb` wird so nicht gefunden.")
        print("    Für dieses Terminal: export PATH=\"$HOME/.local/bin:$PATH\"")
    }

    /// The path of the running binary with all symlinks resolved.
    private static func ownExecutablePath() -> String? {
        HostInfo.executablePath()
    }

    // MARK: - Helpers

    private static func requireProject(ctx: CLIContext, current: ProjectEntry?) -> ProjectEntry? {
        if let current { return current }
        UI.err("Kein Projekt erkannt. Starte `rb` im Projektordner oder nutze `-p <Projekt>`.")
        return nil
    }

    /// The value of a parse result; on a usage error prints it (stderr) and gives `nil` – the caller returns 2.
    private static func checked<T>(_ result: Result<T, UsageError>) -> T? {
        switch result {
        case .success(let value): return value
        case .failure(let error):
            UI.err(error.message)
            return nil
        }
    }

    private static func firstPositional(in args: [String], valueFlags: Set<String>) -> String? {
        CLIArguments.positionals(args, valueOptions: valueFlags).first
    }

    /// `rb <Befehl> --help`: how to call the command and what it does (stdout).
    private static func printUsage(_ command: CLICommand) {
        for (i, line) in command.usage.enumerated() {
            print("  \(i == 0 ? "Nutzung: " : "         ")\(line)")
        }
        print("  \(command.summary)")
    }

    /// A call that lacks what the command needs: its usage on stderr, exit code 2.
    private static func usageError(_ word: String) -> Int32 {
        guard let command = CLICommands.find(word) else { return 2 }
        UI.err("Nutzung: \(command.usage.joined(separator: "  ·  "))")
        UI.errHint("Mehr dazu: rb \(word) --help")
        return 2
    }

    private static func printHelp() {
        UI.header(CLIHelp.title(version: version), subtitle: CLIHelp.subtitle)
        for line in CLIHelp.body.split(separator: "\n", omittingEmptySubsequences: false) {
            print(CLIHelp.isSectionTitle(String(line)) ? "  \(UI.bold(String(line.dropFirst(2))))" : String(line))
        }
    }
}
