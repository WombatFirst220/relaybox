import Foundation
import RelayboxCore

struct CLIContext {
    let config: RelayboxConfig
    let pool: TaskPool
    var projects: [ProjectEntry]
    /// What the sync service keeps only online in the pool (counted without opening anything, once per call).
    var availability = TaskPool.PoolAvailability()
    /// The pool folder is set to stay on this machine already (`PoolFile.keptLocal`) – asked only when something
    /// lies only online.
    var keptLocal: Bool?
    /// A time limit ran out while the pool was read (the run is `stalled`): the file that didn't answer.
    var stalledFile: String?
    /// The project list or the settings lie only online (file name, service): rb can't go on without them.
    var listNotLocal: (file: String, service: OnDemandService)?

    static func load() -> CLIContext? {
        guard let cfg = RelayboxConfig.load() else { return nil }
        let pool = TaskPool(config: cfg)
        var stalledFile: String?
        // knock first: a pool that doesn't answer makes the run `stalled` before anything else touches it – every
        // further access then says so at once instead of waiting again
        do {
            try PoolFile.probe(pool.rootURL)
        } catch TaskPool.PoolError.timedOut(let file) {
            stalledFile = file
        } catch {}
        var ctx = CLIContext(config: cfg, pool: pool, projects: pool.loadProjects())
        // the project list and the settings first: without them rb can't tell projects apart
        for file in ["projects.conf", "organize.json"] where ctx.listNotLocal == nil {
            do {
                _ = try PoolFile.exists(pool.rootURL.appendingPathComponent(file), root: pool.rootURL)
            } catch TaskPool.PoolError.notLocal(_, let service) {
                ctx.listNotLocal = (file, service)
            } catch TaskPool.PoolError.timedOut(let name) {
                if stalledFile == nil { stalledFile = name }
            } catch {}
        }
        if stalledFile == nil, PoolFile.stalled { stalledFile = "projects.conf" }
        ctx.stalledFile = stalledFile
        if stalledFile == nil {
            ctx.availability = pool.availability()
            if PoolFile.stalled {
                ctx.stalledFile = pool.rootURL.lastPathComponent  // a file in the pool didn't answer while counting
            } else if ctx.availability.notLocalCount > 0 {
                ctx.keptLocal = PoolFile.keptLocal(folder: pool.rootURL)
            }
        }
        return ctx
    }

    /// Before a command reads or changes the pool: a pool that doesn't answer or a project list (settings) that lies
    /// only online ends the call (exit 1) – with what helps, on stderr. Files that lie only online elsewhere get the
    /// warning block (once per call, stderr) and the command goes on: it shows what is there. Nil: go on.
    func checkPool() -> Int32? {
        if let file = stalledFile {
            let location = PoolFile.location(of: pool.rootURL, availability: availability)
            UI.errBlock(PoolPresenceNotice.stalled(file: file, location: location), mark: "!")
            return 1
        }
        if let list = listNotLocal {
            UI.errBlock(PoolPresenceNotice.listNotLocal(file: list.file, service: list.service), mark: "✗")
            return 1
        }
        let lines = PoolPresenceNotice.warning(availability: availability, poolPath: config.poolPath, keptLocal: keptLocal)
        if !lines.isEmpty { UI.errBlock(lines, mark: "!") }
        return nil
    }

    /// Projects a typed name refers to: the exact name (any case), otherwise every project whose name contains it.
    func matchProjects(_ query: String) -> [ProjectEntry] {
        let low = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !low.isEmpty else { return [] }
        if let exact = projects.first(where: { $0.name.lowercased() == low }) { return [exact] }
        return projects.filter { $0.name.lowercased().contains(low) }
    }

    /// The one project a typed name (e.g. `-p Dem`) refers to; explains and returns nil when none or several fit.
    func namedProject(_ query: String) -> ProjectEntry? {
        let hits = matchProjects(query)
        if hits.count == 1 { return hits[0] }
        if hits.isEmpty {
            UI.err("Projekt „\(query)“ nicht gefunden. `rb status` zeigt alle Projekte.")
        } else {
            UI.err("Projekt „\(query)“ ist nicht eindeutig: \(UI.t(hits.map(\.name).joined(separator: ", "))).")
        }
        return nil
    }

    /// The project whose folder contains the current directory, if any.
    func projectOfCurrentFolder() -> ProjectEntry? {
        let cwd = PathRules.standardizedPath(URL(fileURLWithPath: FileManager.default.currentDirectoryPath))
        // a folder of another system's machine (`isForeignPath`) doesn't lie here
        for p in projects where !p.isForeignPath {
            let pPath = PathRules.standardizedPath(URL(fileURLWithPath: p.localPath(projectsDir: config.projectsDir)))
            if cwd == pPath || cwd.hasPrefix(pPath + "/") {
                return p
            }
        }
        return nil
    }
}

enum WorkflowCommands {
    /// The project's folder on this machine, or nil (with a message) when it isn't cloned here.
    /// Every AI start checks this first – otherwise the AI would run in the folder rb was called from.
    static func localFolder(_ ctx: CLIContext, _ project: ProjectEntry) -> String? {
        if project.isForeignPath {
            UI.err(UI.t(GitSync.foreignFolderMessage(project)))
            return nil
        }
        let path = project.localPath(projectsDir: ctx.config.projectsDir)
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue { return path }
        UI.err(UI.t("\(project.name) liegt auf diesem Rechner nicht unter \(path). Erst holen: rb sync \(project.name)"))
        return nil
    }

    /// Resolves an item reference for a command and explains why when that's not possible. `command` is what the
    /// user would type before the V-Nr (`show`, `fertig` …), `trailing` what comes after it: when the V-Nr fits several
    /// items, the hint shows calls that make it unique and can be copied as they are. All of it goes to stderr.
    /// `places`: where `items` came from (project names, `nil` the inbox) – nil: every project and the inbox. When
    /// nothing fits, an item file there that couldn't be read (only online, unreadable) is named: the item may be it.
    static func resolveItem(_ ctx: CLIContext, _ ref: String, in items: [WorkItem], places: [String?]?, command: String,
                            trailing: [String] = []) -> WorkItem? {
        switch ctx.pool.lookupItem(ref, in: items) {
        case .found(let item):
            return item
        case .notFound:
            let unread = places.map { ctx.pool.unreadItems(in: $0) } ?? ctx.pool.unreadItemsEverywhere()
            let lines = PoolPresenceNotice.itemNotFound(ref: UI.t(ref), unread: unread)
            UI.err(UI.t(lines[0]))
            // the warning block before the command (`checkPool`) carries the how-to already
            if ctx.availability.notLocalCount == 0 { for line in lines.dropFirst() { UI.errHint(UI.t(line)) } }
        case .ambiguous(let hits):
            let ambiguity = ItemAmbiguity(ref: ref, hits: hits, command: command, trailing: trailing)
            UI.err("„\(UI.t(ref))“ gibt es mehrfach:")
            for row in ambiguity.rows {
                Console.writeError("    \(UI.ToErr.cyan(UI.pad(UI.t(row.tag), to: 5))) \(UI.pad(UI.t(row.place), to: 16)) "
                    + "\(TerminalText.fit(UI.t(row.title), width: 40)) \(UI.ToErr.dim(UI.t(row.addition)))\n")
            }
            UI.errHint(UI.t(ambiguity.hint))
        }
        return nil
    }

    // MARK: - Sync / Park / Status

    /// The projects a sync/park works on: all, or the one `name` refers to (resolved like `-p`).
    /// nil (after a message) when the name fits no project or several.
    static func targets(_ ctx: CLIContext, _ name: String?) -> [ProjectEntry]? {
        guard let name else { return ctx.projects }
        return ctx.namedProject(name).map { [$0] }
    }

    /// After a sync/park that only did the project of the current folder: how to reach all (dimmed).
    private static func folderScopeHint(_ project: String?, command: String) {
        guard let project else { return }
        print("  \(UI.dim("• Nur \(UI.t(project)) (aktueller Ordner). Alle Projekte: rb \(command) --alle"))")
    }

    /// `scopedByFolder`: only the project of the current folder is synced (no name, no `--alle`) – a hint says so.
    static func sync(ctx: CLIContext, project: String?, scopedByFolder: Bool = false) -> Int32 {
        guard let targets = targets(ctx, project) else { return 1 }
        guard !targets.isEmpty else {
            UI.warn("Noch keine Projekte im Pool.")
            return 0
        }
        UI.header("Stand holen (Git-Sync)", subtitle: "Rechner: \(ctx.config.machineName)")
        // in an older-format pool saving throws `legacyPool` – then skip quietly
        if let back = try? ctx.pool.mergeProjectConflictCopies(), !back.isEmpty {
            UI.info(UI.t(TaskPool.projectConflictMergedMessage(back)))
        }
        var failures = 0
        var saidUnreadable = false
        for p in targets {
            UI.announce(p.name)
            let res = GitSync.sync(project: p, projectsDir: ctx.config.projectsDir, machine: ctx.config.machineName)
            if res.ok { UI.ok(UI.t(res.message)) } else { UI.warn(UI.t(res.message)); failures += 1 }
            if let hint = res.techHint { UI.info(UI.t(hint)) }
            // a shared backlog: fetched when it isn't here yet, else carried (numbers on the server stay)
            if !BacklogCommands.bringUpToDate(ctx, p, serverUnreachable: res.issue == .unreachable,
                                              saidUnreadable: &saidUnreadable) { failures += 1 }
            // a file that lies only online or can't be read blocks renumbering: nothing changes then. Private projects
            // only – in a shared backlog numbers on the server stay (`SharedBacklog.renumber` while carrying)
            for change in (try? ctx.pool.renumberDuplicates(project: p.name)) ?? [] {
                UI.info(UI.t("\(p.name): \(change.from) war doppelt vergeben (zwei Rechner gleichzeitig) – das jüngere heißt jetzt \(change.to)."))
            }
            BacklogCommands.strayHint(ctx, p)
            BacklogCommands.offeredHint(ctx, p)
            ctx.pool.syncBacklogFile(project: p, projectsDir: ctx.config.projectsDir)
        }
        // over all projects: folders of projects archived on another machine go to the trash once all is saved
        if project == nil {
            for cleanup in ProjectArchive.system(config: ctx.config).cleanUpLeftoverFolders() {
                UI.announce(cleanup.name)
                if cleanup.wasTrashed { UI.ok(UI.t(cleanup.line)) } else { UI.warn(UI.t(cleanup.line)) }
                if let hint = cleanup.hint { UI.info(UI.t(hint)) }
            }
        }
        if scopedByFolder { folderScopeHint(project, command: "sync") }
        print()
        return failures == 0 ? 0 : 1
    }

    /// `scopedByFolder`: only the project of the current folder is parked (no name, no `--alle`) – a hint says so.
    static func park(ctx: CLIContext, project: String?, scopedByFolder: Bool = false) -> Int32 {
        guard let targets = targets(ctx, project) else { return 1 }
        guard !targets.isEmpty else {
            UI.warn("Noch keine Projekte im Pool.")
            return 0
        }
        func isLocal(_ p: ProjectEntry) -> Bool {
            !p.isForeignPath && FileManager.default.fileExists(atPath: p.localPath(projectsDir: ctx.config.projectsDir))
        }
        // a project named on purpose that isn't here: say so instead of an empty run that looks like success
        if project != nil, let p = targets.first, !isLocal(p) {
            // its shared backlog may still have something waiting: that goes along
            let status = SharedBacklog.status(project: p.name, pool: ctx.pool)
            if status.isShared, status.issue == nil, status.pending > 0 {
                return BacklogCommands.carryPending(ctx, [p]) ? 0 : 1
            }
            UI.err("\(UI.t(p.name)) liegt nicht auf diesem Rechner – es gibt nichts zu sichern. Holen: rb sync \(UI.t(p.name))")
            return 1
        }
        UI.header("Stand sichern (Park)", subtitle: "Rechner: \(ctx.config.machineName)")
        var failures = 0
        var skipped = 0
        for p in targets {
            guard isLocal(p) else {
                UI.info("\(UI.t(p.name)): nicht auf diesem Rechner – übersprungen.")
                skipped += 1
                continue
            }
            UI.announce(p.name)
            let res = GitSync.park(project: p, projectsDir: ctx.config.projectsDir, machine: ctx.config.machineName)
            if res.ok { UI.ok(UI.t(res.message)) } else { UI.warn(UI.t(res.message)); failures += 1 }
            if let hint = res.techHint { UI.info(UI.t(hint)) }
        }
        if skipped == targets.count {
            UI.warn("Kein Projekt liegt auf diesem Rechner – nichts gesichert.")
        }
        // what waits in shared backlogs goes along – also for projects not cloned here
        if !BacklogCommands.carryPending(ctx, targets) { failures += 1 }
        if scopedByFolder { folderScopeHint(project, command: "park") }
        print()
        return failures == 0 ? 0 : 1
    }

    /// `rb kategorie …` – the categories of the sidebar, written like the Mac app does (`TaskPool.updateOrganization`).
    static func categoryCommand(ctx: CLIContext, call: CategoryEdit.Call) -> Int32 {
        if call == .list {
            let rows = CategoryEdit.overview(ctx.pool.loadOrganization(), projects: ctx.projects.map(\.name))
            UI.header("Kategorien", subtitle: "für alle Rechner")
            if rows.isEmpty {
                UI.info("Noch keine Kategorien. Anlegen: rb kategorie neu <Name>")
            }
            for row in rows {
                let list = row.projects.isEmpty ? UI.dim("(leer)") : UI.t(row.projects.joined(separator: ", "))
                print("  \(UI.pad(UI.bold(UI.t(row.title)), to: 22)) \(list)")
            }
            print()
            return 0
        }
        var project: String?
        if case .assign(let query, _) = call {
            guard let entry = ctx.namedProject(query) else { return 1 }
            project = entry.name
        }
        var sentence = ""
        do {
            try ctx.pool.updateOrganization { org in sentence = try CategoryEdit.apply(call, project: project, to: &org) }
        } catch let failure as CategoryEdit.Failure {
            UI.err(UI.t(failure.message))
            return 1
        } catch {
            UI.err(UI.t("Kategorien nicht gespeichert: \(error.localizedDescription)"))
            return 1
        }
        UI.ok(UI.t(sentence))
        return 0
    }

