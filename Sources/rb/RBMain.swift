import Foundation
import RelayboxCore

@main
struct RBMain {
    static let version = "1.0.0"

    static func main() {
        let args = Array(CommandLine.arguments.dropFirst())
        let code = run(args: args)
        exit(code)
    }

    /// Every command word the switch in `run` understands; such a word is never taken as a project name.
    static let commands: Set<String> = [
        "sync", "pull", "holen", "park", "sichern", "status", "st", "projekt", "project",
        "ideen", "backlog", "ls", "liste", "neu", "new", "idee", "bug", "show", "zeigen", "info", "fertig", "done", "zuordnen", "assign",
        "claude", "codex", "agy", "antigravity", "copilot", "start", "vorschlagen", "propose",
        "ausarbeiten", "plan", "refine", "pruefen", "prüfen", "review", "design", "entwurf", "bild", "asset",
        "release", "veroeffentlichen", "veröffentlichen", "antriebe", "drives",
        "archivieren", "archiv", "reaktivieren"
    ]

    static func run(args: [String]) -> Int32 {
        if let first = args.first, ["hilfe", "help", "-h", "--help"].contains(first.lowercased()) {
            printHelp()
            return 0
        }
        if let first = args.first, ["--version", "-v", "version"].contains(first.lowercased()) {
            print("relaybox \(version)")
            return 0
        }
        // a typo in a script must never make rb read or write the real configuration
        if let problem = RelayboxConfig.configVariableProblem {
            UI.err(problem)
            return 2
        }
        if args.first == "install" {
            return installSymlink()
        }
        if args.first == "pool" {
            return poolCommand(args: Array(args.dropFirst()))
        }

        guard let ctx = CLIContext.load() else {
            UI.header("Willkommen bei Relaybox", subtitle: "Schnelle Ersteinrichtung")
            UI.info("Noch kein Pool-Ordner eingerichtet (\(ProjectArchive.displayPath(RelayboxConfig.configURL.path))).")
            let detected = PoolMigration.detectSyncFolders()
            if !detected.isEmpty {
                UI.section("Erkannte Sync-Ordner")
                for d in detected {
                    print("  \(UI.cyan("•")) \(UI.pad(d.service, to: 16)) \(UI.dim(d.path))")
                }
            }
            print()
            UI.info("Einrichten:  rb pool setzen ~/kDrive/Relaybox-Pool")
            UI.info("Oder öffne einmal Relaybox.app.")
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

        var explicitProject: String?
        var rest: [String] = []
        var i = 0
        while i < args.count {
            if args[i] == "--projekt" || args[i] == "-p" {
                guard i + 1 < args.count else {
                    UI.err(CLIArguments.missingProjectName(after: args[i]).message)
                    return 2
                }
                explicitProject = args[i + 1]
                i += 2
            } else {
                rest.append(args[i])
                i += 1
            }
        }

        // `-p` names a project explicitly: it must fit exactly one – never fall back to the current folder.
        let active: ProjectEntry?
        if let explicitProject {
            guard let named = ctx.namedProject(explicitProject) else { return 1 }
            active = named
        } else {
            active = ctx.projectOfCurrentFolder()
        }

        if rest.isEmpty {
            return RelayboxTUI(ctx: ctx, initialProject: active).run()
        }

        let cmd = rest[0].lowercased()
        let sub = Array(rest.dropFirst())

        // `rb <Projekt>` jumps into the cockpit – but only for words that aren't commands (`rb sync` must sync).
        if explicitProject == nil, sub.isEmpty, !commands.contains(cmd) {
            let hits = ctx.matchProjects(rest[0])
            if hits.count == 1 { return RelayboxTUI(ctx: ctx, initialProject: hits[0]).run() }
            if hits.count > 1 {
                UI.err("„\(rest[0])“ passt auf mehrere Projekte: \(UI.t(hits.map(\.name).joined(separator: ", "))).")
                return 2
            }
        }

        switch cmd {
        case "sync", "pull", "holen":
            return WorkflowCommands.sync(ctx: ctx, project: sub.first ?? active?.name)

        case "park", "sichern":
            return WorkflowCommands.park(ctx: ctx, project: sub.first ?? active?.name)

        case "status", "st":
            return WorkflowCommands.status(ctx: ctx)

        case "projekt", "project":
            return projectCommand(ctx: ctx, args: sub)

        case "ideen", "backlog", "ls", "liste":
            let all = sub.contains("--alle") || sub.contains("-a")
            return WorkflowCommands.listIdeas(ctx: ctx, project: active, all: all)

        case "neu", "new", "idee", "bug":
            let isBug = cmd == "bug" || sub.contains("--bug")
            guard let parsed = checked(CLIArguments.titleAndDetails(sub.filter { $0 != "--bug" })) else { return 2 }
            return WorkflowCommands.createIdea(ctx: ctx, project: active, title: parsed.title, details: parsed.details, isBug: isBug)

        case "zuordnen", "assign":
            let pos = sub.filter { !$0.hasPrefix("-") }
            guard pos.count >= 2 else { UI.err("Nutzung: rb zuordnen <V-Nr> <Projekt>  (Idee aus dem Eingang einem Projekt geben)"); return 2 }
            guard let target = ctx.namedProject(pos[1]) else { return 1 }
            return WorkflowCommands.assignInboxItem(ctx: ctx, ref: pos[0], to: target)

        case "show", "zeigen", "info":
            guard let ref = sub.first else { UI.err("Nutzung: rb show <V-Nr>"); return 2 }
            return WorkflowCommands.showItem(ctx: ctx, project: active, ref: ref)

        case "fertig", "done":
            guard let ref = sub.first else { UI.err("Nutzung: rb fertig <V-Nr>"); return 2 }
            return WorkflowCommands.markDone(ctx: ctx, project: active, ref: ref)

        case "claude", "codex", "agy", "antigravity", "copilot", "start":
            guard let proj = requireProject(ctx: ctx, current: active) else { return 1 }
            let drive = (cmd == "start") ? nil : DriveKind.fromCLI(cmd)
            return WorkflowCommands.launchAI(ctx: ctx, project: proj, explicitDrive: drive, itemRef: sub.first)

        case "vorschlagen", "propose":
            guard let mit = checked(CLIArguments.driveFlag("--mit", in: sub)) else { return 2 }
            guard let proj = requireProject(ctx: ctx, current: active) else { return 1 }
            return WorkflowCommands.proposeIdeas(ctx: ctx, project: proj, driveOverride: mit)

        case "ausarbeiten", "plan", "refine":
            guard let mit = checked(CLIArguments.driveFlag("--mit", in: sub)) else { return 2 }
            guard let proj = requireProject(ctx: ctx, current: active) else { return 1 }
            guard let ref = firstPositional(in: sub, valueFlags: ["--mit"]) else { UI.err("Nutzung: rb ausarbeiten <V-Nr>"); return 2 }
            return WorkflowCommands.elaborateItem(ctx: ctx, project: proj, ref: ref, driveOverride: mit)

        case "pruefen", "prüfen", "review":
            guard let reviewer = checked(CLIArguments.driveFlag("--mit", in: sub)),
                  let dev = checked(CLIArguments.driveFlag("--entwickelt-mit", in: sub)) else { return 2 }
            guard let proj = requireProject(ctx: ctx, current: active) else { return 1 }
            let auto = sub.contains("--auto")
            let ref = firstPositional(in: sub, valueFlags: ["--mit", "--entwickelt-mit"])
            return WorkflowCommands.reviewAndMerge(ctx: ctx, project: proj, itemRef: ref, autoMergeFlag: auto, reviewerOverride: reviewer, developedWithOverride: dev)

        case "design", "entwurf":
            guard let mit = checked(CLIArguments.driveFlag("--mit", in: sub)) else { return 2 }
            guard let proj = requireProject(ctx: ctx, current: active) else { return 1 }
            guard let ref = firstPositional(in: sub, valueFlags: ["--mit"]) else { UI.err("Nutzung: rb design <V-Nr> [--mit codex|agy]"); return 2 }
            return WorkflowCommands.runDesign(ctx: ctx, project: proj, ref: ref, driveOverride: mit)

        case "bild", "asset":
            guard let mit = checked(CLIArguments.driveFlag("--mit", in: sub)) else { return 2 }
            guard let proj = requireProject(ctx: ctx, current: active) else { return 1 }
            let desc = stripFlags(sub, valueFlags: ["--mit"]).joined(separator: " ")
            guard !desc.isEmpty else { UI.err("Nutzung: rb bild \"Beschreibung\" [--mit codex|agy]"); return 2 }
            return WorkflowCommands.runAsset(ctx: ctx, project: proj, description: desc, driveOverride: mit)

        case "release", "veroeffentlichen", "veröffentlichen":
            guard let override = checked(CLIArguments.driveFlag("--mit", in: sub)) else { return 2 }
            guard let proj = requireProject(ctx: ctx, current: active) else { return 1 }
            let ver = firstPositional(in: sub, valueFlags: ["--mit"])
            return WorkflowCommands.releaseWithAI(ctx: ctx, project: proj, versionHint: ver, explicitDrive: override)

        case "antriebe", "drives":
            return WorkflowCommands.drivesCommand(ctx: ctx, args: sub)

        case "archivieren":
            // destructive: only a project named here or with -p (the cockpit's `:archivieren`), never the current folder
            let yes = sub.contains { ["--ja", "-j", "--yes", "-y"].contains($0) }
            guard let name = sub.first(where: { !$0.hasPrefix("-") }) ?? (explicitProject != nil ? active?.name : nil) else {
                UI.err("Nutzung: rb archivieren <Projekt> [--ja]")
                return 2
            }
            return ArchiveCommands.archive(ctx: ctx, name: name, skipConfirmation: yes)

        case "archiv":
            return ArchiveCommands.list(ctx: ctx)

        case "reaktivieren":
            guard let query = sub.first(where: { !$0.hasPrefix("-") }) else {
                UI.err("Nutzung: rb reaktivieren <Name|owner/repo>  (rb archiv zeigt alle archivierten Repos)")
                return 2
            }
            return ArchiveCommands.reactivate(ctx: ctx, query: query)

        default:
            UI.err("Unbekannter Befehl „rb \(cmd)“. `rb hilfe` zeigt alle Möglichkeiten.")
            return 2
        }
    }

    // MARK: - Project & Pool Management

    private static func projectCommand(ctx: CLIContext, args: [String]) -> Int32 {
        let sub = args.first?.lowercased() ?? "list"
        if sub == "add" || sub == "hinzufuegen" || sub == "hinzufügen" {
            let rawPath = args.count >= 2 ? RelayboxConfig.expandTilde(args[1]) : FileManager.default.currentDirectoryPath
            let url = URL(fileURLWithPath: rawPath).standardizedFileURL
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
            UI.err("Unbekannt: „rb projekt \(UI.t(args[0]))“. Möglich: rb projekt add [Pfad] · rb projekt entfernen <Projekt>")
            return 2
        }
        return WorkflowCommands.status(ctx: ctx)
    }

    private static func poolCommand(args: [String]) -> Int32 {
        let current = RelayboxConfig.load()?.poolPath
        let sub = args.first?.lowercased() ?? ""

        if sub == "setzen" || sub == "set" {
            guard args.count >= 2 else { UI.err("Nutzung: rb pool setzen <Pfad>"); return 2 }
            do {
                if let marker = PoolMigration.movedMarker(in: args[1]) {
                    guard UI.confirm(marker.reuseQuestion, defaultYes: false, onEOF: false) else {
                        UI.info("Nichts geändert.")
                        return 1
                    }
                    try PoolMigration.clearMovedMarker(in: args[1])
                }
                try PoolMigration.setPool(path: args[1])
                UI.ok("Pool gesetzt auf: \(RelayboxConfig.expandTilde(args[1]))")
                return 0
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
                UI.info("Auf anderen Rechnern einfach ausführen: rb pool setzen \"\(rep.to)\"")
                if rep.markerWritten {
                    UI.info("Der alte Ordner ist als umgezogen markiert; andere Rechner bekommen dort einen Hinweis.")
                } else {
                    UI.warn("Der alte Ordner ließ sich nicht als umgezogen markieren – bitte den anderen Rechnern Bescheid geben.")
                }
                return 0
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
            } catch {
                UI.err(UI.t(error.localizedDescription))
                return 1
            }
        }

        UI.header("Relaybox Pool", subtitle: "Sync-Ordner für alle Macs & Linux-Rechner")
        let missing = RelayboxConfig.load().map { !$0.poolFolderExists } ?? false
        print("  \(UI.pad("Aktueller Pool", to: 20)) \(current.map(UI.bold) ?? UI.dim("nicht eingerichtet"))\(missing ? " " + UI.yellow("(Ordner fehlt)") : "")")
        let detected = PoolMigration.detectSyncFolders()
        if !detected.isEmpty {
            UI.section("Erkannte Sync-Ordner", count: detected.count)
            for d in detected { print("  \(UI.cyan("•")) \(UI.pad(d.service, to: 16)) \(UI.dim(d.path))") }
        }
        print()
        print("  \(UI.dim("Umziehen:  rb pool umziehen ~/kDrive/Relaybox-Pool"))")
        print("  \(UI.dim("Verbinden: rb pool setzen ~/kDrive/Relaybox-Pool"))")
        print()
        return 0
    }

    private static func installSymlink() -> Int32 {
        // argv[0] is just "rb" when started via PATH, or the link itself when started as ~/.local/bin/rb:
        // only the real, resolved binary is a valid link target.
        guard let exe = ownExecutablePath() else { UI.err("Konnte eigenen Pfad nicht ermitteln."); return 1 }
        let binDir = URL(fileURLWithPath: RelayboxPaths.home).appendingPathComponent(".local/bin")
        let target = binDir.appendingPathComponent("rb")
        if FileManager.default.fileExists(atPath: target.path), target.resolvingSymlinksInPath().path == exe {
            UI.ok("Befehl `rb` ist schon eingerichtet: \(target.path) → \(exe)")
            return 0
        }
        do {
            try FileManager.default.createDirectory(at: binDir, withIntermediateDirectories: true)
            if (try? FileManager.default.attributesOfItem(atPath: target.path)) != nil { try FileManager.default.removeItem(at: target) }
            try FileManager.default.createSymbolicLink(atPath: target.path, withDestinationPath: exe)
            UI.ok("Befehl `rb` eingerichtet: \(target.path) → \(exe)")
            return 0
        } catch {
            UI.err(UI.t(error.localizedDescription))
            return 1
        }
    }

    /// The path of the running binary with all symlinks resolved.
    private static func ownExecutablePath() -> String? {
        #if os(Linux)
        guard let raw = try? FileManager.default.destinationOfSymbolicLink(atPath: "/proc/self/exe") else { return nil }
        return URL(fileURLWithPath: raw).resolvingSymlinksInPath().path
        #else
        var size: UInt32 = 0
        _ = _NSGetExecutablePath(nil, &size)
        var buf = [CChar](repeating: 0, count: Int(size) + 1)
        guard _NSGetExecutablePath(&buf, &size) == 0 else { return nil }
        let raw = String(decoding: buf.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
        return URL(fileURLWithPath: raw).resolvingSymlinksInPath().path
        #endif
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

    private static func firstPositional(in args: [String], valueFlags: [String]) -> String? {
        var i = 0
        while i < args.count {
            if valueFlags.contains(args[i]) { i += 2; continue }
            if args[i].hasPrefix("-") { i += 1; continue }
            return args[i]
        }
        return nil
    }

    private static func stripFlags(_ args: [String], valueFlags: [String]) -> [String] {
        var out: [String] = []
        var i = 0
        while i < args.count {
            if valueFlags.contains(args[i]) { i += 2; continue }
            if args[i].hasPrefix("-") { i += 1; continue }
            out.append(args[i])
            i += 1
        }
        return out
    }

    private static func printHelp() {
        UI.header("Relaybox CLI (`rb` \(version))", subtitle: "Multi-Machine Git-Sync · Projekt-Backlog · KI-Terminals")
        print("""

          \(UI.bold("EINSTIEG"))
            rb                             Interaktives Zwei-Spalten-Cockpit (Projekte & Backlog)
            rb <Projekt>                   Direkt ins Cockpit eines Projekts springen

          \(UI.bold("MULTI-RECHNER GIT-SYNC (ohne Rechner-Kopplung)"))
            rb sync [Projekt]              Neuesten Git-Stand (inkl. refs/relaybox/*) holen
            rb park [Projekt]              Offene Arbeit für andere Rechner auf refs/relaybox/* sichern
            rb status                      Übersicht aller Projekte, Branches und offenen Vorhaben

          \(UI.bold("PROJEKT-BACKLOG"))
            rb ideen [--alle]              Offene Ideen und Vorhaben anzeigen
            rb neu "Titel" [-d "Text"]     Neue Idee anlegen (auch: rb bug "Titel")
            rb show <V-Nr>                 Details, Kriterien, Anhänge & Prüfergebnis anzeigen
            rb fertig <V-Nr>               Vorhaben als erledigt markieren
            rb zuordnen <V-Nr> <Projekt>   Idee aus dem Eingang einem Projekt geben

          \(UI.bold("KI-ARBEIT & QUALITÄT"))
            rb claude|codex|agy|copilot    KI direkt im Projektordner starten (danach zurück in rb)
            rb vorschlagen                 KI schlägt Ideen aus dem Code fürs Backlog vor
            rb ausarbeiten <V-Nr>          Idee ausarbeiten & ggf. in Feature + Vorhaben splitten
            rb pruefen [V-Nr] [--auto]     Zweit-KI eines anderen Herstellers prüft die Änderungen
            rb design <V-Nr>               UI-Entwurf erstellen (nur GPT/Codex oder Gemini/agy)
            rb bild "Beschreibung"         Asset/Bild erstellen (nur GPT/Codex oder Gemini/agy)
            rb release [Version]           Neue Fassung veröffentlichen (reine KI-Übergabe)

          \(UI.bold("EINRICHTUNG"))
            rb projekt add [Pfad]          Lokales Git-Projekt in Relaybox aufnehmen
            rb pool                        Pool-Ordner anzeigen (kDrive, Nextcloud, Syncthing, iCloud)
            rb pool setzen <Pfad>          Diesen Rechner mit einem Pool verbinden
            rb pool umziehen <Zielpfad>    Pool verlustfrei in neuen Sync-Ordner umziehen
            rb pool importieren <Pfad>     Älteren roam/Signalbox-Pool einmalig übernehmen
            rb antriebe                    KI-Rollen & Regeln anzeigen/ändern
            rb install                     `rb` in ~/.local/bin verknüpfen

          \(UI.bold("ARCHIV (braucht gh, die GitHub CLI)"))
            rb archivieren <Projekt> [--ja]
                                           Projekt archivieren: auf GitHub privat schalten und archivieren,
                                           aus Relaybox nehmen (Backlog bleibt im Pool), Ordner in den Papierkorb
            rb archiv                      Alle archivierten GitHub-Repos anzeigen (Relaybox-Projekte markiert)
            rb reaktivieren <Name|owner/repo>
                                           Wieder aktivieren: Projekt & Backlog kommen zurück; Relaybox ändert
                                           die Sichtbarkeit nicht (ein privat geschaltetes Repo bleibt privat)

        """)
    }
}
