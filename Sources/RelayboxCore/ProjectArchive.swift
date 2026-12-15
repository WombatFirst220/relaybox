import Foundation

/// What the pool remembers about an archived project (`archive/<Name>.json`), so every machine sees it and
/// „Wieder aktivieren“ can put it back where it was. The project's backlog stays in `projects/<Name>/` meanwhile.
public struct ArchiveRecord: Codable, Equatable, Sendable {
    public var name: String
    public var remote: String
    /// `owner/repo` on github.com
    public var slug: String
    public var relativePath: String?
    public var category: String?
    /// Visibility on GitHub before archiving: `PUBLIC`, `PRIVATE` or `INTERNAL`.
    public var previousVisibility: String
    public var archivedAt: Date
    public var machine: String

    public init(
        name: String,
        remote: String,
        slug: String,
        relativePath: String? = nil,
        category: String? = nil,
        previousVisibility: String,
        archivedAt: Date = Date(),
        machine: String
    ) {
        self.name = name
        self.remote = remote
        self.slug = slug
        self.relativePath = relativePath
        self.category = category
        self.previousVisibility = previousVisibility
        self.archivedAt = archivedAt
        self.machine = machine
    }

    public var githubSlug: GitHubSlug? { GitHubSlug.parse(input: slug) }
    public var wasPublic: Bool { previousVisibility.uppercased() == "PUBLIC" }
}

// MARK: - Pool storage (`archive/`)

extension TaskPool {
    private var archiveDir: URL { rootURL.appendingPathComponent("archive") }

    private static var archiveEncoder: JSONEncoder {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        e.dateEncodingStrategy = .iso8601
        return e
    }

    private static var archiveDecoder: JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }

    private static func archiveFileName(_ name: String) -> String {
        let bad = CharacterSet(charactersIn: "/\\:")
        return String(name.unicodeScalars.map { bad.contains($0) ? "_" : Character($0) }) + ".json"
    }

    /// Every archive record, one per project name (of sync conflict copies the most recent one counts).
    public func loadArchiveRecords() -> [ArchiveRecord] {
        guard let files = try? FileManager.default.contentsOfDirectory(at: archiveDir, includingPropertiesForKeys: nil) else { return [] }
        var byName: [String: ArchiveRecord] = [:]
        for url in files where url.pathExtension == "json" {
            guard let data = try? Data(contentsOf: url),
                  let rec = try? Self.archiveDecoder.decode(ArchiveRecord.self, from: data) else { continue }
            let key = rec.name.lowercased()
            if let have = byName[key], have.archivedAt >= rec.archivedAt { continue }
            byName[key] = rec
        }
        return byName.values.sorted { $0.name.lowercased() < $1.name.lowercased() }
    }

    public func loadArchiveRecord(named name: String) -> ArchiveRecord? {
        loadArchiveRecords().first { $0.name.lowercased() == name.lowercased() }
    }

    public func saveArchiveRecord(_ record: ArchiveRecord) throws {
        try FileManager.default.createDirectory(at: archiveDir, withIntermediateDirectories: true)
        let data = try Self.archiveEncoder.encode(record)
        try data.write(to: archiveDir.appendingPathComponent(Self.archiveFileName(record.name)), options: .atomic)
    }

    /// Removes the record of `name`, sync conflict copies included.
    public func removeArchiveRecord(named name: String) throws {
        guard let files = try? FileManager.default.contentsOfDirectory(at: archiveDir, includingPropertiesForKeys: nil) else { return }
        for url in files where url.pathExtension == "json" {
            guard let data = try? Data(contentsOf: url),
                  let rec = try? Self.archiveDecoder.decode(ArchiveRecord.self, from: data),
                  rec.name.lowercased() == name.lowercased() else { continue }
            try FileManager.default.removeItem(at: url)
        }
    }

    /// Open Vorhaben (not done, not discarded) a project has in the pool.
    public func openItemCount(project: String) -> Int {
        loadItems(project: project).filter { !$0.isDiscarded && $0.stage != .done }.count
    }
}

// MARK: - Archive / list / reactivate