    static func status(ctx: CLIContext) -> Int32 {
        UI.header("Relaybox Status", subtitle: "Rechner: \(UI.t(ctx.config.machineName))",
                  note: "Pool: \(UI.t(ProjectArchive.displayPath(ctx.config.poolPath)))")
        if LegacyPoolImport.isLegacyPool(ctx.config.poolPath) {
            UI.warn("Dieser Pool ist im älteren roam/Signalbox-Format – seine Vorhaben sieht Relaybox nicht.")
            UI.info("Übernehmen: rb pool setzen <neuer Ordner>  und dann  rb pool importieren \"\(ctx.config.poolPath)\"")
        }
        if let moved = PoolMigration.movedMarker(in: ctx.config.poolPath) {
            UI.warn(UI.t(moved.terminalNotice))
        }
        if let problem = ctx.pool.projectsProblem() {
            UI.err(UI.t(problem))
            print()
            return 1
        }
        let leftovers = ProjectArchive.system(config: ctx.config).leftoverFolders()
        if ctx.projects.isEmpty {
            UI.warn("Noch keine Projekte eingerichtet. `rb projekt add <Pfad>` oder in der Mac-App hinzufügen.")
            printLeftovers(leftovers)
            print()
            return 0
        }
        let h = StatusRow.headerCells
        let headerLine = [UI.pad(h[0], to: StatusRow.projectWidth), UI.pad(h[1], to: StatusRow.branchWidth),
                          UI.pad(h[2], to: StatusRow.filesWidth), UI.pad(h[3], to: StatusRow.stateWidth), h[4]].joined(separator: " ")
        // the pool first (it can be slow in a sync folder that still downloads – then a line says so), git after it
        let scans = UI.whilePoolLoads { ctx.projects.map { ctx.pool.scanItems(project: $0.name) } }
        print("  \(UI.dim(headerLine))")
        for (p, scan) in zip(ctx.projects, scans) {
            let st = GitSync.status(of: p, projectsDir: ctx.config.projectsDir)
            let open = scan.items.filter { !$0.isDiscarded && $0.stage != .done }.count
            let row = StatusRow(project: UI.t(p.name), existsLocally: st.existsLocally, branch: UI.t(st.branch), dirtyCount: st.dirtyCount,
                                aheadCount: st.aheadCount, behindCount: st.behindCount, hasUpstream: st.hasUpstream, openItems: open,
                                notLocalItems: scan.notLocal.count, backlog: SharedBacklog.status(project: p.name, pool: ctx.pool))
            let cells: String
            if row.existsLocally {
                let files = UI.pad(row.files, to: StatusRow.filesWidth)
                let state = UI.pad(row.state, to: StatusRow.stateWidth)
                let stateColored = row.stateNeedsAttention ? UI.yellow(state) : (row.state == "aktuell" ? UI.green(state) : UI.dim(state))
                cells = "\(row.filesChanged ? UI.yellow(files) : UI.green(files)) \(stateColored)"
            } else {
                cells = UI.dim(UI.pad("nicht auf diesem Rechner", to: StatusRow.filesWidth + 1 + StatusRow.stateWidth))
            }
            let project = UI.bold(UI.pad(row.project, to: StatusRow.projectWidth))
            let notLocal = row.notLocal.map { " · " + UI.yellow($0) } ?? ""
            let shared = row.shared.map { " · " + UI.dim(UI.t($0)) } ?? ""
            let dienst = StatusRow.dienstWords(scan.items).map { " · " + UI.yellow(UI.t($0)) } ?? ""
            print("  \(project) \(UI.dim(UI.pad(row.branch, to: StatusRow.branchWidth))) \(cells) \(UI.cyan(row.items))\(shared)\(dienst)\(notLocal)")
            let broken = scan.unreadable.count
            if broken > 0 {
                UI.warn("\(broken == 1 ? "1 Vorhaben-Datei" : "\(broken) Vorhaben-Dateien") nicht lesbar (noch nicht fertig synchronisiert?)")
            }
        }
        // the Relaybox-Dienste in the pool, when there are any (read only – rb never starts a build)
        if let lines = try? DienstCommands.statusLines(ctx: ctx), !lines.isEmpty {
            UI.section("Relaybox-Dienst", count: lines.count)
            for line in lines { print("  \(UI.cyan("•")) \(UI.t(line))") }
        }
        printLeftovers(leftovers)
        print()
        return 0
    }

    /// Folders of projects archived elsewhere (or whose trash failed) that still lie on this machine.
    private static func printLeftovers(_ leftovers: [LeftoverFolder]) {
        guard !leftovers.isEmpty else { return }
        print()
        for l in leftovers {
            UI.warn(UI.t(l.notice))
            UI.info(UI.t(l.hint))
        }
    }

    // MARK: - Backlog

