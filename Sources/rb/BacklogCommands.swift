import Foundation
import RelayboxCore

/// `rb projekt backlog`: where a project's backlog lies, and moving it between the own pool and the project's
/// repository (RF-23a). The sentences come from the core (`SharedBacklog`), so the app says the same.
enum BacklogCommands {
    static func run(ctx: CLIContext, call: CLIArguments.BacklogCall) -> Int32 {
        guard let name = call.project else { return showAll(ctx) }
        guard let project = ctx.namedProject(name) else { return 1 }
        switch call.mode {
        case .show:
            return show(ctx, project)
        case .shared:
            if call.restore {
                return finish(ctx, project, SharedBacklog.restore(project: project.name, pool: ctx.pool))
            }
            if call.reconnect {
                return finish(ctx, project, SharedBacklog.reconnect(project: project.name, pool: ctx.pool,
                                                                   projectFolder: projectFolder(ctx, project)))
            }
            return makeShared(ctx, project, branch: call.branch ?? BacklogSetting.defaultBranch)
        case .private:
            return makePrivate(ctx, project)
        }
    }

    /// The project's folder on this machine when it is a git project there (its git settings serve the copy), else nil.
    static func projectFolder(_ ctx: CLIContext, _ project: ProjectEntry) -> URL? {
        let path = project.localPath(projectsDir: ctx.config.projectsDir)
        guard !project.hasUnsafePath, GitSync.isGitProject(at: path) else { return nil }
        return URL(fileURLWithPath: path)
    }

    /// A folder as it may be shown: inside the pool relative to it, else the full path.
    static func shownFolder(_ folder: URL, ctx: CLIContext) -> String {
        let root = PathRules.standardizedPath(ctx.pool.rootURL)
        let path = PathRules.standardizedPath(folder)
        return path.hasPrefix(root + "/") ? String(path.dropFirst(root.count + 1)) : path
    }

    // MARK: Showing

    static func showAll(_ ctx: CLIContext) -> Int32 {
        UI.header("Backlogs", subtitle: "privat im Pool | gemeinsam im Projekt-Repo")
        if ctx.projects.isEmpty {
            UI.warn("Noch keine Projekte eingerichtet. `rb projekt add <Pfad>` nimmt eins auf.")
            print()
            return 0
        }
        let width = min(28, max(12, ctx.projects.map { UI.t($0.name).count }.max() ?? 12))
        for project in ctx.projects {
            let status = SharedBacklog.status(project: project.name, pool: ctx.pool)
            let words = status.isShared ? UI.cyan(status.placeWords) : status.placeWords
            print("  \(UI.bold(UI.pad(UI.t(project.name), to: width))) \(words)")
            if status.isShared { print("  \(UI.pad("", to: width)) \(UI.dim(UI.t(status.detailLine())))") }
            if let problem = SharedBacklog.issueMessage(status, project: project.name) { UI.warn(UI.t(problem)) }
            strayHint(ctx, project)
        }
        print()
        return 0
    }

    static func show(_ ctx: CLIContext, _ project: ProjectEntry) -> Int32 {
        let status = SharedBacklog.status(project: project.name, pool: ctx.pool)
        UI.header("Backlog · \(UI.t(project.name))")
        print("  \(UI.pad("Liegt", to: 12)) \(status.isShared ? UI.cyan(status.placeWords) : status.placeWords)")
        if status.isShared {
            print("  \(UI.pad("", to: 12)) \(UI.dim(UI.t(status.detailLine())))")
        }
        if let problem = SharedBacklog.issueMessage(status, project: project.name) {
            UI.warn(UI.t(problem))
            print()
            return 1
        }
        strayHint(ctx, project)
        print()
        if status.isShared {
            print("  \(UI.dim("Wieder nur im eigenen Pool führen: \(UI.t(SharedBacklog.privateCommand(project: project.name)))"))")
        } else {
            print("  \(UI.dim("Im Projekt-Repo führen (für alle am Projekt): \(UI.t(SharedBacklog.sharedCommand(project: project.name)))"))")
        }
        print()
        return 0
    }

    /// Items an older Relaybox wrote into the pool although the backlog is shared: how to take them over.
    static func strayHint(_ ctx: CLIContext, _ project: ProjectEntry) {
        let count = SharedBacklog.strayPrivateItems(project: project.name, pool: ctx.pool)
        if let notice = SharedBacklog.strayNotice(project: project.name, count: count) { UI.warn(UI.t(notice)) }
    }