/// A checked, not yet carried out archiving: everything `archive(_:)` will do, for the confirmation.
public struct ArchivePlan: Sendable {
    public let project: ProjectEntry
    public let slug: GitHubSlug
    public let github: GitHubCLI.RepoState
    /// Visibility before Relaybox touched the repository (from an earlier, unfinished run if there was one).
    public let previousVisibility: String
    public let category: String?
    public let localFolder: String
    public let folderExists: Bool
    public let openItems: Int
    /// False when an earlier run already took the project out of the project list (finishing that run).
    public let isInRelaybox: Bool

    public var wasPublic: Bool { previousVisibility.uppercased() == "PUBLIC" }

    /// What will happen, line by line, in everyday language.
    public var summary: [String] {
        var out: [String] = []
        if github.isArchived {
            out.append("GitHub: \(slug.full) ist dort schon archiviert – das bleibt so.")
        } else if github.isPublic {
            out.append("GitHub: \(slug.full) ist öffentlich – wird privat geschaltet und dann archiviert (nur noch lesbar).")
        } else {
            out.append("GitHub: \(slug.full) wird archiviert (nur noch lesbar) und bleibt privat.")
        }
        if isInRelaybox {
            let cat = category.map { " (Kategorie \($0))" } ?? ""
            let items = openItems == 0 ? "sein Backlog bleibt im Pool erhalten" : "\(openItems == 1 ? "sein offenes Vorhaben bleibt" : "seine \(openItems) offenen Vorhaben bleiben") im Pool erhalten"
            out.append("Relaybox: „\(project.name)“ verschwindet aus der Projektliste\(cat) – \(items).")
        } else {
            out.append("Relaybox: „\(project.name)“ ist schon aus der Projektliste genommen.")
        }
        if folderExists {
            out.append("Ordner: \(ProjectArchive.displayPath(localFolder)) kommt auf diesem Rechner in den Papierkorb; auf anderen Rechnern bleibt er liegen.")
        } else {
            out.append("Ordner: liegt auf diesem Rechner nicht vor – hier kommt nichts in den Papierkorb.")
        }
        out.append("Zurückholen: jederzeit mit „Wieder aktivieren“ (rb reaktivieren \(project.name)) – das Repo bleibt dann privat.")
        return out
    }
}

/// What happened. `problems` is empty when everything went through; otherwise it says honestly what is still
/// missing – running the same command again picks up where it stopped.
public struct ArchiveReport: Sendable {
    public var name: String
    public var slug: GitHubSlug
    public var lines: [String] = []
    public var problems: [String] = []
    public var trashedTo: String?
    public var complete: Bool { problems.isEmpty }
}

public struct ReactivationReport: Sendable {
    public var name: String
    public var slug: GitHubSlug
    public var lines: [String] = []
    public var problems: [String] = []
    public var complete: Bool { problems.isEmpty }
}

/// One archived repository: from GitHub, from the pool's records, or both.
public struct ArchiveEntry: Identifiable, Sendable {
    public var slug: GitHubSlug
    public var repo: GitHubCLI.ArchivedRepo?
    public var record: ArchiveRecord?
    /// Open Vorhaben kept in the pool (only for Relaybox projects).
    public var openItems: Int
    /// nil when GitHub couldn't be asked.
    public var isArchivedOnGitHub: Bool?

    public var id: String { slug.full.lowercased() }
    public var name: String { record?.name ?? slug.repo }
    public var isRelayboxProject: Bool { record != nil }
    public var wasPublic: Bool { record?.wasPublic ?? false }
}

public struct ArchiveListing: Sendable {
    public var entries: [ArchiveEntry]
    /// Why GitHub's list is missing (then only the pool's records are shown).
    public var githubProblem: ArchiveError?
}

/// Archives projects (GitHub private + archived, out of Relaybox, folder to the trash) and brings them back.
/// The Mac app and `rb` only call this.
public struct ProjectArchive: Sendable {
    public typealias Trasher = @Sendable (URL) -> Trash.Outcome

    public let pool: TaskPool
    public let projectsDir: String
    public let machine: String
    public let gh: GitHubCLI
    public let trash: Trasher

    public init(pool: TaskPool, projectsDir: String, machine: String, gh: GitHubCLI, trash: @escaping Trasher = { Trash.moveToTrash($0) }) {
        self.pool = pool
        self.projectsDir = projectsDir
        self.machine = machine
        self.gh = gh
        self.trash = trash
    }

