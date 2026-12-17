import Foundation
import RelayboxCore

/// The dienst without a pool (RF-66): `POOL` is empty, the dienst knows its projects only from
/// `PROJEKT.<Name>.REPO` (and optionally `PROJEKT.<Name>.ZWEIG`) in `dienst.conf` and works at their shared backlogs in
/// the projects' repositories – for a team, or when the sync service of the pool has no client for the server.
///
/// It keeps a local, otherwise empty pool folder `DATEN/pool` of its own, never synced by anything: there it enters the
/// projects with their addresses (`projects.conf`) and sets their backlog to „shared“ itself, so the same `TaskPool`
/// reads and writes items, `dienst.json` and run files in the copies of the backlogs (`SharedBacklog`) as in a pool
/// with shared projects. Its sign of life stays in that local folder – it never goes onto a backlog branch (the
/// branch's history would grow every five minutes); others see the state only from the notes at the items and from the
/// run files, written only at a change of phase. The AI roles come only from `dienst.json` (no pool, no roles).
public enum DienstWithoutPool {
    /// The local pool folder under `DATEN`.
    public static let poolFolderName = "pool"

    /// `DATEN/pool`.
    public static func poolFolder(data: URL) -> URL {
        data.appendingPathComponent(poolFolderName)
    }

    /// Why `project` can't be used without a pool (a missing or unusable address, a branch name that can't be one) –
    /// nil when it can. Pure: only `dienst.conf`.
    public static func configProblem(project: String, config: DienstConfig) -> String? {
        let shown = TerminalText.line(project)
        guard PoolPath.isSafeComponent(project) else { return "„\(shown)“ kann kein Projektname sein." }
        guard let remote = config.repository(project: project) else {
            return "Für \(shown) ist keine Repo-Adresse eingetragen (PROJEKT.\(shown).REPO in dienst.conf)."
        }
        guard !remote.hasPrefix("-"), !remote.contains(where: { $0.isNewline }) else {
            return "Die Repo-Adresse von \(shown) ist ungültig (PROJEKT.\(shown).REPO)."
        }
        let branch = config.backlogBranch(project: project)
        guard BacklogSetting.isValidBranch(branch) else {
            return "„\(TerminalText.line(branch))“ kann kein Zweig sein (PROJEKT.\(shown).ZWEIG)."
        }
        return nil
    }

    /// Makes the local pool fit `dienst.conf`: every project of `PROJEKTE` with a usable address is entered with it
    /// (`projects.conf` – written only when something changed) and its backlog set to „shared“ on the configured branch.
    /// Changes nothing on any server. Returns the sentence per project that can't be used (`configProblem`, or the
    /// local pool can't be written).
    @discardableResult
    public static func prepare(config: DienstConfig, pool: TaskPool) -> [String: String] {
        var problems: [String: String] = [:]
        var usable: [String] = []
        for project in config.projects {
            if let problem = configProblem(project: project, config: config) {
                problems[project] = problem
            } else {
                usable.append(project)
            }
        }
        guard !usable.isEmpty else { return problems }
        do {
            var entries = (try? pool.readProjects()) ?? []
            var changed = false
            for project in usable {
                let remote = config.repository(project: project) ?? ""
                if let index = entries.firstIndex(where: { $0.name == project }) {
                    if entries[index].remote != remote {
                        entries[index].remote = remote
                        changed = true
                    }
                } else {
                    entries.append(ProjectEntry(name: project, remote: remote))
                    changed = true
                }
            }
            if changed { try pool.saveProjects(entries) }
            for project in usable {
                let setting = BacklogSetting(isShared: true, branch: config.backlogBranch(project: project))
                if (try? pool.backlogSetting(of: project)) != setting {
                    try pool.setBacklogSetting(setting, for: project)
                }
            }
        } catch {
            for project in usable {
                problems[project] = "Der lokale Ordner des Dienstes lässt sich nicht beschreiben: \(error.localizedDescription)"
            }
        }
        pool.forgetBacklogPlaces()
        return problems
    }

    /// One look at the server for every usable project: a backlog that isn't here yet is fetched
    /// (`SharedBacklog.connect`), otherwise carried (`SharedBacklog.sync`). Returns the sentence per project where that
    /// didn't work (no network, no branch on the server, a copy of another repository) – no note at any item.
    public static func bringUpToDate(config: DienstConfig, pool: TaskPool) -> [String: String] {
        var problems = prepare(config: config, pool: pool)
        for project in config.projects where problems[project] == nil {
            guard let result = SharedBacklog.bringUpToDate(project: project, pool: pool) else { continue }
            if !result.ok { problems[project] = result.message }
        }
        pool.forgetBacklogPlaces()
        return problems
    }
}