    /// The project's repository offers a shared backlog while it is set to private here: how to use it (RF-24).
    static func offeredHint(_ ctx: CLIContext, _ project: ProjectEntry) {
        if let notice = SharedBacklog.offeredNotice(project: project.name, pool: ctx.pool,
                                                    projectFolder: projectFolder(ctx, project)) {
            UI.info(UI.t(notice))
        }
    }

    // MARK: Carrying at fixed moments (RF-23b)

    /// `rb sync`: brings the shared backlog of `project` up to date (fetches a copy not here yet, else carries it).
    /// Prints what happened; false when it failed. Nothing for a private project. `serverUnreachable`: the project's
    /// server didn't answer for the code a moment ago. `saidUnreadable`: the settings can't be read – said once per
    /// run, not per project.
    static func bringUpToDate(_ ctx: CLIContext, _ project: ProjectEntry, serverUnreachable: Bool = false,
                              saidUnreadable: inout Bool) -> Bool {
        // the same server just didn't answer for the code: say so for the backlog without waiting a second time
        if serverUnreachable, let offline = SharedBacklog.unreachableResult(project: project.name, pool: ctx.pool) {
            report(project, offline)
            return false
        }
        guard let result = SharedBacklog.bringUpToDate(project: project.name, pool: ctx.pool,
                                                       projectFolder: projectFolder(ctx, project)) else { return true }
        if result.issue == .settingUnreadable {
            if !saidUnreadable { UI.warn(UI.t(result.appMessage)) }
            saidUnreadable = true
            return false
        }
        report(project, result)
        return result.ok
    }

    /// `rb park`: carries what waits in the shared backlogs of `projects` (copies there, something waiting). False
    /// when one failed.
    static func carryPending(_ ctx: CLIContext, _ projects: [ProjectEntry]) -> Bool {
        var ok = true
        for project in projects {
            let status = SharedBacklog.status(project: project.name, pool: ctx.pool)
            guard status.isShared, status.issue == nil, status.pending > 0 else { continue }
            UI.announce(project.name)
            let result = SharedBacklog.sync(project: project.name,
                                            in: SharedBacklog.copyDir(project: project.name, stateDir: ctx.pool.stateDir),
                                            branch: status.branch, pool: ctx.pool, projectFolder: projectFolder(ctx, project))
            report(project, result)
            ok = ok && result.ok
        }
        return ok
    }

    /// The outcome of carrying one shared backlog: ✓ or !, the server's hint, renumbered items.
    static func report(_ project: ProjectEntry, _ result: BacklogSyncResult) {
        if result.ok { UI.ok(UI.t(result.message)) } else { UI.warn(UI.t(result.message)) }
        if let hint = result.techHint { UI.info(UI.t(hint)) }
        for change in result.renumbered {
            UI.info(UI.t(SharedBacklog.renumberedMessage(project: project.name, from: change.from, to: change.to)))
        }
    }

    // MARK: Switching

    /// Prints the outcome of a switch or repair: ✓ with the core's sentence, renumbered items, where the pool files
    /// went; on failure the sentence and its hint (exit 1).
    @discardableResult
    static func finish(_ ctx: CLIContext, _ project: ProjectEntry, _ result: BacklogSyncResult,
                       extra: [String] = []) -> Int32 {
        guard result.ok else {
            UI.err(UI.t(result.message))
            if let hint = result.techHint { UI.errHint(UI.t(hint)) }
            return 1
        }
        UI.ok(UI.t(result.message))
        for line in extra { UI.info(UI.t(line)) }
        for change in result.renumbered {
            UI.info(UI.t(SharedBacklog.renumberedMessage(project: project.name, from: change.from, to: change.to)))
        }
        // the mirror in the project folder follows the new place at once (the core forgot the old place already)
        ctx.pool.syncBacklogFile(project: project, projectsDir: ctx.config.projectsDir)
        return 0
    }