    #if !os(iOS)
    public static func system(config: RelayboxConfig) -> ProjectArchive {
        ProjectArchive(
            pool: TaskPool(poolPath: config.poolPath, machineName: config.machineName),
            projectsDir: config.projectsDir,
            machine: config.machineName,
            gh: GitHubCLI.system()
        )
    }

    // MARK: Archive

    /// Checks everything without changing anything. Throws (one sentence + what to do) when archiving must not go
    /// ahead: unknown project, no GitHub repository, `gh` missing or logged out, or work on this machine that isn't
    /// on GitHub yet.
    public func prepareArchive(_ query: String) throws -> ArchivePlan {
        try refuseLegacyPool()
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { throw ArchiveError("Welches Projekt? Bitte den Namen angeben.", hint: "rb status zeigt alle Projekte.") }
        let projects = pool.loadProjects()
        let record = pool.loadArchiveRecord(named: q)
        let entry: ProjectEntry
        let inRelaybox: Bool
        if let p = projects.first(where: { $0.name.lowercased() == q.lowercased() }) {
            entry = p
            inRelaybox = true
        } else if let rec = record {
            entry = ProjectEntry(name: rec.name, remote: rec.remote, relativePath: rec.relativePath)
            inRelaybox = false
        } else {
            let similar = projects.filter { $0.name.lowercased().contains(q.lowercased()) }.map(\.name)
            throw ArchiveError(
                "Ein Projekt „\(q)“ gibt es in Relaybox nicht.",
                hint: similar.isEmpty ? "rb status zeigt alle Projekte." : "Meintest du \(similar.map { "„\($0)“" }.joined(separator: " oder "))? Den Namen bitte genau angeben."
            )
        }
        let folder = entry.localPath(projectsDir: projectsDir)
        let folderExists = FileManager.default.fileExists(atPath: folder)
        let localRemote = folderExists ? GitSync.remoteURL(in: folder) : ""
        guard let slug = GitHubSlug.parse(remote: entry.remote) ?? GitHubSlug.parse(remote: localRemote) ?? record?.githubSlug else {
            throw ArchiveError(
                "„\(entry.name)“ liegt nicht auf GitHub – archivieren geht nur für Projekte mit einem Repo auf github.com.",
                hint: "Ohne GitHub lässt es sich mit „Aus Relaybox entfernen“ (rb projekt entfernen \(entry.name)) herausnehmen."
            )
        }
        if let problem = gh.readinessProblem() { throw problem.nothingChanged }
        let state = try gh.repoState(slug).get()
        if let problem = Self.localSafetyProblem(folder: folder, name: entry.name, slug: slug, fetch: true) { throw problem }
        let sameRecord = record.flatMap { $0.githubSlug?.sameRepo(as: slug) == true ? $0 : nil }
        return ArchivePlan(
            project: entry,
            slug: slug,
            github: state,
            previousVisibility: sameRecord?.previousVisibility ?? state.visibility,
            category: pool.loadOrganization().category(of: entry.name) ?? sameRecord?.category,
            localFolder: folder,
            folderExists: folderExists,
            openItems: pool.openItemCount(project: entry.name),
            isInRelaybox: inRelaybox
        )
    }

