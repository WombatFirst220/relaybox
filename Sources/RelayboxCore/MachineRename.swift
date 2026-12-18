import Foundation

/// Gives this machine a new name (`rb rechner <Name>`, later the app's settings): the name „Stand sichern“ parks under
/// (`refs/relaybox/<Rechner>/<Branch>`). The parked states of this machine's folders move along to the new name, so
/// they aren't left behind under the old one. A name under which the server already holds parked states (another
/// machine's) is refused.
public enum MachineRename {
    /// What happened in one project.
    public enum Outcome: Equatable, Sendable {
        /// so many parked states moved to the new name (0: nothing of this folder was parked, or no `origin`)
        case moved(Int)
        /// the project's folder isn't on this machine – its parked states (if any) stay under the old name
        case notHere
        /// the server couldn't be asked or refused; the states not moved yet stay under the old name
        case failed(String)
    }

    public struct ProjectResult: Equatable, Sendable {
        public var name: String
        public var outcome: Outcome
        /// States under the old name this folder doesn't know as its own (another machine of the same name, or this one
        /// before the folder was cloned anew): they stay under the old name.
        public var notOurs = 0
        /// The server of this project couldn't be asked whether the new name is free (the rename went on anyway, like
        /// for a project whose states can't be moved now): say so, a same-named machine would show up only later.
        public var nameUnchecked = false
        /// Of the moved states: so many whose old ref the server didn't let go (a server without `--atomic`) – they lie
        /// under both names (`GitSync.oldParkedRefsKeptMessage`).
        public var oldKept = 0
        /// Why the server didn't let them go (git's words, for the terminal).
        public var oldKeptReason: String?
    }

    /// What `run` is doing, as it happens (the terminal prints along).
    public enum Step: Equatable, Sendable {
        /// asking the server of `project` whether the new name is free
        case checking(project: String)
        /// the name is saved; the states are moved next (`cleaned`: the name differs from what was typed)
        case renamed(name: String, cleaned: Bool)
        /// about to move the states of `project` (its server is asked – a login question of git stands under it)
        case moving(project: String)
        /// one project is done
        case done(ProjectResult)
    }

    /// Why nothing was changed.
    public enum Problem: Equatable, Sendable {
        /// nothing is left of the name after cleaning it up
        case emptyName
        /// the server holds parked states under the new name already (in `project`) – another machine's name?
        case nameTaken(project: String)
        /// `--von` only moves states to this machine's own name
        case notOwnName(current: String)
        /// the configuration file couldn't be written
        case saveFailed(String)
    }

    public struct Report: Equatable, Sendable {
        /// The new name as it is used (cleaned up like `RelayboxConfig.sanitizedMachineName`).
        public var name: String
        /// The name the states moved from.
        public var previous: String
        /// The cleaned name differs from what was typed.
        public var nameWasCleaned: Bool
        /// The name was already this machine's (only without `oldName`): nothing to do.
        public var unchanged: Bool
        public var problem: Problem?
        /// Per project, in the order of the pool's list.
        public var projects: [ProjectResult]

        /// The name is set (or was already) and nothing stopped it.
        public var ok: Bool { problem == nil }
        /// Some project's states stay under the old name.
        public var hasFailures: Bool {
            projects.contains { if case .failed = $0.outcome { return true } else { return false } }
        }
    }

    /// Renames this machine to `newName` and moves the parked states of every project on this machine from the current
    /// name to it. With `oldName` (`rb rechner <Name> --von <alt>`) the configuration stays as it is and only the states
    /// of `oldName` move – for projects that couldn't be reached at the rename; `newName` must then be this machine's
    /// name. `step` tells what happens as it happens. The configuration file gets only `MACHINE=` (nothing of the
    /// environment).
    public static func run(config: RelayboxConfig, projects: [ProjectEntry], newName: String, oldName: String? = nil,
                           configURL: URL? = RelayboxConfig.configURL,
                           step: (Step) -> Void = { _ in }) -> Report {
        let clean = RelayboxConfig.sanitizedMachineName(newName)
        let typed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        let previous = oldName.map(RelayboxConfig.sanitizedMachineName) ?? config.machineName
        var report = Report(name: clean, previous: previous, nameWasCleaned: clean != typed, unchanged: false,
                            problem: nil, projects: [])
        guard !clean.isEmpty, !previous.isEmpty else {
            report.problem = .emptyName
            return report
        }
        if oldName != nil {
            guard clean == config.machineName else {
                report.problem = .notOwnName(current: config.machineName)
                return report
            }
            if previous == clean {
                report.unchanged = true
                return report
            }
        } else if clean == config.machineName {
            report.unchanged = true
            return report
        }

        let local = projects.filter { isHere($0, config: config) }
        // servers that couldn't be asked whether the name is free: the rename goes on (the states there stay under the
        // old name, to be moved later with `--von`), but the project's line says the name wasn't checked there
        var unchecked: Set<String> = []
        // (b) only a rename checks the name: with `--von` this machine parks under it already
        if oldName == nil {
            for p in local {
                step(.checking(project: p.name))
                switch GitSync.parkedRefs(of: clean, in: path(p, config)) {
                case .success(let refs) where !refs.isEmpty:
                    report.problem = .nameTaken(project: p.name)
                    return report
                case .success:
                    break
                case .failure:
                    unchecked.insert(p.name)
                }
            }
            do {
                // only MACHINE= changes: POOL and PROJECTS stay as they are in the file (no environment values)
                let file = RelayboxConfig.loadFile(from: configURL)
                try RelayboxConfig.saveFile(pool: file["POOL"], projects: nil, machine: clean, to: configURL)
            } catch {
                report.problem = .saveFailed(error.localizedDescription)
                return report
            }
        }
        step(.renamed(name: clean, cleaned: report.nameWasCleaned))
        for p in projects {
            let result: ProjectResult
            if !local.contains(where: { $0.name == p.name }) {
                result = ProjectResult(name: p.name, outcome: .notHere)
            } else {
                step(.moving(project: p.name))
                let nameUnchecked = unchecked.contains(p.name)
                switch GitSync.moveParkedRefs(from: previous, to: clean, in: path(p, config)) {
                case .success(let move):
                    result = ProjectResult(name: p.name, outcome: .moved(move.moved), notOurs: move.notOurs, nameUnchecked: nameUnchecked,
                                           oldKept: move.oldKept, oldKeptReason: move.oldKeptReason)
                case .failure(let problem):
                    result = ProjectResult(name: p.name, outcome: .failed(problem.reason), nameUnchecked: nameUnchecked)
                }
            }
            report.projects.append(result)
            step(.done(result))
        }
        return report
    }

    private static func path(_ p: ProjectEntry, _ config: RelayboxConfig) -> String {
        p.localPath(projectsDir: config.projectsDir)
    }

    /// The project's git folder is on this machine (and its path in the pool is usable).
    private static func isHere(_ p: ProjectEntry, config: RelayboxConfig) -> Bool {
        !p.hasUnsafePath && GitSync.isGitProject(at: path(p, config))
    }
}