    /// `rb projekt backlog <Projekt> gemeinsam`.
    static func makeShared(_ ctx: CLIContext, _ project: ProjectEntry, branch: String) -> Int32 {
        let name = project.name
        let folder = projectFolder(ctx, project)
        // shared already: only fetch a copy that isn't here yet (a second machine of the same pool)
        let current = SharedBacklog.status(project: name, pool: ctx.pool)
        if current.isShared {
            if current.issue == .notConnected {
                UI.info("Hole das gemeinsame Backlog von \(UI.bold(UI.t(name))) …")
                return finish(ctx, project, SharedBacklog.reconnect(project: name, pool: ctx.pool, projectFolder: folder),
                              extra: [SharedBacklog.nameNotice])
            }
            UI.info("„\(UI.t(name))“ führt sein Backlog schon gemeinsam im Projekt-Repo (\(UI.t(current.detailLine()))).")
            if let problem = SharedBacklog.issueMessage(current, project: name) {
                UI.warn(UI.t(problem))
                return 1
            }
            strayHint(ctx, project)
            return 0
        }
        if current.issue == .settingUnreadable {
            UI.err(UI.t(SharedBacklog.issueMessage(current, project: name) ?? ""))
            return 1
        }
        UI.info("Frage den Git-Server nach dem gemeinsamen Backlog von \(UI.bold(UI.t(name))) …")
        let plan: AdoptPlan
        switch SharedBacklog.adoptPlan(project: name, pool: ctx.pool, projectFolder: folder, branch: branch) {
        case .failure(let failure):
            UI.err(UI.t(failure.result.message))
            if let hint = failure.result.techHint { UI.errHint(UI.t(hint)) }
            return 1
        case .success(let found):
            plan = found
        }
        // no branch yet: the five points, end of input = no
        if !plan.branchExists {
            print()
            print("  \(UI.bold(UI.t(SharedBacklog.adoptQuestion(project: name))))")
            for point in SharedBacklog.adoptNotice(plan: plan) { print("    \(UI.cyan("•")) \(UI.t(point))") }
            guard UI.confirm(SharedBacklog.adoptConfirmPrompt, defaultYes: false, onEOF: false) else {
                SharedBacklog.discard(plan)
                UI.info("Nichts geändert.")
                return 1
            }
            return finish(ctx, project, SharedBacklog.adopt(plan: plan, pool: ctx.pool, projectFolder: folder),
                          extra: [SharedBacklog.colleaguesHint(project: name, branch: plan.branch)])
        }
        // branch there, nothing of one's own: connect
        guard plan.hasOwnItems else {
            return finish(ctx, project, SharedBacklog.adopt(plan: plan, pool: ctx.pool, projectFolder: folder),
                          extra: [SharedBacklog.nameNotice])
        }
        // branch there and own items: add them (yes), set them aside (no) – no answer possible: nothing changes
        print()
        guard let addOwn = UI.confirmAnswer(SharedBacklog.addOwnQuestion(plan: plan), defaultYes: false) else {
            print()
            SharedBacklog.discard(plan)
            UI.info("Nichts geändert.")
            return 1
        }
        let result = SharedBacklog.adopt(plan: plan, pool: ctx.pool, addOwn: addOwn, projectFolder: folder)
        var extra: [String] = []
        if addOwn {
            extra.append(SharedBacklog.nameNotice)
        } else if result.ok {
            let where_ = result.backupFolder.map { shownFolder($0, ctx: ctx) } ?? "projects/\(name)"
            extra.append(SharedBacklog.keptAsideMessage(items: plan.items, features: plan.features, folder: where_))
            extra.append(SharedBacklog.nameNotice)
        }
        return finish(ctx, project, result, extra: extra)
    }

    /// `rb projekt backlog <Projekt> privat`.
    static func makePrivate(_ ctx: CLIContext, _ project: ProjectEntry) -> Int32 {
        let name = project.name
        let current = SharedBacklog.status(project: name, pool: ctx.pool)
        if let problem = SharedBacklog.issueMessage(current, project: name), current.issue != .newerFormat {
            UI.err(UI.t(problem))
            return 1
        }
        guard current.isShared else {
            UI.info("„\(UI.t(name))“ führt sein Backlog schon privat im Pool.")
            return 0
        }
        let scan = ctx.pool.scanItems(project: name)
        print()
        guard UI.confirm(SharedBacklog.leaveQuestion(project: name, items: scan.items.count), defaultYes: false, onEOF: false) else {
            UI.info("Nichts geändert.")
            return 1
        }
        return finish(ctx, project, SharedBacklog.leave(project: name, pool: ctx.pool))
    }
}