    /// Carries out a plan: record in the pool → GitHub private (if public) → GitHub archived → out of the project
    /// list → folder to the trash. Throws when nothing was changed; partial results come back as `problems`.
    public func archive(_ plan: ArchivePlan) throws -> ArchiveReport {
        let name = plan.project.name
        let slug = plan.slug
        var report = ArchiveReport(name: name, slug: slug)
        // someone may have worked in the folder while the confirmation was open
        if let problem = Self.localSafetyProblem(folder: plan.localFolder, name: name, slug: slug, fetch: false) { throw problem }

        // 1. The record first: it outlives every later failure and keeps „war öffentlich“ for the next run.
        let existing = pool.loadArchiveRecord(named: name)
        let createdRecord = existing?.githubSlug?.sameRepo(as: slug) != true
        let record = ArchiveRecord(
            name: name,
            remote: plan.project.remote.isEmpty ? slug.httpsRemote : plan.project.remote,
            slug: slug.full,
            relativePath: plan.project.relativePath,
            category: plan.category,
            previousVisibility: plan.previousVisibility,
            machine: machine
        )
        do {
            try pool.saveArchiveRecord(record)
        } catch {
            throw ArchiveError("Der Pool-Ordner ist nicht beschreibbar (\(error.localizedDescription)) – es wurde nichts geändert.", hint: "Ist der Sync-Ordner erreichbar? Dann nochmal.")
        }
        func undoRecord() { if createdRecord { try? pool.removeArchiveRecord(named: name) } }

        // 2. GitHub: private before archived – an archived repository can't change its visibility any more.
        let state: GitHubCLI.RepoState
        switch gh.repoState(slug) {
        case .success(let s): state = s
        case .failure(let e): undoRecord(); throw e
        }
        if state.isArchived {
            report.lines.append("Auf GitHub war \(slug.full) schon archiviert.")
        } else {
            var madePrivate = false
            if state.isPublic {
                let r = gh.makePrivate(slug)
                guard r.ok else {
                    undoRecord()
                    throw ArchiveError("GitHub hat \(slug.full) nicht auf privat geschaltet (\(GitHubCLI.firstLine(r))) – es wurde nichts geändert.", hint: "Dafür braucht es Admin-Rechte am Repo; gh auth status zeigt die Anmeldung.")
                }
                madePrivate = true
            }
            let a = gh.archive(slug)
            guard a.ok else {
                guard madePrivate else {
                    undoRecord()
                    throw ArchiveError("GitHub hat \(slug.full) nicht archiviert (\(GitHubCLI.firstLine(a))) – es wurde nichts geändert.", hint: "Dafür braucht es Admin-Rechte am Repo; gh auth status zeigt die Anmeldung.")
                }
                report.lines.append("Auf GitHub privat geschaltet: \(slug.full).")
                report.problems.append("Archivieren auf GitHub ging nicht (\(GitHubCLI.firstLine(a))) – das Projekt bleibt in Relaybox, der Ordner bleibt liegen. Nochmal: rb archivieren \(name)")
                return report
            }
            report.lines.append(madePrivate ? "Auf GitHub privat geschaltet und archiviert: \(slug.full)." : "Auf GitHub archiviert: \(slug.full) (war schon privat).")
        }

        // 3. Out of the project list and its category; the backlog stays in the pool.
        let listed = pool.loadProjects().contains { $0.name == name } || pool.loadOrganization().category(of: name) != nil
        if listed {
            do {
                try pool.removeProject(named: name)
            } catch {
                report.problems.append("„\(name)“ ließ sich nicht aus der Projektliste nehmen (\(error.localizedDescription)) – der Ordner bleibt deshalb liegen. Nochmal: rb archivieren \(name)")
                return report
            }
        }
        let items = plan.openItems == 0 ? "das Backlog bleibt im Pool" : "\(plan.openItems == 1 ? "1 offenes Vorhaben bleibt" : "\(plan.openItems) offene Vorhaben bleiben") im Pool"
        report.lines.append("„\(name)“ ist aus Relaybox genommen – \(items).")

        // 4. The folder, only on this machine, and only to the trash.
        let folderURL = URL(fileURLWithPath: plan.localFolder)
        if FileManager.default.fileExists(atPath: folderURL.path) {
            switch trash(folderURL) {
            case .trashed(let path):
                report.trashedTo = path
                report.lines.append("Der Ordner liegt im Papierkorb\(path.map { " (\(Self.displayPath($0)))" } ?? "").")
            case .left(let why):
                report.problems.append("Der Ordner \(Self.displayPath(plan.localFolder)) blieb liegen: \(why). Selbst in den Papierkorb legen – oder nochmal: rb archivieren \(name)")
            }
        } else {
            report.lines.append("Auf diesem Rechner lag kein Ordner – nichts in den Papierkorb.")
        }
        return report
    }

    // MARK: List

