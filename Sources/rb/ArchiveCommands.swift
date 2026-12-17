import Foundation
import RelayboxCore

/// `rb archivieren`, `rb archiv`, `rb reaktivieren` – the logic lives in `ProjectArchive` (RelayboxCore).
enum ArchiveCommands {
    static func archive(ctx: CLIContext, name: String, skipConfirmation: Bool) -> Int32 {
        let archiver = ProjectArchive.system(config: ctx.config)
        UI.header("Projekt archivieren", subtitle: name)
        UI.info(UI.dim("Prüfe GitHub und den Ordner auf diesem Rechner …"))
        let plan: ArchivePlan
        do {
            plan = try archiver.prepareArchive(name)
        } catch {
            explain(error)
            return 1
        }
        UI.section("Das passiert")
        for line in plan.summary { print("  \(UI.cyan("•")) \(UI.t(line))") }
        print()
        if !skipConfirmation, !UI.confirm("„\(UI.t(plan.project.name))“ jetzt archivieren?") {
            UI.info("Abgebrochen – nichts geändert.")
            return 1
        }
        let report: ArchiveReport
        do {
            report = try archiver.archive(plan)
        } catch {
            explain(error)
            return 1
        }
        print()
        for line in report.lines { UI.ok(UI.t(line)) }
        for problem in report.problems { UI.warn(UI.t(problem)) }
        if report.complete { UI.info(UI.dim("Zurückholen: rb reaktivieren \(UI.t(plan.project.name))")) }
        print()
        return report.complete ? 0 : 1
    }

    static func list(ctx: CLIContext) -> Int32 {
        let listing = ProjectArchive.system(config: ctx.config).listArchived()
        let onGitHub = listing.entries.filter { $0.isArchivedOnGitHub == true }.count
        UI.header("Archiv", subtitle: listing.githubProblem == nil ? "\(onGitHub) archivierte Repos auf GitHub" : "nur die Einträge im Pool")
        if let problem = listing.githubProblem {
            UI.warn(UI.t(problem.message))
            if !problem.hint.isEmpty { UI.info(UI.t(problem.hint)) }
        }
        let ours = listing.entries.filter(\.isRelayboxProject)
        let others = listing.entries.filter { !$0.isRelayboxProject }
        if listing.entries.isEmpty {
            print()
            UI.info(listing.githubProblem == nil ? "Nichts archiviert." : "Im Pool ist kein archiviertes Projekt vermerkt.")
        }
        let df = DateFormatter()
        df.dateFormat = "dd.MM.yyyy"
        if !ours.isEmpty {
            UI.section("Relaybox-Projekte", count: ours.count)
            for e in ours {
                var facts: [String] = []
                if let repo = e.repo { facts.append(GitHubCLI.visibilityLabel(repo.visibility)) }
                if e.wasPublic { facts.append(UI.yellow("war öffentlich")) }
                facts.append(e.isSharedBacklog ? "gemeinsames Backlog im Repo"
                             : e.openItems == 1 ? "1 offenes Vorhaben im Pool" : "\(e.openItems) offene Vorhaben im Pool")
                if let rec = e.record {
                    facts.append("archiviert \(df.string(from: rec.archivedAt)) auf \(UI.t(rec.machine))")
                    if let cat = rec.category { facts.append("Kategorie \(UI.t(cat))") }
                }
                for w in e.warnings { facts.append(UI.yellow(UI.t(w))) }
                print("  \(UI.bold(UI.pad(UI.t(e.name), to: 22))) \(UI.dim(UI.pad(e.slug.full, to: 30))) \(facts.joined(separator: UI.dim(" · ")))")
            }
        }
        if !others.isEmpty {
            UI.section("Weitere archivierte Repos auf GitHub", count: others.count)
            for e in others {
                var facts: [String] = []
                if let repo = e.repo {
                    facts.append(GitHubCLI.visibilityLabel(repo.visibility))
                    if let pushed = repo.pushedAt { facts.append("zuletzt geändert \(df.string(from: pushed))") }
                    if !repo.description.isEmpty { facts.append(UI.dim(UI.t(String(repo.description.prefix(60))))) }
                }
                print("  \(UI.bold(UI.pad(e.slug.full, to: 53))) \(facts.joined(separator: UI.dim(" · ")))")
            }
        }
        print()
        for e in ours where e.canFinishArchiving {
            UI.info(UI.t(e.stillInProjectList
                ? "„\(e.name)“: Archivieren nicht abgeschlossen – fertig machen mit rb archivieren \(e.name) (oder zurück mit rb reaktivieren \(e.name))"
                : "„\(e.name)“: der Ordner liegt noch auf diesem Rechner – in den Papierkorb mit rb archivieren \(e.name)"))
        }
        if !listing.entries.isEmpty { UI.info(UI.dim("Wieder aktivieren: rb reaktivieren <Name|owner/repo>")) }
        print()
        return listing.githubProblem == nil ? 0 : 1
    }

    static func reactivate(ctx: CLIContext, query: String) -> Int32 {
        UI.header("Wieder aktivieren", subtitle: query)
        let report: ReactivationReport
        do {
            report = try ProjectArchive.system(config: ctx.config).reactivate(query)
        } catch {
            explain(error)
            return 1
        }
        for line in report.lines { UI.ok(UI.t(line)) }
        for problem in report.problems { UI.warn(UI.t(problem)) }
        print()
        return report.complete ? 0 : 1
    }

    private static func explain(_ error: Error) {
        if let e = error as? ArchiveError {
            UI.err(UI.t(e.message))
            if !e.hint.isEmpty { UI.info(UI.t(e.hint)) }
        } else {
            UI.err(UI.t(error.localizedDescription))
        }
    }
}