    static func listIdeas(ctx: CLIContext, project: ProjectEntry?, all: Bool) -> Int32 {
        if all || project == nil {
            let items = UI.whilePoolLoads { ctx.pool.loadAllItems() }.filter { !$0.isDiscarded && $0.stage != .done }
            UI.header("Backlog · Alle Projekte", subtitle: "\(items.count) offen")
            if items.isEmpty {
                print()
                print("  \(UI.dim("Nichts offen. Neue Idee: rb neu \"Titel\"  (im Projektordner oder mit -p <Projekt>, sonst landet sie im Eingang)"))")
                print()
                return 0
            }
            // Projects alphabetically, the inbox (no project) last; per group, items being built come first.
            let grouped = Dictionary(grouping: items.filter { $0.project != nil }) { $0.project ?? "" }
            let names = grouped.keys.sorted { $0.lowercased() == $1.lowercased() ? $0 < $1 : $0.lowercased() < $1.lowercased() }
            func buildingFirst(_ list: [WorkItem]) -> [WorkItem] {
                list.filter { $0.stage == .build } + list.filter { $0.stage != .build }
            }
            for proj in names {
                let list = grouped[proj] ?? []
                // a shared backlog: said behind the name, waiting items marked, an old state named (never fetched here)
                let backlog = SharedBacklog.status(project: proj, pool: ctx.pool)
                UI.section(UI.t(proj), tag: backlog.isShared ? "gemeinsam" : nil, count: list.count)
                if let stale = backlog.staleLine(project: proj) { print("  \(UI.dim(UI.t(stale)))") }
                let waiting = Set(backlog.pendingItemIDs)
                for item in buildingFirst(list) {
                    printRow(item, showStage: true, waiting: waiting.contains(item.id), working: workingBadge(ctx, item))
                }
            }
            let inbox = items.filter { $0.project == nil }
            if !inbox.isEmpty {
                UI.section("Eingang", count: inbox.count, note: "zuordnen mit rb zuordnen <V-Nr> <Projekt>")
                for item in buildingFirst(inbox) { printRow(item, showStage: true) }
            }
            print()
            return 0
        }
        guard let project else { return 1 }
        let items = UI.whilePoolLoads { ctx.pool.loadItems(project: project.name) }.filter { !$0.isDiscarded }
        let path = project.localPath(projectsDir: ctx.config.projectsDir)
        let backlog = SharedBacklog.status(project: project.name, pool: ctx.pool)
        UI.header("Backlog · \(UI.t(project.name))", subtitle: "Branch: \(UI.t(GitSync.gitBranch(in: path)))",
                  note: backlog.isShared ? "gemeinsames Backlog" : nil)
        // a shared backlog is never fetched here: a problem or an old state is said
        if let problem = SharedBacklog.issueMessage(backlog, project: project.name) { UI.warn(UI.t(problem)) }
        if let stale = backlog.staleLine(project: project.name) { UI.info(UI.t(stale)) }
        let waiting = Set(backlog.pendingItemIDs)
        let building = items.filter { $0.stage == .build }
        let ideas = items.filter { $0.stage == .ideas }
        if !building.isEmpty {
            UI.section("Bauen", count: building.count)
            for i in building { printRow(i, waiting: waiting.contains(i.id), working: workingBadge(ctx, i)) }
        }
        UI.section("Ideen", count: ideas.count)
        if ideas.isEmpty { print("  \(UI.dim("Keine offenen Ideen – starte mit `rb neu \"Titel\"` oder `rb vorschlagen`."))") }
        for i in ideas { printRow(i, waiting: waiting.contains(i.id), working: workingBadge(ctx, i)) }
        print()
        return 0
    }

    /// „bei Anna“ when someone else last built on the item (shared backlogs only – only there notes carry a name); the
    /// own name is asked only then (`TaskPool.author(of:)`, once per project).
    static func workingBadge(_ ctx: CLIContext, _ item: WorkItem) -> String? {
        guard item.workingAuthor != nil, let project = item.project else { return nil }
        return item.workingBadge(me: ctx.pool.author(of: project))
    }

    /// One item line. `showStage` adds a dimmed „ · in Arbeit“ to items being built (for lists that mix stages) – or,
    /// with `working`, „ · bei Anna“ when someone else builds on it;
    /// `waiting` marks an item of a shared backlog whose change isn't carried yet („wartet“ – its number may change).
    static func printRow(_ item: WorkItem, showStage: Bool = false, waiting: Bool = false, working: String? = nil) {
        let tag = item.isBug ? UI.red(UI.pad(item.tag, to: 7)) : UI.cyan(UI.pad(item.tag, to: 7))
        let badge: String = {
            switch item.reviewBadge {
            case .passed(let r, _, _): " " + UI.green("[✓ \(UI.t(r))]")
            case .rejected(let r, _, _): " " + UI.red("[✗ \(UI.t(r))]")
            case .unreviewed: " " + UI.yellow("[? ungeprüft]")
            case .none: ""
            }
        }()
        let stage = working.map { UI.dim(" · \(UI.t($0))") } ?? (showStage && item.stage == .build ? UI.dim(" · in Arbeit") : "")
        let wait = waiting ? " " + UI.yellow("wartet") : ""
        print("  \(tag) \(UI.t(item.title))\(stage)\(dienstBadge(item))\(badge)\(wait)")
    }

    /// „ [freigegeben]“, „ [Dienst baut]“, „ [Dienst: Fehler]“ (Relaybox-Dienst) – empty without one.
    static func dienstBadge(_ item: WorkItem) -> String {
        guard let badge = DienstState.of(item).badge else { return "" }
        switch badge {
        case .released: return " " + UI.cyan("[\(badge.text)]")
        case .building: return " " + UI.yellow("[\(badge.text)]")
        case .failed: return " " + UI.red("[\(badge.text)]")
        }
    }

    static func createIdea(ctx: CLIContext, project: ProjectEntry?, title: String, details: String, isBug: Bool) -> Int32 {
        let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else {
            UI.err("Bitte einen Titel angeben, z. B.: rb neu \"Dark Mode verbessern\"")
            return 2
        }
        do {
            let item = try ctx.pool.createItem(project: project?.name, title: clean, details: details, stage: .ideas, isBug: isBug)
            if let project { ctx.pool.syncBacklogFile(project: project, projectsDir: ctx.config.projectsDir) }
            UI.ok("\(item.tag) angelegt in \(UI.bold(UI.t(project?.name ?? "Eingang"))): \(UI.t(item.title))")
            return 0
        } catch {
            UI.err(UI.t(error.localizedDescription))
            return 1
        }
    }

    static func showItem(ctx: CLIContext, project: ProjectEntry?, ref: String) -> Int32 {
        let items = (project.map { ctx.pool.loadItems(project: $0.name) } ?? ctx.pool.loadAllItems()).filter { !$0.isDiscarded }
        guard let item = resolveItem(ctx, ref, in: items, places: project.map { [$0.name] }, command: "show") else { return 1 }
        UI.header("\(item.tag) · \(UI.t(item.title))", subtitle: "\(UI.t(item.project ?? "Eingang")) · \(item.stage.label)")
        switch item.reviewBadge {
        case .passed(let r, let s, let m):
            UI.ok(UI.t("Zweitprüfung bestanden (\(ItemNote.withModel(r, m)))\(s.isEmpty ? "" : ": \(s)")"))
        case .rejected(let r, let s, let m):
            UI.err(UI.t("Zweitprüfung zurückgegeben (\(ItemNote.withModel(r, m)))\(s.isEmpty ? "" : ": \(s)")"))
        case .unreviewed: UI.warn("Fertig gebaut – wartet auf Zweit-KI-Prüfung")
        case .none: break
        }
        // the documentation in the project (RF-95)
        if let (state, line) = DocCommands.stateLine(ctx: ctx, item: item) {
            if case .written = state { UI.info(UI.t(line)) } else { UI.warn(UI.t(line)) }
        }
        // the Relaybox-Dienst: released, building, built, failed
        let dienst = DienstState.of(item)
        if let summary = dienst.summary {
            switch dienst.phase {
            case .fehler: UI.err(UI.t(summary))
            case .baut, .freigegeben: UI.warn(UI.t(summary))
            default: UI.info(UI.t(summary))
            }
        }
        if !item.details.isEmpty {
            print()
            for l in item.details.components(separatedBy: .newlines) { print("  \(UI.tb(l))") }
        }
        if !item.criteria.isEmpty {
            UI.section("Abnahmekriterien", count: item.criteria.count)
            for c in item.criteria {
                print("  \(c.checked ? UI.green("✓") : UI.dim("○")) \(UI.t(c.text))")
            }
        }
        if !item.attachments.isEmpty {
            UI.section("Anhänge", count: item.attachments.count)
            for a in item.attachments { print("  \(UI.cyan("•")) \(UI.t(a))") }
        }
        if let handover = item.handover, let text = item.handoverText {
            UI.section("Übergabe")
            for l in TerminalText.block(text).components(separatedBy: .newlines) { print("  \(l)") }
            print("  \(UI.dim(UI.t("– \(handover.headLine)")))")
        }
        // the history, newest first (like the cockpit); the verdict and the handover shown above aren't repeated
        let shownVerdict = item.reviewBadgeNoteID
        let shownHandover = item.handover?.id
        let notes = item.notes.enumerated()
            .filter { $0.element.id != shownVerdict && $0.element.id != shownHandover
                && !$0.element.text.trimmingCharacters(in: .whitespaces).isEmpty }
            .sorted { $0.element.date != $1.element.date ? $0.element.date > $1.element.date : $0.offset > $1.offset }
            .map(\.element)
        if !notes.isEmpty {
            UI.section("Verlauf & Notizen", count: notes.count)
            for n in notes {
                let lines = TerminalText.block(n.historyLine).components(separatedBy: .newlines)
                for (i, line) in lines.enumerated() { print(i == 0 ? "  \(line)" : "    \(line)") }
            }
        }
        print()
        return 0
    }

    /// `rb uebergabe <V-Nr> ["Text"]`: shows the item's newest handover, or leaves a new one (`[uebergabe] …`) – the
    /// next session on the item and the reviewer get it with their task (`BuildPrompt`, `ReviewRun`).
    static func handoverCommand(ctx: CLIContext, project: ProjectEntry?, ref: String, text: String?) -> Int32 {
        let items = (project.map { ctx.pool.loadItems(project: $0.name) } ?? ctx.pool.loadAllItems()).filter { !$0.isDiscarded }
        guard let item = resolveItem(ctx, ref, in: items, places: project.map { [$0.name] }, command: "uebergabe") else { return 1 }
        guard let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            guard let current = item.handoverText else {
                UI.info("\(item.tag) hat noch keine Übergabe. Festhalten: rb uebergabe \(item.tag) \"<Stand · offen · nächste Schritte>\"")
                return 0
            }
            UI.header("Übergabe · \(item.tag)", subtitle: UI.t(item.title))
            for l in TerminalText.block(current).components(separatedBy: .newlines) { print("  \(l)") }
            if let note = item.handover { print("  \(UI.dim(UI.t("– \(note.headLine)")))") }
            print()
            return 0
        }
        guard let note = WorkItem.handoverNote(text, machine: ctx.config.machineName) else { return 2 }
        do {
            _ = try ctx.pool.update(id: item.id, project: item.project) { $0.notes.append(note) }
        } catch {
            UI.err("\(item.tag): \(UI.t(error.localizedDescription))")
            return 1
        }
        if let name = item.project, let entry = ctx.pool.loadProjects().first(where: { $0.name == name }) {
            ctx.pool.syncBacklogFile(project: entry, projectsDir: ctx.config.projectsDir)
        }
        UI.ok("Übergabe für \(item.tag) festgehalten – die nächste Sitzung und die Prüfung bekommen sie mit.")
        return 0
    }

    /// `rb kriterium <V-Nr> [neu "Text" | ab <Nr> | entfernen <Nr>]`: lists the acceptance criteria (numbered from 1),
    /// adds one, ticks one or takes the tick away, removes one. Numbers are positions at the time of the call.
    static func criterionCommand(ctx: CLIContext, project: ProjectEntry?, ref: String, args: [String]) -> Int32 {
        let usage = "Nutzung: rb kriterium <V-Nr> [neu \"Text\" | ab <Nr> | entfernen <Nr>]"
        let action = args.first?.lowercased()
        let known: Set<String> = ["neu", "new", "ab", "abhaken", "entfernen", "remove"]
        if let action, !known.contains(action) || args.count < 2 {
            UI.err(usage)
            return 2
        }
        if let action, ["ab", "abhaken", "entfernen", "remove"].contains(action), args.count > 2 {
            UI.err(usage)
            return 2
        }
        let items = (project.map { ctx.pool.loadItems(project: $0.name) } ?? ctx.pool.loadAllItems()).filter { !$0.isDiscarded }
        guard let item = resolveItem(ctx, ref, in: items, places: project.map { [$0.name] }, command: "kriterium", trailing: args) else { return 1 }

        guard let action else {
            UI.section("\(item.tag) · \(UI.t(item.title))", note: "Abnahmekriterien")
            if item.criteria.isEmpty {
                print("  Noch keine Abnahmekriterien. Anlegen: rb kriterium \(item.tag) neu \"Text\"")
            }
            let digits = String(item.criteria.count).count
            for (i, c) in item.criteria.enumerated() {
                let nr = String(i + 1)
                print("  \(String(repeating: " ", count: digits - nr.count))\(nr) \(c.checked ? UI.green("✓") : UI.dim("○")) \(UI.t(c.text))")
            }
            print()
            return 0
        }

        /// Saves `change` on a freshly read item and brings `.relaybox/backlog.md` up to date; nil after a message.
        func save(_ change: (inout WorkItem) -> Void) -> WorkItem? {
            do {
                guard let saved = try ctx.pool.update(id: item.id, project: item.project, change) else {
                    UI.err("\(item.tag) gibt es nicht mehr.")
                    return nil
                }
                if let owner = ctx.projects.first(where: { $0.name == item.project }) {
                    ctx.pool.syncBacklogFile(project: owner, projectsDir: ctx.config.projectsDir)
                }
                return saved
            } catch {
                UI.err(UI.t(error.localizedDescription))
                return nil
            }
        }

        if action == "neu" || action == "new" {
            let text = args.dropFirst().joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { UI.err(usage); return 2 }
            guard let saved = save({ $0.criteria.append(Criterion(text: text)) }) else { return 1 }
            UI.ok("Kriterium \(saved.criteria.count) angelegt.")
            return 0
        }

        // ab / entfernen: the number names the criterion as listed now; it is found again by its id when saving
        let typed = args[1]
        guard let n = Int(typed), n >= 1, n <= item.criteria.count else {
            UI.err(item.criteria.isEmpty
                ? "Kriterium \(UI.t(typed)) gibt es nicht – \(item.tag) hat noch keine Abnahmekriterien."
                : "Kriterium \(UI.t(typed)) gibt es nicht (1–\(item.criteria.count)).")
            return 1
        }
        let id = item.criteria[n - 1].id
        var found = false
        if action == "ab" || action == "abhaken" {
            var checked = false
            guard save({ w in
                guard let i = w.criteria.firstIndex(where: { $0.id == id }) else { return }
                w.criteria[i].checked.toggle()
                checked = w.criteria[i].checked
                found = true
            }) != nil else { return 1 }
            guard found else { UI.err("Kriterium \(n) gibt es inzwischen nicht mehr."); return 1 }
            UI.ok("Kriterium \(n): \(checked ? "erfüllt" : "offen").")
        } else {
            guard save({ w in
                let before = w.criteria.count
                w.criteria.removeAll { $0.id == id }
                found = w.criteria.count < before
            }) != nil else { return 1 }
            guard found else { UI.err("Kriterium \(n) gibt es inzwischen nicht mehr."); return 1 }
            UI.ok("Kriterium \(n) entfernt.")
        }
        return 0
    }

    static func markDone(ctx: CLIContext, project: ProjectEntry?, ref: String) -> Int32 {
        // Item numbers are per project: without a project every project's V-1 is a candidate.
        let items = (project.map { ctx.pool.loadItems(project: $0.name) } ?? ctx.pool.loadAllItems()).filter { !$0.isDiscarded }
        guard var item = resolveItem(ctx, ref, in: items, places: project.map { [$0.name] }, command: "fertig") else { return 1 }
        do {
            item = try ctx.pool.update(id: item.id, project: item.project) { $0.stage = .done } ?? item
            if let owner = ctx.projects.first(where: { $0.name == item.project }) {
                ctx.pool.syncBacklogFile(project: owner, projectsDir: ctx.config.projectsDir)
            }
            UI.ok(UI.t("\(item.tag) (\(item.project ?? "Eingang")) als Fertig markiert: \(item.title)"))
            DocCommands.hintAfterDone(ctx: ctx, item: item)
            return 0
        } catch {
            UI.err(UI.t(error.localizedDescription))
            return 1
        }
    }

    /// `rb zuordnen <V-Nr> <Projekt>`: gives an idea from the inbox (created outside any project) to a project.
    static func assignInboxItem(ctx: CLIContext, ref: String, to project: ProjectEntry) -> Int32 {
        let inbox = ctx.pool.loadItems(project: nil).filter { !$0.isDiscarded }
        guard let item = resolveItem(ctx, ref, in: inbox, places: [nil], command: "zuordnen", trailing: [project.name]) else { return 1 }
        do {
            guard let moved = try ctx.pool.moveItem(id: item.id, from: nil, to: project.name) else {
                UI.err("\(item.tag) liegt nicht mehr im Eingang.")
                return 1
            }
            ctx.pool.syncBacklogFile(project: project, projectsDir: ctx.config.projectsDir)
            let shared = SharedBacklog.status(project: project.name, pool: ctx.pool).isShared
                ? " (\(SharedBacklog.assignedSharedWords))" : ""
            UI.ok("\(item.tag) aus dem Eingang ist jetzt \(moved.tag) in \(UI.bold(UI.t(project.name)))\(shared): \(UI.t(moved.title))")
            return 0
        } catch {
            UI.err(UI.t("Konnte \(item.tag) nicht verschieben: \(error.localizedDescription)"))
            return 1
        }
    }

    // MARK: - Launch AI directly in project folder

    enum DrivePick: Equatable {
        case chosen(DriveKind)
        case cancelled
        case invalid
    }

    /// Asks which installed AI to use. The preferred one (the build AI) is marked „(Standard)“ and is what Enter
    /// picks – if it is installed, otherwise the first. `0`/`q` cancels; a number or a name picks; anything else
    /// is reported as „Ungültige Auswahl.“
    static func pickDrive(installed: [DriveKind], preferred: DriveKind, title: String) -> DrivePick {
        UI.section(title)
        // what is left of the subscriptions, where an AI wrote it into its files (V-3) – helps to pick; no program is
        // started for it (`rb verbrauch` asks agy too)
        let quotas = QuotaUsage.all(installed: installed, askPrograms: false)
        for (i, k) in installed.enumerated() {
            let mark = k == preferred ? UI.dim(" (Standard)") : ""
            let quota = QuotaUsage.pickerHint(quotas[k] ?? []).map { UI.dim(" · \($0)") } ?? ""
            print("  \(UI.cyan("[\(i + 1)]")) \(UI.pad(k.label, to: 24)) \(UI.dim(k.cliSlug))\(mark)\(quota)")
        }
        let defaultValue = String((installed.firstIndex(of: preferred) ?? 0) + 1)
        let raw = UI.ask("Auswahl", defaultValue: defaultValue)
        if raw == "0" || raw.lowercased() == "q" { return .cancelled }
        if let idx = Int(raw), idx >= 1, idx <= installed.count { return .chosen(installed[idx - 1]) }
        if let parsed = DriveKind.fromCLI(raw), installed.contains(parsed) { return .chosen(parsed) }
        UI.err("Ungültige Auswahl.")
        return .invalid
    }

    // MARK: - The AI and model of a start

    /// Before a start without a named AI: the AI the project enters for `role` must be usable – it is never replaced
    /// silently (exit 1, nothing starts, no session note). False when it isn't (said on stderr).
    static func projectDriveUsable(_ drives: EffectiveDrives, role: DriveRole) -> Bool {
        guard let line = DriveMessages.invalidProjectDrive(drives, role: role) else { return true }
        UI.err(UI.t(line))
        return false
    }

    /// The model `drive` starts with in `role`: `--modell` → the project's entry for this AI → all projects → the AI's
    /// own default. Nil when a stored name is of the wrong form (said on stderr) – then nothing starts, not even with
    /// the AI's default.
    /// `driveDefault`: the AI's own default was chosen for this one call (the cockpit's model field left empty) – nothing
    /// is passed, whatever is stored.
    static func startModel(ctx: CLIContext, role: DriveRole, drive: DriveName, project: String,
                           explicit: ModelName?, driveDefault: Bool = false) -> (model: ModelName?, source: ModelSource)? {
        // nothing is passed: no model line before the start (the field was emptied for this one session)
        if explicit == nil, driveDefault { return (nil, .driveDefault) }
        let models = ctx.pool.loadOrganization().models
        let resolved = ModelChoice.resolve(role: role, drive: drive.slug, project: project, explicit: explicit, settings: models)
        if case .invalid = resolved.source {
            let inProject = models.perProject[project]?[role]?[drive.slug] != nil
            let roleDrive = DriveName.of(role, in: ctx.pool.drives(project: inProject ? project : nil).config).slug
            UI.err(UI.t(DriveMessages.invalidStoredModel(role: role, drive: drive, project: inProject ? project : nil,
                                                         roleDrive: roleDrive)))
            return nil
        }
        return resolved
    }

    /// The model Relaybox really hands `drive` (for the suffix at the item's note): nil without one, or when the AI takes
    /// no model as a start option (then nothing was passed).
    static func passedModel(_ model: ModelName?, to drive: DriveKind) -> ModelName? {
        AIRunner.takesModel(drive) ? model : nil
    }

    /// The dimmed lines before a start – only when the AI comes from the project or a model is set.
    static func printStartLines(role: DriveRole, drive: DriveName, driveSource: DriveSource?, project: String,
                                model: (model: ModelName?, source: ModelSource)) {
        if let line = DriveMessages.startDriveLine(role: role, drive: drive, source: driveSource, project: project) {
            print("  \(UI.dim(UI.t(line)))")
        }
        if let line = DriveMessages.startModelLine(role: role, model: model.model, source: model.source, project: project) {
            print("  \(UI.dim(UI.t(line)))")
        }
        if model.model != nil, !AIRunner.takesModel(drive.program) {
            print("  \(UI.dim(AIRunner.modelNotTakenMessage(drive.program)))")
        }
    }

    /// What an interactive start of `role` adds to the AI's arguments and environment: the switches of the rights level
    /// (`RightsLevel`, with its line before the start) and the hooks for notices on the phone (`PhoneNotice`) – prints
    /// the dimmed lines.
    static func startExtras(ctx: CLIContext, role: DriveRole, drive: DriveKind, project: String,
                            item: WorkItem? = nil) -> (arguments: [String], environment: [String: String]) {
        let (level, source) = ctx.pool.loadOrganization().rights.resolve(role: role, project: project)
        var arguments: [String] = []
        if let line = RightsSettings.startLine(role: role, level: level, source: source, project: project) {
            print("  \(level == .voll ? UI.yellow(UI.t(line)) : UI.dim(UI.t(line)))")
        }
        if let args = RightsLevel.arguments(for: drive, level: level) {
            arguments += args
        } else {
            print("  \(UI.dim(UI.t(RightsLevel.notTakenMessage(drive, level: level))))")
        }
        // notices on the phone (V-6): only with an address on this machine and an AI that can call `rb melden`
        var environment: [String: String] = [:]
        if let address = PhoneNotice.address() {
            if let rb = HostInfo.executablePath(), let args = PhoneNotice.arguments(for: drive, rb: rb) {
                environment = PhoneNotice.environment(drive: drive, project: project, item: item)
                if let id = environment[PhoneNotice.idVariable], let file = PhoneNotice.timerFile(id: id) {
                    PhoneNotice.writeTimer(file, Date())
                }
                arguments += args
                print("  \(UI.dim(UI.t("Meldung aufs Handy, wenn \(drive.label) länger gearbeitet hat und wartet (\(PhoneNotice.shownAddress(address))).")))")
            } else {
                print("  \(UI.dim(UI.t("Meldungen aufs Handy gibt es mit \(drive.label) hier nicht.")))")
            }
        }
        return (arguments, environment)
    }

    /// After a start with a model that ended with an error (a one-time answer, or a session within 5 seconds): the AI
    /// may not know the model. Said after the AI's own message; there is no second try.
    static func hintIfModelRejected(ctx: CLIContext, role: DriveRole, drive: DriveName, project: String,
                                    model: (model: ModelName?, source: ModelSource), interactive: Bool, exitCode: Int32,
                                    since start: Date) {
        guard let name = model.model,
              DriveMessages.mayHaveRejectedModel(modelGiven: true, interactive: interactive, exitCode: exitCode,
                                                 seconds: Date().timeIntervalSince(start)) else { return }
        // the command in the hint writes for the role's AI unless it names `--ki` – in the project only when it says -p
        let inProject: Bool
        if case .project = model.source { inProject = true } else { inProject = false }
        let roleDrive = DriveName.of(role, in: ctx.pool.drives(project: inProject ? project : nil).config).slug
        Console.flush()
        UI.errHint(UI.t(DriveMessages.modelMayBeUnknown(drive: drive, model: name, role: role, source: model.source,
                                                        project: project, roleDrive: roleDrive)))
    }

    /// `driveDefault`: start with the AI's own model even when one is stored (the cockpit's model field left empty).
    /// `askIfOthersWork`: before starting on an item someone else last built on, ask „… Trotzdem starten? [j/N]“
    /// (the cockpit asked in its bottom line already and passes false).
    /// `resumeID`: continue this earlier session of the item (`rb weiter`); without it, a start on an item whose last
    /// session here ran with the same AI asks first whether to continue it (`SessionResume`).
    static func launchAI(ctx: CLIContext, project: ProjectEntry, explicitDrive: DriveKind? = nil, itemRef: String? = nil,
                         askForItem: Bool = true, model explicitModel: ModelName? = nil, driveDefault: Bool = false,
                         askIfOthersWork: Bool = true, resumeID: String? = nil) -> Int32 {
        guard let cwd = localFolder(ctx, project) else { return 1 }
        let drives = ctx.pool.drives(project: project.name)
        // a named AI (`rb codex`) goes first; otherwise the project's entry must be usable before anything is asked
        if explicitDrive == nil, !projectDriveUsable(drives, role: .bauen) { return 1 }
        let installed = AIRunner.installedDrives()
        guard !installed.isEmpty else {
            UI.err("Keine KI-CLI (claude, codex, agy, copilot) gefunden.")
            return 1
        }

        let chosenKind: DriveKind
        if let explicitDrive {
            chosenKind = explicitDrive
        } else {
            switch pickDrive(installed: installed, preferred: drives.config.develop,
                             title: "Mit welcher KI möchtest du in \(UI.t(project.name)) arbeiten?") {
            case .chosen(let kind): chosenKind = kind
            case .cancelled: return 0
            case .invalid: return 2
            }
        }
        guard installed.contains(chosenKind) else {
            UI.err("\(chosenKind.label) (`\(chosenKind.binaryName)`) ist auf diesem Rechner nicht installiert.")
            return 1
        }
        // the model follows the AI that really runs
        let driveName = DriveName(chosenKind)
        guard let model = startModel(ctx: ctx, role: .bauen, drive: driveName, project: project.name, explicit: explicitModel,
                                     driveDefault: driveDefault)
        else { return 1 }
        let driveSource = explicitDrive == nil && chosenKind == drives.config.develop ? drives.sources[.bauen] : nil

        let items = ctx.pool.loadItems(project: project.name).filter { !$0.isDiscarded }
        var selectedItem: WorkItem?
        var freePrompt: String?
        // An item reference must hit exactly one item; anything else that isn't shaped like `V-3` is a free task.
        func take(_ input: String, from list: [WorkItem]) -> Bool {
            switch ctx.pool.lookupItem(input, in: list) {
            case .found(let hit): selectedItem = hit
            case .notFound where !TaskPool.looksLikeItemRef(input): freePrompt = input
            default: return resolveItem(ctx, input, in: list, places: [project.name], command: explicitDrive?.cliSlug ?? "start") != nil
            }
            return true
        }
        if let itemRef {
            guard take(itemRef, from: items) else { return 1 }
        } else if askForItem {
            let open = items.filter { $0.stage != .done }
            if !open.isEmpty {
                let pick = UI.ask("Vorhaben oder Auftrag (z. B. \(UI.t(open[0].tag)), Enter für frei)")
                if !pick.isEmpty {
                    guard take(pick, from: open) else { return 1 }
                }
            }
        }

        ctx.pool.syncBacklogFile(project: project, projectsDir: ctx.config.projectsDir)

        var prompt: String? = freePrompt
        // Remembered so a start that fails can take back the stage and the session note.
        var stageBefore: Stage?
        var sessionNoteID: String?
        // a session of this item that ran here with the same AI: continue it? (end of input: no – start new)
        var session: SessionResume.Start = .fresh
        if let resumeID {
            session = .resume(resumeID)
        } else if let picked = selectedItem, let last = SessionResume.last(of: picked, machine: ctx.config.machineName),
                  last.drive == chosenKind {
            if UI.confirm(UI.t(SessionResume.question(last)), defaultYes: true, onEOF: false) { session = .resume(last.id) }
        }
        if selectedItem != nil, session == .fresh { session = SessionResume.freshStart(for: chosenKind) }
        // the Relaybox-Dienst builds it: only after a clear „ja“ – end of input is „no“
        if askIfOthersWork, let picked = selectedItem, let question = DienstState.of(picked).startAnywayQuestion(tag: picked.tag) {
            guard UI.confirm(UI.t(question), defaultYes: false, onEOF: false) else {
                UI.info("Nicht gestartet – \(picked.tag) bleibt, wie es ist.")
                return 1
            }
        }
        // someone else builds on it (shared backlog): only after a clear „ja“ – end of input is „no“
        if askIfOthersWork, let picked = selectedItem, picked.workingAuthor != nil,
           let question = picked.startAnywayQuestion(me: ctx.pool.author(of: project.name)) {
            guard UI.confirm(UI.t(question), defaultYes: false, onEOF: false) else {
                UI.info("Nicht gestartet – \(picked.tag) bleibt, wie es ist.")
                return 1
            }
        }
        if let picked = selectedItem {
            let note = WorkItem.sessionNote(drive: chosenKind, machine: ctx.config.machineName,
                                            model: passedModel(model.model, to: chosenKind),
                                            startCommit: GitSync.startCommit(in: cwd),
                                            sessionID: SessionResume.knownID(session))
            stageBefore = picked.stage
            sessionNoteID = note.id
            // A pool that can't be written (moved away, file not readable) would lose the session's state: stop first.
            let item: WorkItem
            do {
                item = try ctx.pool.update(id: picked.id, project: picked.project) {
                    $0.stage = .build
                    $0.notes.append(note)
                } ?? picked
            } catch {
                UI.err("\(picked.tag): \(UI.t(error.localizedDescription))")
                return 1
            }
            selectedItem = item

            // a continued session knows the task already
            if case .resume = session { prompt = nil } else { prompt = BuildPrompt.text(item: item, unattended: false) }
        } else if let fp = freePrompt, !fp.isEmpty {
            prompt = BuildPrompt.freeText(fp)
        }

        let resuming: Bool
        if case .resume = session { resuming = true } else { resuming = false }
        UI.header(resuming ? "Setze \(chosenKind.label) fort" : "Starte \(chosenKind.label)", subtitle: UI.t("\(project.name) · \(cwd)"))
        if let item = selectedItem { UI.info("Vorhaben: \(item.tag) – \(UI.t(item.title))") }
        printStartLines(role: .bauen, drive: driveName, driveSource: driveSource, project: project.name, model: model)
        let extra = startExtras(ctx: ctx, role: .bauen, drive: chosenKind, project: project.name, item: selectedItem)
        print("  \(UI.dim("Nach dem Beenden landest du automatisch wieder in rb."))")
        print()

        let started = Date()
        let code = AIRunner.launchInteractive(drive: chosenKind, cwd: cwd, initialPrompt: prompt, model: model.model,
                                              session: session, extra: extra.arguments, environment: extra.environment)
        hintIfModelRejected(ctx: ctx, role: .bauen, drive: driveName, project: project.name, model: model, interactive: true,
                            exitCode: code, since: started)
        print()

        // 126/127: the AI never ran – nothing was built, so the item goes back to how it was.
        if code == 126 || code == 127 {
            if let item = selectedItem {
                var restored = true
                if let stageBefore, let sessionNoteID {
                    do {
                        _ = try ctx.pool.update(id: item.id, project: item.project) {
                            $0.notes.removeAll { $0.id == sessionNoteID }
                            $0.stage = stageBefore
                        }
                    } catch {
                        restored = false
                        UI.err("\(chosenKind.label) konnte nicht gestartet werden – \(item.tag) ließ sich nicht zurücksetzen: "
                            + UI.t(error.localizedDescription))
                    }
                }
                ctx.pool.syncBacklogFile(project: project, projectsDir: ctx.config.projectsDir)
                if restored { UI.err("\(chosenKind.label) konnte nicht gestartet werden – \(item.tag) bleibt unverändert.") }
            } else {
                UI.err("\(chosenKind.label) konnte nicht gestartet werden.")
            }
            return code
        }

        // the ID of a new codex/agy session is learned from the AI's own files afterwards
        if let item = selectedItem, session == .fresh, let sessionNoteID,
           let id = SessionResume.discover(drive: chosenKind, cwd: cwd, since: started) {
            _ = try? ctx.pool.update(id: item.id, project: item.project) { updated in
                if let i = updated.notes.firstIndex(where: { $0.id == sessionNoteID }) {
                    updated.notes[i] = updated.notes[i].addingSessionID(id)
                }
            }
        }

        if let item = selectedItem {
            let dirty = GitSync.gitDirtyCount(in: cwd)
            if dirty > 0 {
                UI.warn("Im Arbeitsordner liegen noch \(dirty) uncommittete Dateien.")
                if UI.confirm("Änderungen jetzt lokal committen (`\(item.tag): \(UI.t(item.title))`)?", defaultYes: true) {
                    GitSync.stageAllExceptBacklog(in: cwd)
                    let cm = GitSync.runGit(["commit", "-m", "\(item.tag): \(item.title)"], cwd: cwd)
                    if cm.ok { UI.ok("Lokal committet.") }
                    else { UI.warn("Commit fehlgeschlagen: \(UI.t(cm.stderr.trimmingCharacters(in: .whitespacesAndNewlines)))") }
                }
            }
            print()
            print("  \(UI.bold("\(item.tag) (\(UI.t(item.title))) – wie weiter?"))")
            print("  \(UI.cyan("[1]")) Fertig gebaut – \(UI.yellow("noch ungeprüft")) \(UI.dim("(Standard · Enter)"))")
            print("  \(UI.cyan("[2]")) Jetzt mit Zweit-KI prüfen & übernehmen")
            print("  \(UI.cyan("[3]")) Noch in Arbeit lassen")
            // No answer possible (end of input): leave the item in progress rather than marking it built.
            let next = UI.ask("Auswahl", defaultValue: "1", eofValue: "3").lowercased()
            if next == "2" {
                return reviewAndMerge(ctx: ctx, project: project, itemRef: item.tag, autoMergeFlag: false, reviewerOverride: nil, developedWithOverride: nil,
                                      sessionDrive: chosenKind, sessionModel: passedModel(model.model, to: chosenKind)?.value)
            } else if next != "3" {
                // The session may have run for hours: re-read the item so changes made meanwhile aren't lost.
                let note = ItemNote(machine: ctx.config.machineName, text: "[ungeprueft] Fertig gebaut mit \(chosenKind.label) – wartet auf Zweit-KI-Prüfung")
                do {
                    _ = try ctx.pool.update(id: item.id, project: item.project) { $0.notes.append(note) }
                } catch {
                    UI.err("\(item.tag): nicht als fertig markiert – \(UI.t(error.localizedDescription))")
                    return 1
                }
                ctx.pool.syncBacklogFile(project: project, projectsDir: ctx.config.projectsDir)
                UI.ok("\(item.tag) als fertig (ungeprüft) markiert.")
            }
        }
        return code
    }

    /// `rb weiter <V-Nr>`: continue the item's last session on this machine with the AI it ran with (`SessionResume`).
    static func resumeAI(ctx: CLIContext, project: ProjectEntry, ref: String, model: ModelName?) -> Int32 {
        let items = ctx.pool.loadItems(project: project.name).filter { !$0.isDiscarded }
        guard let item = resolveItem(ctx, ref, in: items, places: [project.name], command: "weiter") else { return 1 }
        guard let last = SessionResume.last(of: item, machine: ctx.config.machineName) else {
            UI.err(UI.t(SessionResume.nothingToResume(tag: item.tag)))
            return 1
        }
        return launchAI(ctx: ctx, project: project, explicitDrive: last.drive, itemRef: item.tag, askForItem: false,
                        model: model, resumeID: last.id)
    }

    /// `rb verbrauch`: what is left of the AI subscriptions, as the AIs on this machine say it (`QuotaUsage`).
    static func usageCommand(ctx: CLIContext) -> Int32 {
        let installed = AIRunner.installedDrives()
        UI.header("Verbrauch der KI-Abos", subtitle: "was die KIs auf diesem Rechner selbst melden")
        guard !installed.isEmpty else {
            UI.err("Keine KI-CLI (claude, codex, agy, copilot) gefunden.")
            return 1
        }
        let quotas = QuotaUsage.all(installed: installed)
        for drive in installed {
            let reports = quotas[drive] ?? []
            guard !reports.isEmpty else {
                print("  \(UI.pad(UI.bold(drive.label), to: 24)) \(UI.dim(UI.t(QuotaUsage.unavailable(drive))))")
                continue
            }
            for (i, report) in reports.enumerated() {
                let name = i == 0 ? UI.bold(drive.label) : ""
                let group = report.group.map { UI.dim("\(UI.t($0)): ") } ?? ""
                let text = UI.t(QuotaUsage.line(report))
                let low = (report.lowestLeft ?? 100) < 20
                print("  \(UI.pad(name, to: 24)) \(group)\(low ? UI.yellow(text) : text)")
            }
        }
        print()
        return 0
    }

    /// `rb meldungen [an <Adresse> | aus | test]`: the address on this machine notices go to (`PhoneNotice`).
    static func noticesCommand(args: [String]) -> Int32 {
        let words = CLIArguments.positionals(args)
        let configured = PhoneNotice.address()
        switch words.first?.lowercased() {
        case nil:
            UI.header("Meldungen aufs Handy", subtitle: "wenn eine KI-Sitzung länger gearbeitet hat und auf dich wartet")
            if let configured {
                UI.ok("An: \(PhoneNotice.shownAddress(configured)) (nur auf diesem Rechner)")
            } else {
                UI.info("Aus. Einschalten: rb meldungen an <Adresse>  (z. B. ein ntfy-Thema: https://ntfy.sh/<geheimes-thema>)")
            }
            print("  \(UI.dim("Mit Claude Code und Codex; nur Schritte ab einer Minute melden sich. Unter Windows noch nicht."))")
            print("  \(UI.dim("Gesendet werden nur KI, Projekt und Vorhaben – nichts aus der Sitzung."))")
            print()
            return 0
        case "an"?, "on"?:
            guard words.count == 2, PhoneNotice.isValidAddress(words[1]) else {
                UI.err("Nutzung: rb meldungen an <https://…>  (eine Adresse ohne Leerzeichen und Anführungszeichen)")
                return 2
            }
            do {
                try RelayboxConfig.setFileValue(PhoneNotice.configKey, words[1].trimmingCharacters(in: .whitespaces))
            } catch {
                UI.err(UI.t(error.localizedDescription))
                return 1
            }
            UI.ok("Meldungen gehen ab dem nächsten KI-Start an \(PhoneNotice.shownAddress(words[1])). Ausprobieren: rb meldungen test")
            return 0
        case "aus"?, "off"?:
            do {
                try RelayboxConfig.setFileValue(PhoneNotice.configKey, nil)
            } catch {
                UI.err(UI.t(error.localizedDescription))
                return 1
            }
            UI.ok("Meldungen aufs Handy sind aus.")
            return 0
        case "test"?:
            guard let configured else {
                UI.err("Noch keine Adresse eingetragen: rb meldungen an <Adresse>")
                return 1
            }
            let (title, body) = PhoneNotice.message(.fertig, drive: DriveKind.claude.cliSlug, subject: "Probe aus rb")
            guard PhoneNotice.send(address: configured, title: title, body: body) else {
                UI.err("Die Meldung kam nicht an \(PhoneNotice.shownAddress(configured)) (Adresse, Netz, curl?).")
                return 1
            }
            UI.ok("Probe-Meldung gesendet.")
            return 0
        default:
            UI.err("Nutzung: rb meldungen [an <Adresse> | aus | test]")
            return 2
        }
    }

    // MARK: - Release (Pure AI-Session Handoff)

    static func releaseWithAI(ctx: CLIContext, project: ProjectEntry, versionHint: String? = nil, explicitDrive: DriveKind? = nil,
                              model explicitModel: ModelName? = nil, driveDefault: Bool = false) -> Int32 {
        guard let cwd = localFolder(ctx, project) else { return 1 }
        let drives = ctx.pool.drives(project: project.name)
        if explicitDrive == nil, !projectDriveUsable(drives, role: .bauen) { return 1 }
        let installed = AIRunner.installedDrives()
        guard !installed.isEmpty else {
            UI.err("Keine KI-CLI gefunden.")
            return 1
        }
        let chosen: DriveKind
        if let explicitDrive {
            chosen = explicitDrive
        } else {
            switch pickDrive(installed: installed, preferred: drives.config.develop,
                             title: "Mit welcher KI möchtest du eine neue Fassung von \(UI.t(project.name)) veröffentlichen?") {
            case .chosen(let kind): chosen = kind
            case .cancelled: return 0
            case .invalid: return 2
            }
        }
        let driveName = DriveName(chosen)
        guard let model = startModel(ctx: ctx, role: .bauen, drive: driveName, project: project.name, explicit: explicitModel,
                                     driveDefault: driveDefault)
        else { return 1 }
        let driveSource = explicitDrive == nil && chosen == drives.config.develop ? drives.sources[.bauen] : nil

        ctx.pool.syncBacklogFile(project: project, projectsDir: ctx.config.projectsDir)
        let ver = versionHint?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let verText = ver.isEmpty ? "" : " (Zielversion: \(ver))"
        let prompt = """
        Veröffentliche eine neue Fassung von \(project.name)\(verText).
        Prüfe zuerst den Git-Stand, die Tests, die Änderungsliste und die Projekt-Dokumentation (z. B. Release-Skripte, GitHub Releases, App Store / TestFlight / Webseite) und führe den gesamten Release-Prozess in dieser Sitzung mit mir durch.
        Relaybox führt keine eigenen Release-Schritte aus – du übernimmst alles.
        Das aktuelle Projekt-Backlog findest du in `.relaybox/backlog.md`.
        """
        UI.header("Neue Fassung veröffentlichen · \(chosen.label)", subtitle: UI.t("\(project.name) · \(cwd)"))
        printStartLines(role: .bauen, drive: driveName, driveSource: driveSource, project: project.name, model: model)
        print("  \(UI.dim("Die KI übernimmt den gesamten Release-Prozess. Danach landest du wieder in rb."))")
        print()
        let extra = startExtras(ctx: ctx, role: .bauen, drive: chosen, project: project.name)
        let started = Date()
        let code = AIRunner.launchInteractive(drive: chosen, cwd: cwd, initialPrompt: prompt, model: model.model,
                                              extra: extra.arguments, environment: extra.environment)
        hintIfModelRejected(ctx: ctx, role: .bauen, drive: driveName, project: project.name, model: model, interactive: true,
                            exitCode: code, since: started)
        return code
    }

    // MARK: - Propose Ideas / Elaborate / Cross-AI Review / Design & Assets

    static func proposeIdeas(ctx: CLIContext, project: ProjectEntry, driveOverride: DriveKind? = nil,
                             model explicitModel: ModelName? = nil) -> Int32 {
        guard let cwd = localFolder(ctx, project) else { return 1 }
        let drives = ctx.pool.drives(project: project.name)
        if driveOverride == nil, !projectDriveUsable(drives, role: .planen) { return 1 }
        let drive = driveOverride ?? drives.config.plan
        let driveName = DriveName(drive)
        guard let model = startModel(ctx: ctx, role: .planen, drive: driveName, project: project.name, explicit: explicitModel)
        else { return 1 }
        ctx.pool.syncBacklogFile(project: project, projectsDir: ctx.config.projectsDir)
        UI.header("Ideen vorschlagen · \(drive.label)", subtitle: UI.t(project.name))
        printStartLines(role: .planen, drive: driveName, driveSource: driveOverride == nil ? drives.sources[.planen] : nil,
                        project: project.name, model: model)
        let prompt = """
        Sieh dir dieses Projekt und das offene Backlog in `.relaybox/backlog.md` an.
        Schlage 4 konkrete, sinnvolle Ideen oder Verbesserungen für das Backlog vor (auf Deutsch, Alltagssprache) und besprich mit mir, welche wir anlegen wollen.
        Für jede bestätigte Idee lege sie direkt per `rb neu "<Titel>" -d "<Beschreibung>"` an.
        """
        // a shared backlog: what the AI proposes reaches the others only after asking (the `rb neu` inside don't carry)
        let shared = SharedBacklog.status(project: project.name, pool: ctx.pool).isShared
        let before = shared ? Set(ctx.pool.scanItems(project: project.name).items.map(\.id)) : []
        let extra = startExtras(ctx: ctx, role: .planen, drive: drive, project: project.name)
        let started = Date()
        let code = AIRunner.launchInteractive(drive: drive, cwd: cwd, initialPrompt: prompt, model: model.model, extra: extra.arguments,
                                              environment: extra.environment.merging(shared ? [SharedBacklog.holdBackVariable: "1"] : [:]) { _, new in new })
        hintIfModelRejected(ctx: ctx, role: .planen, drive: driveName, project: project.name, model: model, interactive: true,
                            exitCode: code, since: started)
        if shared { askBeforeCarryingProposals(ctx: ctx, project: project, before: before) }
        return code
    }

    /// After `rb vorschlagen` in a shared project: „<n> vorgeschlagene Ideen ins gemeinsame Backlog übertragen?“
    /// (end of input = no). Yes: they go with the carrying at the end of the call. No: they move to the private inbox –
    /// never deleted (paid AI output).
    static func askBeforeCarryingProposals(ctx: CLIContext, project: ProjectEntry, before: Set<String>) {
        let fresh = ctx.pool.scanItems(project: project.name).items.filter { !before.contains($0.id) }
        guard !fresh.isEmpty else { return }
        print()
        if UI.confirmAnswer(SharedBacklog.proposalsQuestion(count: fresh.count), defaultYes: true) == true { return }
        print()
        var moved = 0
        for item in fresh {
            do {
                if try ctx.pool.moveItem(id: item.id, from: project.name, to: nil) != nil { moved += 1 }
            } catch {
                UI.warn(UI.t("\(item.tag) ließ sich nicht in den Eingang legen: \(error.localizedDescription)"))
            }
        }
        ctx.pool.syncBacklogFile(project: project, projectsDir: ctx.config.projectsDir)
        if moved > 0 { UI.info(UI.t(SharedBacklog.proposalsKeptMessage(count: moved))) }
    }

    static func elaborateItem(ctx: CLIContext, project: ProjectEntry, ref: String, driveOverride: DriveKind? = nil,
                              model explicitModel: ModelName? = nil) -> Int32 {
        let items = ctx.pool.loadItems(project: project.name).filter { !$0.isDiscarded }
        guard let item = resolveItem(ctx, ref, in: items, places: [project.name], command: "ausarbeiten") else { return 1 }
        guard let cwd = localFolder(ctx, project) else { return 1 }
        let drives = ctx.pool.drives(project: project.name)
        if driveOverride == nil, !projectDriveUsable(drives, role: .planen) { return 1 }
        let drive = driveOverride ?? drives.config.plan
        let driveName = DriveName(drive)
        guard let model = startModel(ctx: ctx, role: .planen, drive: driveName, project: project.name, explicit: explicitModel)
        else { return 1 }
        ctx.pool.syncBacklogFile(project: project, projectsDir: ctx.config.projectsDir)
        UI.header("Ausarbeiten & Splitten · \(item.tag)", subtitle: "\(UI.t(project.name)) · \(drive.label)")
        printStartLines(role: .planen, drive: driveName, driveSource: driveOverride == nil ? drives.sources[.planen] : nil,
                        project: project.name, model: model)
        let prompt = """
        Arbeite Vorhaben \(item.tag) („\(item.title)“) gemeinsam mit mir aus.
        Bisherige Beschreibung: \(item.details.isEmpty ? "(leer)" : item.details)

        1. Prüfe kurz den relevanten Code im Projekt.
        2. Schlage klare Abnahmekriterien vor.
        3. Wenn das Vorhaben größer ist, schlage vor, es in ein Feature mit kleinen Einzelvorhaben aufzusplitten (und lege bestätigte Teilvorhaben per `rb neu` an).
        """
        let extra = startExtras(ctx: ctx, role: .planen, drive: drive, project: project.name)
        let started = Date()
        let code = AIRunner.launchInteractive(drive: drive, cwd: cwd, initialPrompt: prompt, model: model.model,
                                              extra: extra.arguments, environment: extra.environment)
        hintIfModelRejected(ctx: ctx, role: .planen, drive: driveName, project: project.name, model: model, interactive: true,
                            exitCode: code, since: started)
        return code
    }

    static func reviewAndMerge(
        ctx: CLIContext,
        project: ProjectEntry,
        itemRef: String?,
        autoMergeFlag: Bool,
        reviewerOverride: DriveKind?,
        developedWithOverride: DriveKind?,
        sessionDrive: DriveKind? = nil,
        sessionModel: String? = nil,
        model explicitModel: ModelName? = nil
    ) -> Int32 {
        // the project's AIs: the assumed builder when nothing is recorded, and the reviewer
        let drives = ctx.pool.drives(project: project.name)
        let items = ctx.pool.loadItems(project: project.name).filter { !$0.isDiscarded }
        var targetItem: WorkItem?
        if let itemRef {
            guard let hit = resolveItem(ctx, itemRef, in: items, places: [project.name], command: "pruefen") else { return 1 }
            targetItem = hit
        }
        if reviewerOverride == .copilot {
            UI.err(copilotCannotReview)
            return 2
        }
        // with nothing recorded, the project's builder is assumed: an AI the project enters for Bauen that can't be used
        // is never replaced silently by the one for all projects (that would also measure the reviewer against it)
        if developedWithOverride == nil, sessionDrive == nil, (targetItem?.developerSessions ?? []).isEmpty,
           let line = DriveMessages.invalidProjectDrive(drives, role: .bauen) {
            let call = (["rb pruefen"] + (targetItem.map { [$0.tag] } ?? []) + ["--entwickelt-mit <ki>"]).joined(separator: " ")
            UI.err(UI.t(line + " Oder sagen, wer gebaut hat: \(call)"))
            return 1
        }
        // every session (AI and model) since the last passed review counts – `--entwickelt-mit` replaces the list by one
        // AI; with nothing recorded, the project's builder is assumed
        let sessions = DriveRules.reviewedSessions(
            recorded: targetItem?.developerSessions ?? [], session: sessionDrive.map { DeveloperSession(drive: $0, model: sessionModel) },
            override: developedWithOverride, configured: drives.config.develop)
        var devDrives: [DriveKind] = []
        for s in sessions where !devDrives.contains(s.drive) { devDrives.append(s.drive) }
        // Copilot may have run any vendor's model: only the user can say whose work a reviewer would check – unless
        // Relaybox started it with a model of a clear vendor
        let askVendor = {
            let subject = targetItem.map { "\($0.tag) wurde" } ?? "Die letzten Änderungen wurden"
            let call = (["rb pruefen"] + (targetItem.map { [$0.tag] } ?? []) + ["--entwickelt-mit claude|codex|agy"]).joined(separator: " ")
            UI.err("\(subject) mit GitHub Copilot gebaut. Copilot kann mit Modellen mehrerer Hersteller laufen – bitte angeben, welcher Hersteller gebaut hat: \(call)")
        }
        var confirmedCopilotFamily: DriveRules.ProviderFamily?
        switch DriveRules.copilotCheck(sessions) {
        case .none, .cautious:
            break
        case .needsVendor:
            askVendor()
            return 2
        case .confirm(let models, let family):
            // without a terminal (--auto, end of input) the cautious set counts: the model may have been switched (/model)
            if !autoMergeFlag {
                let names = models.map { "„\(UI.t($0))“" }.joined(separator: ", ")
                let question = "Gebaut mit GitHub Copilot, gestartet mit dem \(models.count == 1 ? "Modell" : "Modellen") \(names) (\(family.label)). Wurde das Modell in der Sitzung gewechselt?"
                switch UI.confirmAnswer(question, defaultYes: false) {
                case false?: confirmedCopilotFamily = family
                case true?:
                    askVendor()
                    return 2
                case nil: break
                }
            }
        }
        func sessionLabel(_ s: DeveloperSession) -> String {
            guard s.drive == .copilot, let model = s.model else { return s.drive.label }
            return "\(s.drive.label) (Modell \(model))"
        }
        let devSlugs = devDrives.map(\.cliSlug).joined(separator: ", ")
        let devLabels = devDrives.map(\.label).joined(separator: ", ")

        // what is installed here, and how (Windows: real program or script link) – the reviewer must take a prompt
        let tools = AIRunner.foundTools()
        // without a named reviewer the project's entry must be usable before one is chosen
        if reviewerOverride == nil, !projectDriveUsable(drives, role: .pruefen) { return 1 }
        // the model each AI would review with: Antigravity with a Claude model doesn't review Claude's work
        let storedModels = ctx.pool.loadOrganization().models
        let reviewerModels: (DriveKind) -> String? = { kind in
            ModelChoice.resolve(role: .pruefen, drive: DriveName(kind).slug, project: project.name, explicit: explicitModel,
                                settings: storedModels).model?.value
        }
        let reviewer: DriveKind
        switch ReviewRun.chooseReviewer(developerSessions: sessions, configured: drives.config.review, installed: tools,
                                        explicit: reviewerOverride, confirmedCopilotFamily: confirmedCopilotFamily,
                                        reviewerModels: reviewerModels) {
        case .success(let chosen):
            reviewer = chosen
            // the project's reviewer gave way only because of its model: say why another one checks
            if reviewerOverride == nil, chosen != drives.config.review,
               let why = DriveRules.reviewerModelProblem(reviewer: drives.config.review, model: reviewerModels(drives.config.review),
                                                        sessions: sessions, confirmedCopilotFamily: confirmedCopilotFamily) {
                print("  \(UI.dim(why + " Es prüft \(chosen.label)."))")
            }
        case .failure(let problem):
            switch problem {
            case .copilotCannotReview:
                UI.err(copilotCannotReview)
            case .crossReviewViolated(let explicit, let blocking, let allowed, let copilotUnclear):
                var builders: [String] = []
                for s in blocking where !builders.contains(sessionLabel(s)) { builders.append(sessionLabel(s)) }
                let names = builders.joined(separator: ", ")
                let allowedText = allowed.isEmpty ? "keine" : allowed.map(\.cliSlug).joined(separator: ", ")
                if copilotUnclear {
                    UI.err("Kreuz-Prüfung verletzt: \(explicit.label) darf Arbeit von \(names) nicht prüfen – Copilot kann mit Modellen mehrerer Hersteller laufen. Erlaubt: \(allowedText)")
                } else {
                    UI.err("Kreuz-Prüfung verletzt: \(explicit.label) gehört zum selben Hersteller wie \(names). Erlaubt: \(allowedText)")
                }
            case .modelOfBuilderVendor(_, let message):
                UI.err(message)
                UI.errHint("Für Antigravity ein Gemini-Modell eintragen (rb antriebe modelle) oder eine andere Prüf-KI wählen (--mit).")
            case .scriptOnly(_, let message):
                // a reviewer found here only as a script link (Windows .cmd/.bat) can't take the prompt
                UI.err(UI.t(message))
            case .noneCanTakePrompt(let scriptOnly):
                let said = AIRunner.noReviewerCanTakePromptMessage(scriptOnly: scriptOnly)
                UI.err(UI.t(said.message))
                UI.errHint(UI.t(said.hint))
            case .noneAllowed:
                let subject = targetItem.map { "Für \($0.tag)" } ?? "Für die letzten Änderungen"
                let call = (["rb pruefen"] + (targetItem.map { [$0.tag] } ?? []) + ["--entwickelt-mit <ki>"]).joined(separator: " ")
                UI.err("\(subject) gibt es keinen zulässigen Prüfer: daran haben \(devLabels) gebaut. Kreuz-Prüfung braucht einen anderen Hersteller. Wenn nur der letzte Stand zählt: \(call)")
            case .notInstalled(let chosen, let others):
                // the project folder is looked for first (its sentence comes before this one)
                guard localFolder(ctx, project) != nil else { return 1 }
                UI.err(notInstalledMessage(chosen, others: others, item: targetItem, developedWithOverride: developedWithOverride))
            }
            return problem.exitCode
        }

        guard let cwd = localFolder(ctx, project) else { return 1 }
        // the verdict goes into the pool: when it can't be written there, don't spend a review on it
        if let item = targetItem, let problem = ctx.pool.writeProblem() {
            UI.err("\(item.tag): \(UI.t(problem))")
            return 1
        }
        // the model follows the reviewer that really runs
        let reviewerName = DriveName(reviewer)
        guard let model = startModel(ctx: ctx, role: .pruefen, drive: reviewerName, project: project.name, explicit: explicitModel)
        else { return 1 }
        if let problem = DriveRules.reviewerModelProblem(reviewer: reviewer, model: model.model?.value, sessions: sessions,
                                                         confirmedCopilotFamily: confirmedCopilotFamily) {
            UI.err(problem)
            return 2
        }
        let reviewerSource = reviewerOverride == nil && reviewer == drives.config.review ? drives.sources[.pruefen] : nil
        // the two switches are the same for all projects
        let autoMerge = autoMergeFlag || drives.config.autoMergeAfterGreenReview
        UI.header("Zweit-KI-Prüfung · \(reviewer.label)", subtitle: "\(UI.t(project.name)) · entwickelt mit \(devSlugs)")
        UI.info("\(reviewer.label) prüft jetzt die letzten Änderungen. Das kann einige Minuten dauern – der Bericht erscheint am Ende. Abbrechen: Ctrl-C")
        let mayRunCommands = drives.config.reviewMayRunCommands
        print("  \(UI.dim("• " + reviewRightsLine(reviewer: reviewer, mayRunCommands: mayRunCommands)))")
        printStartLines(role: .pruefen, drive: reviewerName, driveSource: reviewerSource, project: project.name, model: model)
        // the reviewer's report only comes at the end: say so now, even when the output goes into a pipe
        Console.flush()

        let started = Date()
        let report = ReviewRun.run(item: targetItem, folder: cwd, reviewer: reviewer, developedWith: devDrives,
                                   model: model.model, allowCommands: mayRunCommands)
        let unchanged = targetItem.map { " \($0.tag) bleibt unverändert." } ?? ""
        switch report.outcome {
        case .notRun(.interrupted):
            print()
            UI.err("Prüfung abgebrochen.\(unchanged)")
            return 130
        case .notRun(.notInstalled):
            // it was there a moment ago (`chooseReviewer`)
            UI.err(notInstalledMessage(reviewer, others: [], item: targetItem, developedWithOverride: developedWithOverride))
            return 1
        default:
            break
        }
        print()
        print(UI.tb(report.output))
        print()

        let passed: Bool
        switch report.outcome {
        case .notRun(.failed(let exitCode, let stderrLine)):
            // A crashed, missing or logged-out reviewer gives no verdict: leave the item exactly as it is.
            let firstError = stderrLine.map { " " + UI.t($0) } ?? ""
            UI.err("Prüfung nicht durchgeführt: \(reviewer.label) ist nicht sauber durchgelaufen (Code \(exitCode)).\(firstError)")
            hintIfModelRejected(ctx: ctx, role: .pruefen, drive: reviewerName, project: project.name, model: model, interactive: false,
                                exitCode: exitCode, since: started)
            return 1
        // A reviewer may silently work in another project (agy in a folder it hasn't been allowed into yet):
        // its verdict would then be about that project. It only counts when it names this project's folder.
        case .notRun(.noFolder):
            UI.err("Prüfung ohne Ergebnis: \(reviewer.label) hat seinen Arbeitsordner nicht genannt (Zeile „ORDNER: …“ fehlt).\(unchanged)")
            return 1
        case .notRun(.foreignFolder(let workFolder)):
            UI.err("Prüfung nicht durchgeführt: \(reviewer.label) hat nicht in diesem Projekt gearbeitet, sondern in \(UI.t(workFolder)).\(unchanged)")
            UI.errHint("\(reviewer.label) kennt diesen Ordner noch nicht: einmal `rb \(reviewer.cliSlug)` in diesem Projekt starten, den Ordner dort freigeben, die Sitzung beenden – dann nochmal prüfen.")
            return 1
        case .notRun(.interrupted), .notRun(.notInstalled):
            return 1 // said above
        case .notRun(.noVerdict):
            UI.err("Prüfung ohne Ergebnis: \(reviewer.label) hat keine Zeile „ERGEBNIS: OK“ oder „ERGEBNIS: ZURUECK“ geliefert.\(unchanged)")
            return 1
        case .passed:
            passed = true
        case .rejected:
            passed = false
        }
        // passed or rejected: there is a note
        guard let note = ReviewRun.note(for: report.outcome, reviewer: reviewer, model: model.model,
                                        machine: ctx.config.machineName) else { return 1 }

        if let item = targetItem {
            // The review may have taken a long time: write only the verdict onto a freshly read item.
            if passed {
                // Only --auto or the setting finish without asking; without a terminal (EOF) nothing is closed.
                let shouldFinish = autoMerge || UI.confirm("Prüfung bestanden – \(item.tag) jetzt als Fertig markieren?", defaultYes: true, onEOF: false)
                let updated: WorkItem?
                do {
                    updated = try ctx.pool.update(id: item.id, project: item.project) {
                        $0.notes.append(note)
                        if shouldFinish { $0.stage = .done }
                    }
                } catch {
                    UI.err("\(item.tag): Prüfung bestanden, aber nicht gespeichert – \(UI.t(error.localizedDescription))")
                    return 1
                }
                ctx.pool.syncBacklogFile(project: project, projectsDir: ctx.config.projectsDir)
                if shouldFinish {
                    UI.ok("\(item.tag): Zweitprüfung bestanden (\(reviewer.cliSlug)) – als Fertig markiert.")
                } else {
                    UI.ok("\(item.tag): Zweitprüfung bestanden (\(reviewer.cliSlug)).")
                    let stage = updated?.stage ?? item.stage
                    if stage != .done {
                        UI.info("\(item.tag) bleibt in „\(stage.label)“ – abschließen mit: rb fertig \(item.tag)")
                    }
                }
                // the documentation as this person set it for the project – it never changes the verdict or the exit code
                if let updated { DocCommands.offerAfterReview(ctx: ctx, project: project, item: updated) }
            } else {
                do {
                    _ = try ctx.pool.update(id: item.id, project: item.project) {
                        $0.stage = .build
                        $0.notes.append(note)
                    }
                } catch {
                    UI.err("\(item.tag): Zurückgegeben von \(reviewer.cliSlug), aber nicht gespeichert – \(UI.t(error.localizedDescription))")
                    return 1
                }
                ctx.pool.syncBacklogFile(project: project, projectsDir: ctx.config.projectsDir)
                UI.err("\(item.tag): Zurückgegeben von \(reviewer.cliSlug).")
            }
        } else {
            let unrecorded = "Nichts im Backlog vermerkt – mit V-Nr aufrufen, um das Ergebnis am Vorhaben festzuhalten."
            if passed {
                UI.ok("Prüfung bestanden (\(reviewer.cliSlug)). \(unrecorded)")
            } else {
                UI.err("Prüfung: zurückgegeben (\(reviewer.cliSlug)). \(unrecorded)")
            }
        }
        return passed ? 0 : 1
    }

    /// „<KI> (`<Programm>`) ist auf diesem Rechner nicht installiert.“ – with the call for another reviewer when `others`
    /// (allowed, installed, able to take the prompt) isn't empty.
    static func notInstalledMessage(_ reviewer: DriveKind, others: [DriveKind], item: WorkItem?,
                                    developedWithOverride: DriveKind?) -> String {
        var msg = "\(reviewer.label) (`\(reviewer.binaryName)`) ist auf diesem Rechner nicht installiert."
        if !others.isEmpty {
            var call = ["rb pruefen"]
            if let tag = item?.tag { call.append(tag) }
            if let dev = developedWithOverride { call.append("--entwickelt-mit \(dev.cliSlug)") }
            call.append("--mit \(others.map(\.cliSlug).joined(separator: "|"))")
            msg += " Andere Prüf-KI wählen: \(call.joined(separator: " "))"
        }
        return msg
    }

    /// What the reviewer may do in the project folder, as `rb pruefen` says it under its header.
    static func reviewRightsLine(reviewer: DriveKind, mayRunCommands: Bool) -> String {
        guard AIRunner.controlsCommandRights(reviewer) else {
            return "Ob \(reviewer.label) hier Tests ausführen darf, bestimmt dessen eigene Einstellung."
        }
        return mayRunCommands
            ? "Die Prüf-KI darf im Projektordner Befehle ausführen (für Tests). Abschalten: rb antriebe setzen pruef-befehle aus"
            : "Die Prüf-KI liest nur – Tests führt sie nicht aus. Einschalten: rb antriebe setzen pruef-befehle an"
    }

    static let copilotCannotReview = DriveRules.copilotCannotReview

    static func runDesign(ctx: CLIContext, project: ProjectEntry, ref: String, driveOverride: DesignDrive?,
                          model explicitModel: ModelName? = nil) -> Int32 {
        let drives = ctx.pool.drives(project: project.name)
        if driveOverride == nil, !projectDriveUsable(drives, role: .design) { return 1 }
        let drive = driveOverride ?? drives.config.effectiveDesign
        let driveName = DriveName(drive)
        let items = ctx.pool.loadItems(project: project.name).filter { !$0.isDiscarded }
        var item: WorkItem?
        switch ctx.pool.lookupItem(ref, in: items) {
        case .found(let hit): item = hit
        case .notFound where !TaskPool.looksLikeItemRef(ref): item = nil  // free description
        default: guard resolveItem(ctx, ref, in: items, places: [project.name], command: "design") != nil else { return 1 }
        }
        guard let cwd = localFolder(ctx, project) else { return 1 }
        guard let model = startModel(ctx: ctx, role: .design, drive: driveName, project: project.name, explicit: explicitModel)
        else { return 1 }
        UI.header("UI-Entwurf · \(drive.label)", subtitle: "\(UI.t(project.name)) · Claude Design, GPT oder Gemini")
        printStartLines(role: .design, drive: driveName, driveSource: driveOverride == nil ? drives.sources[.design] : nil,
                        project: project.name, model: model)
        guard prepareDesignSession(drive, image: false, cwd: cwd) else { return 1 }
        let subject = item.map { DesignDrive.subject(tag: $0.tag, title: $0.title, details: $0.details) } ?? ref
        let prompt = drive.firstPrompt(brief: drive.brief(for: subject))
        // In a design session the AI may also build what it designed: the item notes it like a build session, so the
        // cross review can't hand the work to the same vendor. A pool that can't be written stops here (as in launchAI).
        var sessionNoteID: String?
        if let picked = item {
            let note = WorkItem.designSessionNote(drive: drive, machine: ctx.config.machineName,
                                                  model: passedModel(model.model, to: drive.cli),
                                                  startCommit: GitSync.startCommit(in: cwd))
            do {
                _ = try ctx.pool.update(id: picked.id, project: picked.project) { $0.notes.append(note) }
            } catch {
                UI.err("\(picked.tag): \(UI.t(error.localizedDescription))")
                return 1
            }
            sessionNoteID = note.id
            ctx.pool.syncBacklogFile(project: project, projectsDir: ctx.config.projectsDir)
        }
        let extra = startExtras(ctx: ctx, role: .design, drive: drive.cli, project: project.name)
        let started = Date()
        let code = AIRunner.launchInteractive(drive: drive.cli, cwd: cwd, initialPrompt: prompt, model: model.model,
                                              extra: extra.arguments, environment: extra.environment)
        hintIfModelRejected(ctx: ctx, role: .design, drive: driveName, project: project.name, model: model, interactive: true,
                            exitCode: code, since: started)
        // 126/127: the AI never ran – nothing was designed or built, so the note goes again.
        if (code == 126 || code == 127), let picked = item, let sessionNoteID {
            do {
                _ = try ctx.pool.update(id: picked.id, project: picked.project) {
                    $0.notes.removeAll { $0.id == sessionNoteID }
                }
                ctx.pool.syncBacklogFile(project: project, projectsDir: ctx.config.projectsDir)
                UI.err("\(drive.label) konnte nicht gestartet werden – \(picked.tag) bleibt unverändert.")
            } catch {
                UI.err("\(drive.label) konnte nicht gestartet werden – \(picked.tag) ließ sich nicht zurücksetzen: "
                    + UI.t(error.localizedDescription))
            }
        }
        return code
    }

    static func runAsset(ctx: CLIContext, project: ProjectEntry, description: String, driveOverride: DesignDrive?,
                         model explicitModel: ModelName? = nil) -> Int32 {
        let drives = ctx.pool.drives(project: project.name)
        if driveOverride == nil, !projectDriveUsable(drives, role: .design) { return 1 }
        let drive = driveOverride ?? drives.config.effectiveDesign
        let driveName = DriveName(drive)
        guard let cwd = localFolder(ctx, project) else { return 1 }
        guard let model = startModel(ctx: ctx, role: .design, drive: driveName, project: project.name, explicit: explicitModel)
        else { return 1 }
        UI.header("Bild / Asset erstellen · \(drive.label)", subtitle: "\(UI.t(project.name)) · Claude Design, GPT oder Gemini")
        printStartLines(role: .design, drive: driveName, driveSource: driveOverride == nil ? drives.sources[.design] : nil,
                        project: project.name, model: model)
        guard prepareDesignSession(drive, image: true, cwd: cwd) else { return 1 }
        let prompt = drive.firstPrompt(brief: drive.imageBrief(description))
        let extra = startExtras(ctx: ctx, role: .design, drive: drive.cli, project: project.name)
        let started = Date()
        let code = AIRunner.launchInteractive(drive: drive.cli, cwd: cwd, initialPrompt: prompt, model: model.model,
                                              extra: extra.arguments, environment: extra.environment)
        hintIfModelRejected(ctx: ctx, role: .design, drive: driveName, project: project.name, model: model, interactive: true,
                            exitCode: code, since: started)
        return code
    }

    /// Before a Claude Design session: Claude Code must be there, new enough and signed in with a claude.ai account –
    /// otherwise nothing starts (false, the reason is said). Then the lines on where the design appears. GPT and
    /// Gemini need nothing of this. Asked in `cwd`, the project folder the session starts in: a project's own Claude
    /// settings (`.claude/settings.json`: an API key in `env`, an `apiKeyHelper`) count there.
    static func prepareDesignSession(_ drive: DesignDrive, image: Bool, cwd: String) -> Bool {
        guard drive == .claudeDesign else { return true }
        guard let bin = AIRunner.findBinary(DriveKind.claude.binaryName) else {
            UI.err(ClaudeDesignCheck.notInstalled)
            return false
        }
        let version = Shell.run(executable: bin, arguments: ["--version"], cwd: cwd, timeout: 5)
        if let problem = ClaudeDesignCheck.versionProblem(version.stdout + "\n" + version.stderr) {
            UI.err(problem)
            return false
        }
        // with the environment of this call: an API key there would win over the account
        let status = Shell.run(executable: bin, arguments: ["auth", "status", "--json"], cwd: cwd, timeout: 5)
        let environment = ProcessInfo.processInfo.environment
        var login = ClaudeLogin.parse(statusJSON: status.stdout, environment: environment)
        if login == .unknown { login = ClaudeLogin.parse(statusJSON: status.stderr, environment: environment) }
        var warning: String?
        switch ClaudeDesignCheck.loginOutcome(login) {
        case .ready: break
        case .unchecked(let line): warning = line
        case .blocked(let line):
            UI.err(line)
            return false
        }
        for line in ClaudeDesignCheck.infoLines { UI.info(line) }
        if image { UI.info(ClaudeDesignCheck.imageNote) }
        if let warning { UI.warn(warning) }
        print()
        return true
    }

    /// The table of `rb antriebe [-p <Projekt>]`: per role the AI (label and short name), its model and a dimmed
    /// explanation – with a project the values that apply there, what deviates and what would apply otherwise
    /// (`DriveOverview`), then the two switches, which are the same for all projects.
    static func printDrives(_ org: Organization, project: String?) {
        let overview = DriveOverview.make(org: org, project: project)
        if let header = overview.header { print("  \(UI.bold(UI.t(header)))") }
        for row in overview.rows {
            let role = UI.pad(row.role.rawValue, to: 14)
            guard row.problem == nil, let drive = row.drive else {
                print("  \(role) \(UI.red(UI.t(row.problem ?? "")))")
                continue
            }
            let name = UI.pad("\(UI.bold(drive.label)) [\(drive.slug)]", to: 31)
            let modelText = TerminalText.fit(UI.t(row.model), width: 21)
            let model = row.modelInvalid ? UI.red(modelText)
                : row.model == DriveOverview.standardModel ? UI.dim(modelText) : modelText
            print("  \(role) \(name) \(model) \(UI.dim(UI.t(row.note)))")
        }
        func toggle(_ on: Bool) -> String { UI.pad(on ? UI.green("an") : UI.dim("aus"), to: 31) }
        let switches: [(String, Bool, String)] = [
            ("auto-merge", org.cli.autoMergeAfterGreenReview, "Nach bestandener Prüfung automatisch als Fertig markieren"),
            ("pruef-befehle", org.cli.reviewMayRunCommands, "Prüf-KI darf im Projektordner Befehle ausführen (für Tests)"),
        ]
        for (word, on, explanation) in switches {
            let note = project == nil ? explanation : explanation + " · gilt für alle Projekte"
            print("  \(UI.pad(word, to: 14)) \(toggle(on)) \(String(repeating: " ", count: 21)) \(UI.dim(note))")
        }
        for line in org.rights.overviewLines(project: project) { print("  \(UI.dim(UI.t(line)))") }
    }

    /// `rb antriebe rechte <bauen|planen|design> <standard|lesen|aenderungen|voll|wie-alle> [-p <Projekt>]`.
    static func setRightsCommand(ctx: CLIContext, words: [String], project: ProjectEntry?) -> Int32 {
        let usage = "Nutzung: rb antriebe rechte <bauen|planen|design> <\(RightsLevel.cliWords)|wie-alle> [-p <Projekt>]"
        guard words.count == 3 else {
            UI.err(usage)
            return 2
        }
        guard let role = DriveRole.fromCLI(words[1]) else {
            UI.err("Unbekannte Rolle „\(UI.t(words[1]))“ (bauen, planen, design).")
            return 2
        }
        if let problem = RightsLevel.roleProblem(role) {
            UI.err(problem)
            return 2
        }
        let word = words[2].lowercased()
        let level: RightsLevel?
        if word == "wie-alle" {
            guard project != nil else {
                UI.err("„wie-alle“ gibt es nur für ein Projekt (-p <Projekt>).")
                return 2
            }
            level = nil
        } else if let parsed = RightsLevel.fromCLI(word) {
            level = parsed
        } else {
            UI.err("Unbekannte Rechte-Stufe „\(UI.t(words[2]))“ (\(RightsLevel.cliWords)).")
            return 2
        }
        do {
            try ctx.pool.setRights(level, role: role, project: project?.name)
        } catch {
            UI.err(UI.t(error.localizedDescription))
            return 1
        }
        let place = project.map { "in \(UI.t($0.name))" } ?? "für alle Projekte"
        if let level {
            UI.ok("Rechte für \(role.label) \(place): \(level.label).")
            if level == .voll {
                UI.warn("Die KI führt dann alles ohne Rückfrage aus – nur in Projekten, denen du das zutraust.")
            }
        } else {
            UI.ok("Rechte für \(role.label) in \(UI.t(project?.name ?? "")): wieder wie für alle Projekte.")
        }
        return 0
    }

    /// `rb antriebe …`: show, set the AI of a role, set its model. Only an explicit `-p` (`project`) aims at a project –
    /// the current folder (`folderProject`) never does; it only adds hints.
    static func drivesCommand(ctx: CLIContext, args: [String], project: ProjectEntry?, folderProject: ProjectEntry?) -> Int32 {
        let kiFlag: String?
        switch CLIArguments.optionValue("--ki", in: args, what: "die KI") {
        case .success(let value): kiFlag = value
        case .failure(let error):
            UI.err(error.message)
            return 2
        }
        let words = CLIArguments.positionals(args, valueOptions: ["--ki"])
        let first = words.first?.lowercased()
        if kiFlag != nil, first != "modell", first != "model" {
            UI.err("--ki gibt es nur bei rb antriebe modell.")
            return 2
        }
        switch first {
        case nil:
            showDrives(ctx: ctx, project: project, folderProject: folderProject)
            return 0
        case "setzen"?, "set"?:
            return setDriveCommand(ctx: ctx, words: words, project: project, folderProject: folderProject)
        case "modell"?, "model"?:
            return setModelCommand(ctx: ctx, words: words, kiFlag: kiFlag, project: project)
        case "modelle"?, "models"?:
            return modelSuggestionsCommand(ctx: ctx, words: words)
        case "rechte"?, "rights"?:
            return setRightsCommand(ctx: ctx, words: words, project: project)
        default:
            UI.err("Unbekannt: „rb antriebe \(UI.t(args.joined(separator: " ")))“. \(DriveMessages.possibleForms)")
            return 2
        }
    }

    static func showDrives(ctx: CLIContext, project: ProjectEntry?, folderProject: ProjectEntry?) {
        let org = ctx.pool.loadOrganization()
        UI.header("KI-Antriebe & Regeln", subtitle: "Kreuz-Prüfung aktiv · Design: GPT, Gemini oder Claude Design")
        printDrives(org, project: project?.name)
        print()
        if project == nil, let folder = folderProject,
           !DriveOverview.make(org: org, project: folder.name).deviatingRoles.isEmpty {
            print("  \(UI.dim(UI.t(DriveMessages.projectDeviates(folder.name))))")
        }
        print("  \(UI.dim(DriveMessages.changeDriveHint))")
        print("  \(UI.dim(DriveMessages.changeModelHint))")
        print("  \(UI.dim("Vorschläge für Modellnamen: rb antriebe modelle [<KI>]"))")
        print("  \(UI.dim("Regeln: rb antriebe setzen <auto-merge|pruef-befehle> <an|aus>"))")
        print()
    }

    /// `rb antriebe setzen <Rolle> <KI|wie-alle> [-p <Projekt>]` and the two switches.
    static func setDriveCommand(ctx: CLIContext, words: [String], project: ProjectEntry?, folderProject: ProjectEntry?) -> Int32 {
        guard words.count >= 3 else {
            UI.err("Nutzung: rb antriebe setzen <bauen|planen|pruefen> <claude|codex|agy|copilot> [-p <Projekt>]")
            UI.errHint("rb antriebe setzen design <codex|agy|claude-design>  ·  rb antriebe setzen doku <claude|codex|agy|bau-ki>")
            UI.errHint("rb antriebe setzen <Rolle> wie-alle -p <Projekt>  ·  rb antriebe setzen <auto-merge|pruef-befehle> <an|aus>")
            return 2
        }
        let roleWord = words[1].lowercased()
        let value = words[2]
        if ["auto-merge", "pruef-befehle", "prüf-befehle"].contains(roleWord) {
            guard project == nil else {
                UI.err(DriveMessages.switchesForAllProjects)
                return 2
            }
            let on: Bool
            switch value.lowercased() {
            case "an", "on", "1", "true", "ja": on = true
            case "aus", "off", "0", "false", "nein": on = false
            default:
                UI.err("Für \(UI.t(roleWord)) bitte „an“ oder „aus“ angeben.")
                return 2
            }
            let isAutoMerge = roleWord == "auto-merge"
            return saveForAllProjects(ctx: ctx, change: { org in
                if isAutoMerge { org.cli.autoMergeAfterGreenReview = on } else { org.cli.reviewMayRunCommands = on }
            })
        }
        guard let role = DriveRole.fromCLI(roleWord) else {
            UI.err("Unbekannte Rolle „\(UI.t(roleWord))“ (bauen, planen, pruefen, design, doku, auto-merge, pruef-befehle).")
            return 2
        }
        let wieAlle = value.lowercased() == "wie-alle"
        if let project {
            return setProjectDrive(ctx: ctx, role: role, value: wieAlle ? nil : value, project: project)
        }
        guard !wieAlle else {
            UI.err(DriveMessages.wieAlleNeedsProject)
            return 2
        }

        // for all projects: only the one role is written (read fresh right before), so other roles and unknown values stay
        if let problem = DriveChoice.problem(setting: role, to: value, base: ctx.pool.drives(project: nil)) {
            UI.err(UI.t(problem))
            return 2
        }
        let buildDrive = value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == DriveSettings.buildDriveWord
        let kind = DriveKind.fromCLI(value)
        let design = DesignDrive.fromCLI(value)
        // a reviewer the new builder rules out is switched in the same step: (old, new, builder)
        var switched: (DriveKind, DriveKind, DriveKind)?
        let change: (inout Organization) -> Void
        let slug: String
        switch role {
        case .bauen:
            guard let kind else { return 2 }
            let installed = AIRunner.installedDrives()
            change = { org in
                let before = org.cli.review
                let result = org.cli.settingDevelop(kind, installed: installed)
                org.cli = result.config
                switched = result.changedReviewer.map { (before, $0, kind) }
            }
            slug = kind.cliSlug
        case .planen:
            guard let kind else { return 2 }
            change = { $0.cli.plan = kind }
            slug = kind.cliSlug
        case .pruefen:
            guard let kind else { return 2 }
            change = { $0.cli.review = kind }
            slug = kind.cliSlug
        case .design:
            guard let design else { return 2 }
            change = { $0.cli.design = design }
            slug = design.cliSlug
        case .doku:
            let chosen = buildDrive ? nil : kind
            change = { $0.cli.document = chosen }
            slug = chosen?.cliSlug ?? DriveSettings.buildDriveWord
        }
        return saveForAllProjects(ctx: ctx, switched: { switched }, change: change, after: {
            if role == .design, design == .claudeDesign { warnIfClaudeCantDesign() }
            let org = ctx.pool.loadOrganization()
            let own = ctx.projects.map(\.name).filter { org.drives.perProject[$0]?[role] != nil }.sorted()
            if let line = DriveMessages.projectsKeepTheirOwn(own) { print("  \(UI.dim(UI.t(line)))") }
            if let folder = folderProject {
                print("  \(UI.dim(UI.t(DriveMessages.onlyForProjectHint(role: role, value: slug, project: folder.name))))")
            }
        })
    }

    /// Writes a change of the settings for all projects (`cli`), says so and shows the table. `switched` tells about a
    /// reviewer switched in the same step; `after` adds lines before the table.
    static func saveForAllProjects(ctx: CLIContext, switched: () -> (DriveKind, DriveKind, DriveKind)? = { nil },
                                   change: (inout Organization) -> Void, after: () -> Void = {}) -> Int32 {
        do {
            try ctx.pool.updateOrganization(change)
        } catch {
            UI.err(UI.t("Konnte Antriebe nicht speichern: \(error.localizedDescription)"))
            return 1
        }
        UI.ok("Gespeichert.")
        if let (old, new, builder) = switched() {
            UI.warn(CLIDriveConfig.reviewerSwitchedMessage(from: old, to: new, developer: builder))
            if AIRunner.findBinary(new.binaryName) == nil {
                UI.warn("\(new.label) ist auf diesem Rechner nicht installiert.")
            }
        }
        after()
        print()
        printDrives(ctx.pool.loadOrganization(), project: nil)
        print()
        return 0
    }

    /// After setting Claude Design: say so when this machine has no fitting Claude Code.
    static func warnIfClaudeCantDesign() {
        let version = AIRunner.findBinary(DriveKind.claude.binaryName).map {
            let r = Shell.run(executable: $0, arguments: ["--version"], timeout: 5)
            return r.stdout + "\n" + r.stderr
        }
        if ClaudeDesignCheck.versionProblem(version ?? "") != nil { UI.warn(ClaudeDesignCheck.needsClaudeCode) }
    }

    /// `rb antriebe setzen <Rolle> <KI|wie-alle> -p <Projekt>` (`value` nil = wie-alle): only `kiJeProjekt` of this
    /// project is written (`TaskPool.setProjectDrive`), `cli` stays.
    static func setProjectDrive(ctx: CLIContext, role: DriveRole, value: String?, project: ProjectEntry) -> Int32 {
        let name = project.name
        let before = ctx.pool.drives(project: name)
        let oldDrive = DriveName.of(role, in: before.config)
        let switched: DriveKind?
        do {
            switched = try ctx.pool.setProjectDrive(value, role: role, project: name, installed: AIRunner.installedDrives())
        } catch TaskPool.PoolError.invalidDrive(let sentence) {
            UI.err(UI.t(sentence))
            return 2
        } catch {
            UI.err(UI.t("Konnte Antriebe nicht speichern: \(error.localizedDescription)"))
            return 1
        }
        let org = ctx.pool.loadOrganization()
        let after = DriveChoice.effective(cli: org.cli, project: name, settings: org.drives)
        let newDrive = DriveName.of(role, in: after.config)
        let globalDrive = DriveName.of(role, in: org.cli)
        if value == nil {
            UI.ok(UI.t(DriveMessages.removedProjectDrive(role: role, project: name, global: globalDrive)))
            if role == .bauen, before.entries[.pruefen] != nil, after.entries[.pruefen] == nil {
                print("  \(UI.dim(UI.t(DriveMessages.reviewerBackToGlobal(reviewer: DriveName.of(.pruefen, in: org.cli)))))")
            }
        } else if role == .doku, after.entries[.doku] == DriveSettings.buildDriveWord {
            UI.ok(UI.t(DriveMessages.savedProjectDocumentByBuilder(project: name, builder: newDrive)))
        } else {
            UI.ok(UI.t(DriveMessages.savedProjectDrive(role: role, project: name, drive: newDrive, global: globalDrive)))
        }
        if let switched {
            UI.warn(UI.t(DriveMessages.reviewerSwitchedInProject(from: before.config.review, to: switched,
                                                                 developer: after.config.develop, project: name)))
            if AIRunner.findBinary(switched.binaryName) == nil {
                UI.warn("\(switched.label) ist auf diesem Rechner nicht installiert.")
            }
        }
        if role == .design, after.config.effectiveDesign == .claudeDesign, oldDrive.slug != newDrive.slug {
            warnIfClaudeCantDesign()
        }
        // a model entered for the AI the project used before doesn't go along
        if oldDrive.slug != newDrive.slug, let model = org.models.perProject[name]?[role]?[oldDrive.slug],
           !model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let newModel = ModelChoice.resolve(role: role, drive: newDrive.slug, project: name, explicit: nil,
                                               settings: org.models).model
            let line = DriveMessages.modelStaysWithItsDrive(model: model, old: oldDrive, new: newDrive, newModel: newModel,
                                                            role: role, project: name)
            print("  \(UI.dim(UI.t(line)))")
        }
        print()
        printDrives(org, project: name)
        print()
        return 0
    }

    /// `rb antriebe modelle [<KI>]`: per AI the suggestions for model names and where the AI shows its names
    /// (`ModelSuggestions`). Only when `agy` is named here, `agy models` runs too – its output is shown as it is (made
    /// harmless), never read.
    static func modelSuggestionsCommand(ctx: CLIContext, words: [String]) -> Int32 {
        guard words.count <= 2 else {
            UI.err("Nutzung: rb antriebe modelle [claude|codex|agy|copilot|claude-design]")
            return 2
        }
        let drives: [DriveName]
        if words.count == 2 {
            let raw = words[1]
            if let design = DesignDrive.fromCLI(raw), design == .claudeDesign {
                drives = [DriveName(design)]
            } else if let kind = DriveKind.fromCLI(raw) {
                drives = [DriveName(kind)]
            } else {
                UI.err(UI.t(DriveChoice.unknownDrive(raw)))
                return 2
            }
        } else {
            drives = DriveKind.allCases.map { DriveName($0) }
        }
        let settings = ctx.pool.loadOrganization().models
        UI.header("Vorschläge für Modelle", subtitle: "Hilfen, keine Prüfliste – jeder Name in der richtigen Form geht")
        for drive in drives {
            print("  \(UI.bold(drive.label)) [\(drive.slug)]")
            let list = ModelSuggestions.list(for: drive.slug, settings: settings)
            if list.isEmpty {
                print("    \(UI.dim("Keine Vorschläge – noch kein Modell für diese KI eingetragen."))")
            } else {
                for line in TerminalText.wrap(list.map { UI.t($0) }.joined(separator: " · "), width: 74) {
                    print("    \(line)")
                }
            }
            if let hint = ModelSuggestions.hint(for: drive.slug) { print("    \(UI.dim(hint))") }
            if words.count == 2, drive.slug == DriveKind.agy.cliSlug { printAgyModels() }
            print()
        }
        print("  \(UI.dim(DriveMessages.changeModelHint))")
        print()
        return 0
    }

    /// The output of `agy models`, below the heading `Das meldet agy selbst:` – or the sentence that it gave none.
    private static func printAgyModels() {
        guard let agy = AIRunner.findBinary(DriveKind.agy.binaryName) else {
            print("    \(UI.yellow("!")) \(DriveKind.agy.label) (`\(DriveKind.agy.binaryName)`) ist auf diesem Rechner nicht installiert.")
            return
        }
        let result = Shell.run(executable: agy, arguments: ["models"], timeout: ModelSuggestions.agyListTimeout,
                               forwardInterrupt: true)
        guard let lines = ModelSuggestions.agyListLines(exitCode: result.exitCode, stdout: result.stdout,
                                                        timedOut: result.timedOut) else {
            print("    \(UI.yellow("!")) \(ModelSuggestions.agyListFailed)")
            return
        }
        print("    \(ModelSuggestions.agyListHeading)")
        for line in lines { print("      \(line)") }
    }

    /// `rb antriebe modell <Rolle> <Modell|standard|wie-alle> [--ki <KI>] [-p <Projekt>]`.
    static func setModelCommand(ctx: CLIContext, words: [String], kiFlag: String?, project: ProjectEntry?) -> Int32 {
        guard words.count >= 3 else {
            UI.err(DriveMessages.modelUsage)
            return 2
        }
        guard let role = DriveRole.fromCLI(words[1]) else {
            UI.err(DriveMessages.unknownRole(words[1]))
            return 2
        }
        let value = words[2]
        let word = value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if word == "wie-alle", project == nil {
            UI.err(DriveMessages.wieAlleNeedsProject)
            return 2
        }
        let name = project?.name
        let drives = ctx.pool.drives(project: name)
        let current = DriveName.of(role, in: drives.config)
        let target: DriveName
        if let raw = kiFlag {
            if role == .design {
                guard let design = DesignDrive.fromCLI(raw) else {
                    UI.err(UI.t(DriveKind.fromCLI(raw).map(CLIArguments.designRule) ?? CLIArguments.unknownDesignDrive(raw)))
                    return 2
                }
                target = DriveName(design)
            } else {
                guard let kind = DriveKind.fromCLI(raw) else {
                    UI.err(UI.t(DriveChoice.unknownDrive(raw)))
                    return 2
                }
                if role == .pruefen, kind == .copilot {
                    UI.err(DriveRules.copilotCannotReview)
                    return 2
                }
                if role == .doku, let problem = DriveRules.documentProblem(kind) {
                    UI.err(problem)
                    return 2
                }
                target = DriveName(kind)
            }
        } else {
            // the AI the project names must be usable – else the model would land with another AI
            if let line = DriveMessages.invalidProjectDrive(drives, role: role) {
                UI.err(UI.t(line))
                return 2
            }
            target = current
        }
        guard AIRunner.takesModel(target.program) else {
            UI.err(AIRunner.modelNotTakenMessage(target.program))
            return 2
        }
        let stored: String?
        let model: ModelName?
        switch word {
        case "standard":
            stored = name == nil ? nil : ""
            model = nil
        case "wie-alle":
            stored = nil
            model = nil
        default:
            guard let parsed = ModelName(value) else {
                UI.err(UI.t(ModelName.problem(value) ?? ""))
                return 2
            }
            stored = parsed.value
            model = parsed
        }
        do {
            try ctx.pool.setModel(stored, role: role, drive: target.slug, project: name)
        } catch TaskPool.PoolError.invalidModel(let sentence) {
            UI.err(UI.t(sentence))
            return 2
        } catch TaskPool.PoolError.invalidDrive(let sentence) {
            UI.err(UI.t(sentence))
            return 2
        } catch {
            UI.err(UI.t("Konnte das Modell nicht speichern: \(error.localizedDescription)"))
            return 1
        }
        if word == "wie-alle", let name {
            let models = ctx.pool.loadOrganization().models
            let global = ModelChoice.resolve(role: role, drive: target.slug, project: nil, explicit: nil, settings: models).model
            UI.ok(UI.t(DriveMessages.removedProjectModel(role: role, drive: target, global: global, project: name)))
        } else {
            UI.ok(UI.t(DriveMessages.savedModel(role: role, drive: target, model: model, project: name)))
        }
        print("  \(UI.dim(DriveMessages.modelNotChecked(target)))")
        if target.slug != current.slug {
            print("  \(UI.dim(UI.t(DriveMessages.modelForOtherDrive(role: role, current: current, chosen: target, project: name))))")
        }
        return 0
    }
}