    /// Every archived repository of the logged-in GitHub account, merged with the pool's records. Without `gh`
    /// (or offline) only the records are listed and `githubProblem` says why.
    public func listArchived() -> ArchiveListing {
        let records = pool.loadArchiveRecords()
        var problem = gh.readinessProblem()
        var repos: [GitHubCLI.ArchivedRepo] = []
        if problem == nil {
            switch gh.listArchived() {
            case .success(let list): repos = list
            case .failure(let e): problem = e
            }
        }
        var used = Set<String>()
        var entries: [ArchiveEntry] = []
        for repo in repos {
            let rec = records.first { $0.githubSlug?.sameRepo(as: repo.slug) == true }
            if let rec { used.insert(rec.name.lowercased()) }
            entries.append(ArchiveEntry(slug: repo.slug, repo: repo, record: rec, openItems: rec.map { pool.openItemCount(project: $0.name) } ?? 0, isArchivedOnGitHub: true))
        }
        for rec in records where !used.contains(rec.name.lowercased()) {
            guard let slug = rec.githubSlug else { continue }
            entries.append(ArchiveEntry(slug: slug, repo: nil, record: rec, openItems: pool.openItemCount(project: rec.name), isArchivedOnGitHub: problem == nil ? false : nil))
        }
        entries.sort {
            if $0.isRelayboxProject != $1.isRelayboxProject { return $0.isRelayboxProject }
            return $0.name.lowercased() < $1.name.lowercased()
        }
        return ArchiveListing(entries: entries, githubProblem: problem)
    }

    // MARK: Reactivate

    /// Brings a repository back: unarchived on GitHub (visibility stays as it is – never public again), back into
    /// Relaybox (category from the record, the kept backlog reappears), cloned here when the folder is missing.
    /// `query`: project name, `owner/repo`, a GitHub address, or the bare name of an archived repository.
    public func reactivate(_ query: String) throws -> ReactivationReport {
        try refuseLegacyPool()
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { throw ArchiveError("Welches Projekt? Bitte Namen oder owner/repo angeben.", hint: "rb archiv zeigt alle archivierten Repos.") }
        let records = pool.loadArchiveRecords()
        let typed = GitHubSlug.parse(input: q)
        var record = records.first { $0.name.lowercased() == q.lowercased() }
        if record == nil, let typed { record = records.first { $0.githubSlug?.sameRepo(as: typed) == true } }
        if let problem = gh.readinessProblem() { throw problem.nothingChanged }

        let slug: GitHubSlug
        if let s = record?.githubSlug {
            slug = s
        } else if let typed {
            slug = typed
        } else {
            // a bare repository name: look it up among the account's archived repositories
            let hits = try gh.listArchived().get().filter { $0.slug.repo.lowercased() == q.lowercased() }
            guard hits.count == 1 else {
                throw hits.isEmpty
                    ? ArchiveError("Ein archiviertes Projekt „\(q)“ gibt es nicht.", hint: "rb archiv zeigt alle archivierten Repos; auch owner/repo geht.")
                    : ArchiveError("„\(q)“ passt auf mehrere archivierte Repos: \(hits.map(\.slug.full).joined(separator: ", ")).", hint: "Bitte als owner/repo angeben.")
            }
            slug = hits[0].slug
        }
        let state = try gh.repoState(slug).get()
        let name = record?.name ?? slug.repo
        let existing = pool.loadProjects().first { $0.name.lowercased() == name.lowercased() }
        if let existing, GitHubSlug.parse(remote: existing.remote)?.sameRepo(as: slug) != true {
            throw ArchiveError("In Relaybox gibt es schon ein anderes Projekt „\(existing.name)“ – es wurde nichts geändert.", hint: "Das andere Projekt erst entfernen oder seinen Ordner umbenennen.")
        }

        var report = ReactivationReport(name: existing?.name ?? name, slug: slug)
        let wasPublic = record?.wasPublic ?? false
        let visibility = state.isPublic
            ? " – es ist öffentlich, Relaybox ändert daran nichts"
            : (wasPublic ? " – es bleibt privat (vor dem Archivieren war es öffentlich)" : " – es bleibt privat")
        if state.isArchived {
            let r = gh.unarchive(slug)
            guard r.ok else {
                throw ArchiveError("GitHub hat \(slug.full) nicht wieder aktiviert (\(GitHubCLI.firstLine(r))) – es wurde nichts geändert.", hint: "Dafür braucht es Admin-Rechte am Repo; gh auth status zeigt die Anmeldung.")
            }
            report.lines.append("Auf GitHub wieder aktiv: \(slug.full)\(visibility).")
        } else {
            report.lines.append("Auf GitHub war \(slug.full) schon aktiv\(visibility).")
        }

        // back into Relaybox
        let entry: ProjectEntry
        if let existing {
            entry = existing
        } else {
            let remote = record.map(\.remote).flatMap { $0.isEmpty ? nil : $0 } ?? slug.httpsRemote
            entry = ProjectEntry(name: name, remote: remote, relativePath: record?.relativePath)
            do {
                try pool.addProject(entry)
            } catch {
                report.problems.append("„\(name)“ ließ sich nicht wieder in Relaybox aufnehmen (\(error.localizedDescription)). Nochmal: rb reaktivieren \(slug.full)")
                return report
            }
        }
        var org = pool.loadOrganization()
        var categoryNote = ""
        if let current = org.category(of: entry.name) {
            categoryNote = " (Kategorie \(current))"
        } else if let cat = record?.category, !cat.isEmpty {
            if let idx = org.categories.firstIndex(where: { $0.name == cat }) {
                org.categories[idx].projects.append(entry.name)
            } else {
                org.categories.append(ProjectCategory(name: cat, projects: [entry.name]))
            }
            do {
                try pool.saveOrganization(org)
                categoryNote = " (Kategorie \(cat))"
            } catch {
                report.problems.append("Die Kategorie „\(cat)“ ließ sich nicht wiederherstellen (\(error.localizedDescription)) – bitte von Hand zuordnen.")
            }
        }
        let open = pool.openItemCount(project: entry.name)
        let items = open == 0 ? "." : (open == 1 ? " – 1 offenes Vorhaben ist wieder da." : " – \(open) offene Vorhaben sind wieder da.")
        report.lines.append("„\(entry.name)“ ist wieder in Relaybox\(categoryNote)\(items)")
        if let record {
            do {
                try pool.removeArchiveRecord(named: record.name)
            } catch {
                report.problems.append("Der Archiv-Eintrag im Pool ließ sich nicht löschen (\(error.localizedDescription)) – er taucht deshalb noch im Archiv auf.")
            }
        }

        // the folder on this machine
        let folder = entry.localPath(projectsDir: projectsDir)
        if FileManager.default.fileExists(atPath: folder) {
            report.lines.append("Der Ordner \(Self.displayPath(folder)) liegt schon auf diesem Rechner.")
        } else {
            let res = GitSync.sync(project: entry, projectsDir: projectsDir, machine: machine)
            if res.ok {
                report.lines.append("Geholt nach \(Self.displayPath(folder)).")
            } else {
                report.problems.append("Holen ging nicht: \(res.message) Später nochmal mit „Stand holen“ (rb sync \(entry.name)).")
            }
        }
        pool.syncBacklogFile(project: entry, projectsDir: projectsDir)
        return report
    }

    // MARK: Safety

    /// Why the folder must not go to the trash yet, or nil: open changes, set-aside changes (stash), or commits on any
    /// branch that GitHub doesn't have – neither on a branch of `origin` nor parked by `rb park` (`refs/relaybox/*`).
    /// `fetch` first brings the view of `origin` up to date (otherwise the last known state counts).
    public static func localSafetyProblem(folder: String, name: String, slug: GitHubSlug?, fetch: Bool) -> ArchiveError? {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: folder, isDirectory: &isDir) else { return nil }
        guard isDir.boolValue, GitSync.isGitProject(at: folder) else {
            return ArchiveError("\(displayPath(folder)) ist kein Git-Projekt – Relaybox kann nicht prüfen, ob dabei etwas verloren ginge.", hint: "Den Ordner selbst sichern und mit „Aus Relaybox entfernen“ herausnehmen.")
        }
        let origin = GitSync.remoteURL(in: folder)
        guard !origin.isEmpty else {
            return ArchiveError("Der Ordner von „\(name)“ ist mit keinem Repo verbunden (kein origin) – ungesicherte Arbeit ließe sich nicht erkennen.", hint: "Erst origin auf das GitHub-Repo setzen, dann nochmal.")
        }
        if let slug, let local = GitHubSlug.parse(remote: origin), !local.sameRepo(as: slug) {
            return ArchiveError("Der Ordner von „\(name)“ gehört zu \(local.full), das Projekt aber zu \(slug.full).", hint: "Erst klären, welches Repo gemeint ist.")
        }
        if fetch {
            let f = GitSync.runGit(["fetch", "--quiet", "origin", "--prune", "+refs/heads/*:refs/remotes/origin/*", "+refs/relaybox/*:refs/relaybox/*"], cwd: folder)
            guard f.ok else {
                return ArchiveError("Der Stand von „\(name)“ ließ sich nicht mit GitHub abgleichen (\(GitHubCLI.firstLine(f))) – es wurde nichts geändert.", hint: "Netz prüfen, dann nochmal.")
            }
        }
        let dirty = GitSync.gitDirtyCount(in: folder)
        if dirty > 0 {
            return ArchiveError("„\(name)“ hat auf diesem Rechner \(dirty == 1 ? "1 ungesicherte Änderung" : "\(dirty) ungesicherte Änderungen").", hint: "Erst „Stand sichern“ (rb park \(name)), dann nochmal archivieren.")
        }
        if GitSync.runGit(["rev-parse", "--verify", "--quiet", "refs/stash"], cwd: folder).ok {
            return ArchiveError("„\(name)“ hat beiseitegelegte Änderungen (git stash), die nicht auf GitHub liegen.", hint: "Erst zurückholen und sichern (git stash pop, dann rb park \(name)) oder verwerfen.")
        }

        let exclude = ["--not", "--remotes=origin", "--glob=refs/relaybox/*"]
        func missing(_ ref: String) -> Int {
            let r = GitSync.runGit(["rev-list", "--count", ref] + exclude, cwd: folder)
            return r.ok ? Int(r.stdout.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0 : 0
        }
        var unpushed: [String] = []
        var localOnly: [String] = []
        let branches = GitSync.runGit(["for-each-ref", "--format=%(refname)%09%(refname:short)%09%(upstream:short)", "refs/heads"], cwd: folder)
        for line in branches.stdout.split(separator: "\n") {
            let cols = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard cols.count >= 2 else { continue }
            let n = missing(cols[0])
            guard n > 0 else { continue }
            let label = "„\(cols[1])“ (\(n == 1 ? "1 Änderung" : "\(n) Änderungen"))"
            if cols.count >= 3, !cols[2].isEmpty { unpushed.append(label) } else { localOnly.append(label) }
        }
        if !GitSync.runGit(["symbolic-ref", "-q", "HEAD"], cwd: folder).ok {
            let n = missing("HEAD")
            if n > 0 {
                return ArchiveError("„\(name)“ steht auf einem losgelösten Stand mit \(n == 1 ? "1 Änderung" : "\(n) Änderungen"), die nicht auf GitHub liegen.", hint: "Erst einen Zweig dafür anlegen und hochladen (git switch -c <Name>, dann rb park \(name)).")
            }
        }
        if !unpushed.isEmpty {
            return ArchiveError("In „\(name)“ liegen Änderungen, die noch nicht auf GitHub sind: Zweig \(unpushed.joined(separator: ", Zweig ")).", hint: "Erst hochladen (git push) oder „Stand sichern“ (rb park \(name) – sichert den gerade offenen Zweig), dann nochmal archivieren.")
        }
        if !localOnly.isEmpty {
            return ArchiveError("In „\(name)“ gibt es Zweige nur auf diesem Rechner: \(localOnly.joined(separator: ", ")).", hint: "Erst hochladen (git push -u origin <Zweig>) oder mit rb park sichern – oder den Zweig löschen, dann nochmal.")
        }
        return nil
    }
    #endif

    private func refuseLegacyPool() throws {
        if LegacyPoolImport.isLegacyPool(pool.rootURL.path) {
            throw ArchiveError("Dieser Pool ist im älteren roam/Signalbox-Format – Relaybox ändert seine Projektliste nicht.", hint: "Erst einen neuen Pool setzen und mit rb pool importieren übernehmen.")
        }
    }

    /// `~/…` instead of the full home path.
    public static func displayPath(_ path: String) -> String {
        let home = NSHomeDirectory()
        if path == home { return "~" }
        if path.hasPrefix(home + "/") { return "~" + path.dropFirst(home.count) }
        return path
    }
}
