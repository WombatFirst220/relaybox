import Foundation

/// What the pool remembers about an archived project (`archive/<Name>.json`), so every machine sees it and
/// „Wieder aktivieren“ can put it back where it was. The project's backlog stays in `projects/<Name>/` meanwhile – or,
/// when it is shared, on its branch in the project's repository (`backlog`; read-only while the repository is archived).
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
    /// Where the backlog lay when it was archived – only for a shared one (nil: private, or a record of an older
    /// version). Archiving keeps it here so „Wieder aktivieren“ and „Stand holen“ on the other machines know that a copy
    /// of the shared backlog belongs to the project. Read tolerantly: a broken entry is nil, never a lost record.
    public var backlog: BacklogSetting?

    public init(
        name: String,
        remote: String,
        slug: String,
        relativePath: String? = nil,
        category: String? = nil,
        previousVisibility: String,
        archivedAt: Date = Date(),
        machine: String,
        backlog: BacklogSetting? = nil
    ) {
        self.name = name
        self.remote = remote
        self.slug = slug
        self.relativePath = relativePath
        self.category = category
        self.previousVisibility = previousVisibility
        self.archivedAt = archivedAt
        self.machine = machine
        self.backlog = backlog
    }

    private enum CodingKeys: String, CodingKey {
        case name, remote, slug, relativePath, category, previousVisibility, archivedAt, machine, backlog
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decode(String.self, forKey: .name)
        remote = try c.decode(String.self, forKey: .remote)
        slug = try c.decode(String.self, forKey: .slug)
        relativePath = try c.decodeIfPresent(String.self, forKey: .relativePath)
        category = try c.decodeIfPresent(String.self, forKey: .category)
        previousVisibility = try c.decode(String.self, forKey: .previousVisibility)
        archivedAt = try c.decode(Date.self, forKey: .archivedAt)
        machine = try c.decode(String.self, forKey: .machine)
        // written by other machines and versions: what can't be read is „not shared“, the record stays
        backlog = (try? c.decodeIfPresent(BacklogSetting.self, forKey: .backlog)) ?? nil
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
    /// Records the sync service keeps only online are not opened (and so not listed).
    public func loadArchiveRecords() -> [ArchiveRecord] {
        guard let files = try? PoolFile.list(archiveDir, root: rootURL) else { return [] }
        let memo = PoolFile.FolderMemo()
        var byName: [String: ArchiveRecord] = [:]
        for url in files where url.pathExtension == "json" {
            guard let data = (try? PoolFile.readIfPresent(url, root: rootURL, memo: memo)) ?? nil,
                  let rec = try? Self.archiveDecoder.decode(ArchiveRecord.self, from: data),
                  PoolPath.isSafeComponent(rec.name) else { continue }  // the name is a project folder again on reactivation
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
        try refuseIfMoved(writing: Self.archiveFileName(record.name))
        try PoolFile.makeFolder(archiveDir, root: rootURL)
        let data = try Self.archiveEncoder.encode(record)
        try PoolFile.write(data, to: archiveDir.appendingPathComponent(Self.archiveFileName(record.name)), root: rootURL)
    }

    /// Removes the record of `name`, sync conflict copies included. Throws (and removes nothing) when the archive
    /// folder or the record's own file lies only online or can't be read – the record might stay behind unseen.
    public func removeArchiveRecord(named name: String) throws {
        try refuseIfMoved(writing: Self.archiveFileName(name))
        let files: [URL]
        do {
            files = try PoolFile.list(archiveDir, root: rootURL)
        } catch let error as PoolError {
            throw error
        } catch {
            return
        }
        let ownFile = Self.archiveFileName(name).lowercased()
        let memo = PoolFile.FolderMemo()
        var remove: [URL] = []
        for url in files {
            let fileName = url.lastPathComponent
            let target = Self.placeholderTarget(fileName) ?? fileName
            guard URL(fileURLWithPath: target).pathExtension == "json" else { continue }
            let data: Data
            do {
                if target != fileName { throw PoolError.notLocal(target, PoolFile.suffixService(fileName: fileName) ?? .other(name: nil)) }
                guard let read = try PoolFile.readIfPresent(url, root: rootURL, memo: memo) else { continue }
                data = read
            } catch {
                // the record's own file must be readable; other records that can't be read are left alone
                if target.lowercased() == ownFile { throw error }
                continue
            }
            guard let rec = try? Self.archiveDecoder.decode(ArchiveRecord.self, from: data),
                  rec.name.lowercased() == name.lowercased() else { continue }
            remove.append(url)
        }
        for url in remove { try PoolFile.remove(url, root: rootURL) }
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
    /// The project's backlog is shared (it stays on its branch in the repository); nil: private in the pool.
    public let backlog: BacklogSetting?
    /// The copy of the shared backlog on this machine that goes to the trash with the folder (nil: none here).
    public let backlogCopy: String?

    public var wasPublic: Bool { previousVisibility.uppercased() == "PUBLIC" }
    public var isSharedBacklog: Bool { backlog?.isShared == true }

    /// Where the backlog stays, for the lines of `rb` and the app: „sein Backlog bleibt im Pool erhalten“ /
    /// „seine 2 offenen Vorhaben bleiben im Repo (nur noch lesbar)“.
    static func backlogStays(openItems: Int, shared: Bool) -> String {
        let place = shared ? "im Repo (nur noch lesbar)" : "im Pool erhalten"
        switch openItems {
        case 0: return "sein Backlog bleibt \(place)"
        case 1: return "sein offenes Vorhaben bleibt \(place)"
        default: return "seine \(openItems) offenen Vorhaben bleiben \(place)"
        }
    }

    /// Already archived and public on GitHub (archived outside Relaybox): it stays public – an archived repository
    /// can't change its visibility any more.
    public var staysPublic: Bool { github.isArchived && github.isPublic }

    /// The visibility on GitHub once archived: a public repository is switched to private first – unless it is
    /// archived already.
    public var visibilityAfterwards: String { github.isPublic && !github.isArchived ? "PRIVATE" : github.visibility }

    /// What happens on GitHub, in everyday language (shared by `rb` and the app).
    public var githubText: String {
        if staysPublic {
            return "\(slug.full) ist auf GitHub schon archiviert und öffentlich – das bleibt so (ein archiviertes Repo lässt sich nicht mehr umschalten)."
        }
        if github.isArchived { return "\(slug.full) ist auf GitHub schon archiviert – das bleibt so." }
        if github.isPublic { return "\(slug.full) ist öffentlich – wird auf GitHub privat geschaltet und dann archiviert (nur noch lesbar)." }
        return "\(slug.full) wird auf GitHub archiviert (nur noch lesbar) und bleibt \(GitHubCLI.visibilityLabel(github.visibility))."
    }

    /// How it comes back, in everyday language.
    public var comebackText: String {
        "Zurückholen geht jederzeit mit „Wieder aktivieren“ – Relaybox ändert dabei die Sichtbarkeit nicht, das Repo bleibt dann \(GitHubCLI.visibilityLabel(visibilityAfterwards))."
    }

    /// What will happen, line by line, in everyday language.
    public var summary: [String] {
        var out: [String] = ["GitHub: \(githubText)"]
        if isInRelaybox {
            let cat = category.map { " (Kategorie \($0))" } ?? ""
            let items = Self.backlogStays(openItems: openItems, shared: isSharedBacklog)
            out.append("Relaybox: „\(project.name)“ verschwindet aus der Projektliste\(cat) – \(items).")
        } else {
            out.append("Relaybox: „\(project.name)“ ist schon aus der Projektliste genommen.")
        }
        if folderExists {
            out.append("Ordner: \(ProjectArchive.displayPath(localFolder)) kommt auf diesem Rechner in den Papierkorb; auf anderen Rechnern beim nächsten „Stand holen“, sobald dort alles gesichert ist.")
        } else {
            out.append("Ordner: liegt auf diesem Rechner nicht vor – hier kommt nichts in den Papierkorb.")
        }
        if isSharedBacklog {
            out.append(backlogCopy != nil
                ? "Backlog: Die Kopie des gemeinsamen Backlogs kommt auf diesem Rechner in den Papierkorb; auf anderen Rechnern beim nächsten „Stand holen“, sobald dort nichts mehr auf die Übertragung wartet."
                : "Backlog: Auf diesem Rechner liegt keine Kopie des gemeinsamen Backlogs; auf anderen Rechnern kommt sie beim nächsten „Stand holen“ in den Papierkorb, sobald dort nichts mehr auf die Übertragung wartet.")
        }
        out.append("Zurückholen: jederzeit mit „Wieder aktivieren“ (rb reaktivieren \(project.name)) – Relaybox ändert dabei die Sichtbarkeit nicht, das Repo bleibt dann \(GitHubCLI.visibilityLabel(visibilityAfterwards)).")
        return out
    }
}

/// What happened. `problems` is empty when everything went through; otherwise it says honestly what is still
/// missing – running the same command again picks up where it stopped. `problems` speaks to the terminal,
/// `appProblems` says the same in the Mac app's words.
public struct ArchiveReport: Sendable {
    public var name: String
    public var slug: GitHubSlug
    public var lines: [String] = []
    public var problems: [String] = []
    public var appProblems: [String] = []
    public var trashedTo: String?
    public var complete: Bool { problems.isEmpty }

    mutating func problem(_ text: String, cli: String, app: String) {
        problems.append(cli.isEmpty ? text : "\(text) \(cli)")
        appProblems.append(app.isEmpty ? text : "\(text) \(app)")
    }
}

public struct ReactivationReport: Sendable {
    public var name: String
    public var slug: GitHubSlug
    public var lines: [String] = []
    public var problems: [String] = []
    public var appProblems: [String] = []
    public var complete: Bool { problems.isEmpty }

    mutating func problem(_ text: String, cli: String, app: String) {
        problems.append(cli.isEmpty ? text : "\(text) \(cli)")
        appProblems.append(app.isEmpty ? text : "\(text) \(app)")
    }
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
    /// The project is still in the project list: an archiving that stopped half-way (e.g. GitHub failed).
    public var stillInProjectList: Bool = false
    /// The project's folder still lies on this machine although the project is out of the list (the trash failed,
    /// or it was archived on another machine).
    public var leftoverFolder: String?

    public var id: String { slug.full.lowercased() }
    public var name: String { record?.name ?? slug.repo }
    public var isRelayboxProject: Bool { record != nil }
    /// Its backlog was shared: it stays on its branch in the repository, not in the pool (`openItems` isn't known then).
    public var isSharedBacklog: Bool { record?.backlog?.isShared == true }
    /// Relaybox switched it from public to private (not shown while it is public anyway).
    public var wasPublic: Bool { (record?.wasPublic ?? false) && repo?.isPublic != true }
    /// Archiving can be finished from the archive (repeating it picks up where it stopped).
    public var canFinishArchiving: Bool { record != nil && (stillInProjectList || leftoverFolder != nil) }

    /// Short warnings, the same words in `rb archiv` and the app.
    public var warnings: [String] {
        var out: [String] = []
        if stillInProjectList {
            out.append("Archivieren nicht abgeschlossen")
        } else if isArchivedOnGitHub == false {
            out.append("auf GitHub nicht archiviert")
        }
        if leftoverFolder != nil { out.append("Ordner liegt noch auf diesem Rechner") }
        return out
    }
}

/// The folder of an archived project that still lies on this machine (archived elsewhere, or the trash failed).
public struct LeftoverFolder: Sendable {
    public var record: ArchiveRecord
    public var folder: String
    /// Changed files in it (without the backlog mirror).
    public var dirtyCount: Int

    public init(record: ArchiveRecord, folder: String, dirtyCount: Int) {
        self.record = record
        self.folder = folder
        self.dirtyCount = dirtyCount
    }

    /// The warning `rb status` shows for it.
    public var notice: String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "de_DE")
        f.dateFormat = "dd.MM.yyyy"
        let changed = dirtyCount == 0 ? "" : dirtyCount == 1 ? " (1 Datei geändert)" : " (\(dirtyCount) Dateien geändert)"
        return "„\(record.name)“ wurde am \(f.string(from: record.archivedAt)) auf \(record.machine) archiviert – "
            + "der Ordner \(ProjectArchive.displayPath(folder)) liegt hier noch\(changed)."
    }

    /// What can be done about it (terminal).
    public var hint: String {
        "Aufräumen: rb archivieren \(record.name)  ·  Weiterarbeiten: rb reaktivieren \(record.name)"
    }
}

/// What „Stand holen“ did with the leftover folder of a project archived on another machine – or with the copy of its
/// shared backlog on this machine (`backlogCopy`).
public struct LeftoverCleanup: Sendable {
    public enum Outcome: Equatable, Sendable {
        /// In the trash (the new location, when known).
        case trashed(String?)
        /// Left where it was: why (one sentence).
        case kept(String)
        /// The copy of the shared backlog stays: so many changes in it still wait to be carried.
        case waiting(Int)
        /// Gone, but not into the trash (`Trash.Outcome.deletedForGood`): why (one sentence).
        case deletedForGood(String)
    }

    public let record: ArchiveRecord
    /// The folder of the project; nil when this is about the copy of its shared backlog.
    public let leftover: LeftoverFolder?
    /// The copy of the shared backlog (`SharedBacklog.copyDir`); nil when this is about the folder.
    public let backlogCopy: String?
    public let outcome: Outcome

    public init(leftover: LeftoverFolder, outcome: Outcome) {
        self.record = leftover.record
        self.leftover = leftover
        self.backlogCopy = nil
        self.outcome = outcome
    }

    public init(record: ArchiveRecord, backlogCopy: String, outcome: Outcome) {
        self.record = record
        self.leftover = nil
        self.backlogCopy = backlogCopy
        self.outcome = outcome
    }

    public var name: String { record.name }
    public var wasTrashed: Bool { if case .trashed = outcome { return true } else { return false } }

    /// The line `rb sync` and the app show for it.
    public var line: String {
        guard let leftover else {
            switch outcome {
            case .trashed:
                return "„\(name)“ ist archiviert (auf \(record.machine)) – die Kopie seines gemeinsamen Backlogs liegt jetzt im Papierkorb."
            case .kept(let why):
                return "„\(name)“ ist archiviert, die Kopie seines gemeinsamen Backlogs bleibt liegen: \(Self.sentence(why))"
            case .waiting(let n):
                return ProjectArchive.copyWaitingMessage(name: name, waiting: n)
            case .deletedForGood(let why):
                return "„\(name)“ ist archiviert, die Kopie seines gemeinsamen Backlogs ist weg, aber nicht im Papierkorb: \(Self.sentence(why))"
            }
        }
        let folder = ProjectArchive.displayPath(leftover.folder)
        switch outcome {
        case .trashed:
            return "„\(name)“ ist archiviert (auf \(leftover.record.machine)) – der Ordner \(folder) liegt jetzt im Papierkorb."
        case .kept(let why):
            return "„\(name)“ ist archiviert, der Ordner \(folder) bleibt liegen: \(Self.sentence(why))"
        case .waiting(let n):
            return "„\(name)“ ist archiviert, der Ordner \(folder) bleibt liegen: \(n == 1 ? "1 Änderung wartet" : "\(n) Änderungen warten") noch."
        case .deletedForGood(let why):
            return "„\(name)“ ist archiviert, der Ordner \(folder) ist weg, aber nicht im Papierkorb: \(Self.sentence(why))"
        }
    }

    /// What can be done about a kept folder or copy (terminal); nil once it is in the trash.
    public var hint: String? {
        if wasTrashed { return nil }
        if case .deletedForGood = outcome { return nil }  // nothing left to do
        if let leftover { return leftover.hint }
        if case .waiting = outcome {
            return "Übertragen geht erst wieder, wenn das Projekt aktiv ist: rb reaktivieren \(name)"
        }
        return "Selbst in den Papierkorb legen, wenn sie nicht mehr gebraucht wird: \(ProjectArchive.displayPath(backlogCopy ?? ""))"
    }

    private static func sentence(_ text: String) -> String {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let last = t.last else { return t }
        return ".!?".contains(last) ? t : t + "."
    }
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

    // MARK: Leftover folders

    /// Archived projects whose git folder still lies on this machine although the project is out of the list –
    /// archived on another machine (the pool took it out of the list here), or the trash failed. Only the pool and
    /// the local folders are read: no `gh`, no network.
    public func leftoverFolders() -> [LeftoverFolder] {
        let records = pool.loadArchiveRecords()
        // an unreadable project list mustn't make every archived project look out of the list
        guard !records.isEmpty, let projects = try? pool.readProjects() else { return [] }
        let listed = Set(projects.map { $0.name.lowercased() })
        return records.compactMap { record in
            guard !listed.contains(record.name.lowercased()) else { return nil }
            let entry = ProjectEntry(name: record.name, remote: record.remote, relativePath: record.relativePath)
            // a folder of another system's machine (`isForeignPath`) doesn't lie here
            guard !entry.isForeignPath else { return nil }
            let folder = entry.localPath(projectsDir: projectsDir)
            guard GitSync.isGitProject(at: folder) else { return nil }
            return LeftoverFolder(record: record, folder: folder, dirtyCount: GitSync.gitDirtyCount(in: folder))
        }
    }

    /// „Stand holen“ over all projects (`rb sync`, cockpit, app) tidies up after archiving on another machine: each
    /// leftover folder goes to the trash – only after the same check as archiving itself (fetched from GitHub first:
    /// no open or set-aside changes, every commit on GitHub). A folder with anything unsaved stays where it is, with
    /// the reason. Never deletes: the trash only.
    /// The copy of a shared backlog goes the same way (`leftoverBacklogCopies`) – unless changes in it still wait to be
    /// carried: then it stays, with the number.
    public func cleanUpLeftoverFolders() -> [LeftoverCleanup] {
        let folders = leftoverFolders().map { leftover in
            let name = leftover.record.name
            if let problem = Self.localSafetyProblem(folder: leftover.folder, name: name, slug: leftover.record.githubSlug, fetch: true, repoIsArchived: true) {
                return LeftoverCleanup(leftover: leftover, outcome: .kept(problem.message))
            }
            switch trash(URL(fileURLWithPath: leftover.folder)) {
            case .trashed(let path): return LeftoverCleanup(leftover: leftover, outcome: .trashed(path))
            case .left(let why), .leftForGood(let why): return LeftoverCleanup(leftover: leftover, outcome: .kept(why))
            case .deletedForGood(let why): return LeftoverCleanup(leftover: leftover, outcome: .deletedForGood(why))
            }
        }
        let copies = leftoverBacklogCopies().map { record, copy in
            LeftoverCleanup(record: record, backlogCopy: copy.path, outcome: trashBacklogCopy(copy))
        }
        return folders + copies
    }

    /// Archived projects whose backlog was shared (`ArchiveRecord.backlog`) and whose copy of it still lies in this
    /// machine's state folder although the project is out of the list. A copy of another repository under the same
    /// name (a project of another pool) is left alone. No network.
    func leftoverBacklogCopies() -> [(record: ArchiveRecord, copy: URL)] {
        let records = pool.loadArchiveRecords().filter { $0.backlog?.isShared == true }
        guard !records.isEmpty, let projects = try? pool.readProjects() else { return [] }
        let listed = Set(projects.map { $0.name.lowercased() })
        return records.compactMap { record in
            guard !listed.contains(record.name.lowercased()) else { return nil }
            let copy = SharedBacklog.copyDir(project: record.name, stateDir: pool.stateDir)
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: copy.path, isDirectory: &isDir), isDir.boolValue,
                  Self.copyBelongs(copy, to: record) else { return nil }
            return (record, copy)
        }
    }

    /// The copy was made for the repository of `record`: its `<Projekt>.herkunft` (else its `origin`) names the same
    /// address – or its `origin` is an SSH alias of this machine for the same GitHub repository.
    static func copyBelongs(_ copy: URL, to record: ArchiveRecord) -> Bool {
        let expected = SharedBacklog.normalizedRemote(record.remote)
        if !expected.isEmpty, SharedBacklog.foreignAddress(of: copy) == expected { return true }
        let origin = SharedBacklog.originURL(of: copy)
        guard let slug = record.githubSlug, !origin.isEmpty else { return false }
        return GitHubSlug.parseResolvingAliases(remote: origin)?.sameRepo(as: slug) == true
    }

    /// Takes the copy of a shared backlog to the trash – under its lock and only when nothing in it waits to be carried
    /// – and removes its `<Projekt>.herkunft` and `<Projekt>.lock`. Never deletes the copy itself.
    func trashBacklogCopy(_ copy: URL) -> LeftoverCleanup.Outcome {
        let outcome: LeftoverCleanup.Outcome
        do {
            outcome = try SharedBacklog.withLock(copy: copy) { () -> LeftoverCleanup.Outcome in
                let waiting = SharedBacklog.pendingCount(in: copy)
                if waiting > 0 { return .waiting(waiting) }
                switch trash(copy) {
                case .trashed(let path): return .trashed(path)
                case .left(let why), .leftForGood(let why): return .kept(why)
                case .deletedForGood(let why): return .deletedForGood(why)
                }
            }
        } catch {
            return .kept(error.localizedDescription)
        }
        // the copy is gone (in the trash, or deleted for good by Windows): its files next to it go as well
        switch outcome {
        case .trashed, .deletedForGood:
            try? FileManager.default.removeItem(at: SharedBacklog.originFile(copy: copy))
            try? FileManager.default.removeItem(at: SharedBacklog.siblingFile(of: copy, suffix: "lock"))
            pool.forgetBacklogPlaces()
        case .kept, .waiting:
            break
        }
        return outcome
    }

    /// „Am gemeinsamen Backlog von „wetterstation“ warten auf diesem Rechner noch 2 Änderungen – die Kopie bleibt liegen.“
    static func copyWaitingMessage(name: String, waiting n: Int) -> String {
        "Am gemeinsamen Backlog von „\(name)“ \(n == 1 ? "wartet" : "warten") auf diesem Rechner noch "
            + "\(n == 1 ? "1 Änderung" : "\(n) Änderungen") – die Kopie bleibt liegen."
    }

    /// „Am gemeinsamen Backlog von „wetterstation“ warten noch 2 Änderungen auf die Übertragung – erst „Stand holen“, dann
    /// nochmal.“ – what keeps archiving from going ahead.
    static func pendingBacklogError(name: String, waiting n: Int) -> ArchiveError {
        ArchiveError(
            "Am gemeinsamen Backlog von „\(name)“ \(n == 1 ? "wartet" : "warten") noch \(n == 1 ? "1 Änderung" : "\(n) Änderungen") "
                + "auf die Übertragung – erst „Stand holen“, dann nochmal.",
            hint: "Stand holen: rb sync \(name)",
            appHint: ""
        )
    }

    /// The shared backlog of `name` as archiving sees it: its setting (nil: private) and the copy on this machine that
    /// goes to the trash (nil: none, or a copy of another repository – that one isn't touched). Throws when the setting
    /// can't be read (whether the backlog is shared is unknown then) or changes in the copy still wait to be carried.
    func sharedBacklogForArchive(_ name: String) throws -> (setting: BacklogSetting?, copy: URL?) {
        let setting: BacklogSetting
        do {
            setting = try pool.backlogSetting(of: name)
        } catch {
            throw ArchiveError(
                "Die Einstellungen im Pool sind gerade nicht lesbar – Relaybox weiß nicht, wo das Backlog von „\(name)“ liegt, und hat nichts geändert.",
                hint: "Ist der Sync-Ordner erreichbar? Dann nochmal."
            )
        }
        guard setting.isShared else { return (nil, nil) }
        let place = pool.place(name)
        guard place.readProblem == nil, place.isShared else { return (setting, nil) }
        let waiting = SharedBacklog.pendingCount(in: place.root)
        if waiting > 0 { throw Self.pendingBacklogError(name: name, waiting: waiting) }
        return (setting, place.root)
    }

    // MARK: Archive

    /// Checks everything without changing anything. Throws (one sentence + what to do) when archiving must not go
    /// ahead: unknown project, no GitHub repository, `gh` missing or logged out, or work on this machine that isn't
    /// on GitHub yet.
    public func prepareArchive(_ query: String) throws -> ArchivePlan {
        try refuseLegacyPool()
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else {
            throw ArchiveError("Welches Projekt? Bitte den Namen angeben.", hint: "rb status zeigt alle Projekte.", appHint: "Die Projekte stehen links in der Seitenleiste.")
        }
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
            let guess = "Meintest du \(similar.map { "„\($0)“" }.joined(separator: " oder "))? Den Namen bitte genau angeben."
            throw ArchiveError(
                "Ein Projekt „\(q)“ gibt es in Relaybox nicht.",
                hint: similar.isEmpty ? "rb status zeigt alle Projekte." : guess,
                appHint: similar.isEmpty ? "" : guess
            )
        }
        let folder = entry.localPath(projectsDir: projectsDir)
        // a folder of another system's machine (`isForeignPath`) doesn't lie here
        let folderExists = !entry.isForeignPath && FileManager.default.fileExists(atPath: folder)
        let localSlug = folderExists ? Self.originSlug(in: folder) : nil
        guard let slug = GitHubSlug.parseResolvingAliases(remote: entry.remote) ?? localSlug ?? record?.githubSlug else {
            throw ArchiveError(
                "„\(entry.name)“ liegt nicht auf GitHub – archivieren geht nur für Projekte mit einem Repo auf github.com.",
                hint: "Ohne GitHub lässt es sich mit „Aus Relaybox entfernen“ (rb projekt entfernen \(entry.name)) herausnehmen.",
                appHint: "Ohne GitHub lässt es sich mit „Aus Relaybox entfernen“ herausnehmen."
            )
        }
        if let problem = Self.recordClash(record, name: entry.name, slug: slug) { throw problem }
        if let problem = gh.readinessProblem() { throw problem.nothingChanged }
        let state = try gh.repoState(slug).get()
        if let problem = Self.localSafetyProblem(folder: folder, name: entry.name, slug: slug, fetch: true, repoIsArchived: state.isArchived) { throw problem }
        let backlog = try sharedBacklogForArchive(entry.name)
        return ArchivePlan(
            project: entry,
            slug: slug,
            github: state,
            previousVisibility: record?.previousVisibility ?? state.visibility,
            category: pool.loadOrganization().category(of: entry.name) ?? record?.category,
            localFolder: folder,
            folderExists: folderExists,
            openItems: pool.openItemCount(project: entry.name),
            isInRelaybox: inRelaybox,
            backlog: backlog.setting ?? record?.backlog,
            backlogCopy: backlog.copy?.path
        )
    }

    /// An archive record of the same name for another repository (an older project of that name, archived earlier):
    /// it must not be overwritten – its category and earlier visibility would be lost.
    private static func recordClash(_ record: ArchiveRecord?, name: String, slug: GitHubSlug) -> ArchiveError? {
        guard let record, record.githubSlug?.sameRepo(as: slug) != true else { return nil }
        return ArchiveError(
            "Im Archiv liegt schon ein anderes Projekt „\(record.name)“ (\(record.slug)) – es wurde nichts geändert.",
            hint: "Erst das alte wieder aktivieren (rb reaktivieren \(record.slug)) oder dieses Projekt umbenennen, dann nochmal.",
            appHint: "Erst das alte im Archiv wieder aktivieren oder dieses Projekt umbenennen, dann nochmal."
        )
    }

    /// Carries out a plan: record in the pool → GitHub private (if public) → GitHub archived → out of the project
    /// list → folder to the trash. Throws when nothing was changed; partial results come back as `problems`.
    public func archive(_ plan: ArchivePlan) throws -> ArchiveReport {
        let name = plan.project.name
        let slug = plan.slug
        var report = ArchiveReport(name: name, slug: slug)
        // someone may have worked in the folder while the confirmation was open
        if let problem = Self.localSafetyProblem(folder: plan.localFolder, name: name, slug: slug, fetch: false, repoIsArchived: plan.github.isArchived) { throw problem }
        // … or changed the shared backlog
        let backlog = try sharedBacklogForArchive(name)
        let existing = pool.loadArchiveRecord(named: name)
        if let problem = Self.recordClash(existing, name: name, slug: slug) { throw problem }
        let retryListed = (cli: "Nochmal: rb archivieren \(name)", app: "Nochmal über „Archivieren …“ im Kontextmenü des Projekts.")

        // 1. The record first: it outlives every later failure and keeps „war öffentlich“ for the next run.
        let createdRecord = existing == nil
        let record = ArchiveRecord(
            name: name,
            remote: plan.project.remote.isEmpty ? slug.httpsRemote : plan.project.remote,
            slug: slug.full,
            relativePath: plan.project.relativePath,
            category: plan.category,
            previousVisibility: plan.previousVisibility,
            machine: machine,
            // before the project leaves the list: reactivating and the other machines need to know it was shared
            backlog: backlog.setting ?? existing?.backlog ?? plan.backlog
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
        case .failure(let e): undoRecord(); throw e.nothingChanged
        }
        if state.isArchived {
            report.lines.append(state.isPublic
                ? "Auf GitHub war \(slug.full) schon archiviert – es bleibt öffentlich."
                : "Auf GitHub war \(slug.full) schon archiviert.")
        } else {
            var madePrivate = false
            if state.isPublic {
                let r = gh.makePrivate(slug)
                guard r.ok else {
                    undoRecord()
                    throw ArchiveError("GitHub hat \(slug.full) nicht auf privat geschaltet (\(GitHubCLI.firstLine(r))) – es wurde nichts geändert.", hint: "Dafür braucht es Admin-Rechte am Repo; gh auth status zeigt die Anmeldung.", appHint: Self.adminAppHint)
                }
                madePrivate = true
            }
            let a = gh.archive(slug)
            guard a.ok else {
                guard madePrivate else {
                    undoRecord()
                    throw ArchiveError("GitHub hat \(slug.full) nicht archiviert (\(GitHubCLI.firstLine(a))) – es wurde nichts geändert.", hint: "Dafür braucht es Admin-Rechte am Repo; gh auth status zeigt die Anmeldung.", appHint: Self.adminAppHint)
                }
                report.lines.append("Auf GitHub privat geschaltet: \(slug.full).")
                report.problem("Archivieren auf GitHub ging nicht (\(GitHubCLI.firstLine(a))) – das Projekt bleibt in Relaybox, der Ordner bleibt liegen.", cli: retryListed.cli, app: retryListed.app)
                return report
            }
            report.lines.append(madePrivate ? "Auf GitHub privat geschaltet und archiviert: \(slug.full)." : "Auf GitHub archiviert: \(slug.full) (war schon \(GitHubCLI.visibilityLabel(state.visibility))).")
        }

        // 3. Out of the project list and its category; the backlog stays in the pool (or on its branch in the repository).
        let listed = pool.loadProjects().contains { $0.name == name } || pool.loadOrganization().category(of: name) != nil
        if listed {
            do {
                try pool.removeProject(named: name, keepSettings: true)  // a reactivated project has its AIs and models again
            } catch {
                report.problem("„\(name)“ ließ sich nicht aus der Projektliste nehmen (\(error.localizedDescription)) – der Ordner bleibt deshalb liegen.", cli: retryListed.cli, app: retryListed.app)
                return report
            }
        }
        let shared = record.backlog?.isShared == true
        let place = shared ? "im Repo (nur noch lesbar)" : "im Pool"
        let items = plan.openItems == 0 ? "das Backlog bleibt \(place)" : "\(plan.openItems == 1 ? "1 offenes Vorhaben bleibt" : "\(plan.openItems) offene Vorhaben bleiben") \(place)"
        report.lines.append("„\(name)“ ist aus Relaybox genommen – \(items).")

        // 4. The folder, only on this machine, and only to the trash.
        let folderURL = URL(fileURLWithPath: plan.localFolder)
        if FileManager.default.fileExists(atPath: folderURL.path) {
            switch trash(folderURL) {
            case .trashed(let path):
                report.trashedTo = path
                report.lines.append("Der Ordner liegt im Papierkorb\(path.map { " (\(Self.displayPath($0)))" } ?? "").")
            case .left(let why):
                report.problem(
                    "Der Ordner \(Self.displayPath(plan.localFolder)) blieb liegen: \(why).",
                    cli: "Selbst in den Papierkorb legen – oder nochmal: rb archivieren \(name)",
                    app: "Selbst in den Papierkorb legen – oder im Archiv nochmal „Fertig archivieren …“."
                )
            case .leftForGood(let why):
                // Trying again would fail the same way – no "nochmal".
                let hint = "Selbst wegräumen, wenn er nicht mehr gebraucht wird."
                report.problem("Der Ordner \(Self.displayPath(plan.localFolder)) blieb liegen: \(why).", cli: hint, app: hint)
            case .deletedForGood(let why):
                let hint = "Nichts mehr zu tun – aus dem Papierkorb lässt er sich nicht zurückholen."
                report.problem("Der Ordner \(Self.displayPath(plan.localFolder)) ist weg, aber nicht im Papierkorb: \(why).",
                               cli: hint, app: hint)
            }
        } else {
            report.lines.append("Auf diesem Rechner lag kein Ordner – nichts in den Papierkorb.")
        }

        // 5. The copy of the shared backlog on this machine, only to the trash – the backlog itself stays in the repository.
        if let copy = backlog.copy, FileManager.default.fileExists(atPath: copy.path) {
            switch trashBacklogCopy(copy) {
            case .trashed:
                report.lines.append("Die Kopie des gemeinsamen Backlogs liegt im Papierkorb.")
            case .waiting(let n):
                // written into meanwhile: kept, the changes would be lost otherwise
                let text = Self.copyWaitingMessage(name: name, waiting: n)
                report.problem(text, cli: "Übertragen geht erst wieder nach dem Wieder-Aktivieren (rb reaktivieren \(name)).",
                               app: "Übertragen geht erst wieder nach dem Wieder-Aktivieren.")
            case .kept(let why):
                let hint = "Selbst in den Papierkorb legen, wenn sie nicht mehr gebraucht wird."
                report.problem("Die Kopie des gemeinsamen Backlogs (\(Self.displayPath(copy.path))) blieb liegen: \(why).", cli: hint, app: hint)
            case .deletedForGood(let why):
                // only a copy: the backlog itself stays in the repository
                report.lines.append("Die Kopie des gemeinsamen Backlogs ist weg, aber nicht im Papierkorb (\(why)) – das Backlog selbst bleibt im Repo.")
            }
        }
        return report
    }

    /// GitHub refused a change of the repository: the app's words for „gh auth status zeigt die Anmeldung“.
    static let adminAppHint = "Dafür braucht es Admin-Rechte am Repo – und die GitHub CLI muss mit diesem Konto angemeldet sein."
    /// Where the app shows all archived repositories (the terminal says `rb archiv`).
    static let archiveListAppHint = "Alle archivierten Repos zeigt das „Archiv“ in der Seitenleiste."

    // MARK: List

    /// Every archived repository of the logged-in GitHub account and its organizations, merged with the pool's
    /// records. Without `gh` (or offline) only the records are listed and `githubProblem` says why.
    public func listArchived() -> ArchiveListing {
        let records = pool.loadArchiveRecords()
        let projects = pool.loadProjects()
        var problem = gh.readinessProblem()
        var repos: [GitHubCLI.ArchivedRepo] = []
        if problem == nil {
            switch archivedRepos(alsoOwners: records.compactMap { $0.githubSlug?.owner }) {
            case .success(let list): repos = list
            case .failure(let e): problem = e
            }
        }
        func entry(_ slug: GitHubSlug, repo: GitHubCLI.ArchivedRepo?, record: ArchiveRecord?, onGitHub: Bool?) -> ArchiveEntry {
            var e = ArchiveEntry(slug: slug, repo: repo, record: record, openItems: 0, isArchivedOnGitHub: onGitHub)
            guard let record else { return e }
            e.openItems = pool.openItemCount(project: record.name)
            let project = projects.first { $0.name.lowercased() == record.name.lowercased() }
            e.stillInProjectList = project != nil
            if project == nil {
                let entry = ProjectEntry(name: record.name, remote: record.remote, relativePath: record.relativePath)
                let folder = entry.localPath(projectsDir: projectsDir)
                if !entry.isForeignPath, FileManager.default.fileExists(atPath: folder) { e.leftoverFolder = folder }
            }
            return e
        }
        var used = Set<String>()
        var entries: [ArchiveEntry] = []
        for repo in repos {
            let rec = records.first { $0.githubSlug?.sameRepo(as: repo.slug) == true }
            if let rec { used.insert(rec.name.lowercased()) }
            entries.append(entry(repo.slug, repo: repo, record: rec, onGitHub: true))
        }
        for rec in records where !used.contains(rec.name.lowercased()) {
            guard let slug = rec.githubSlug else { continue }
            // not in the lists (another account's repository, or more than the list holds): ask GitHub directly
            var repo: GitHubCLI.ArchivedRepo?
            var onGitHub: Bool?
            if problem == nil, case .success(let state) = gh.repoState(slug) {
                onGitHub = state.isArchived
                repo = GitHubCLI.ArchivedRepo(slug: slug, visibility: state.visibility, description: "", pushedAt: nil, url: "https://github.com/\(slug.full)")
            }
            entries.append(entry(slug, repo: repo, record: rec, onGitHub: onGitHub))
        }
        entries.sort {
            if $0.isRelayboxProject != $1.isRelayboxProject { return $0.isRelayboxProject }
            return $0.name.lowercased() < $1.name.lowercased()
        }
        return ArchiveListing(entries: entries, githubProblem: problem)
    }

    /// The archived repositories of the account, of its organizations and of `alsoOwners` (`gh repo list` alone
    /// leaves organization repositories out). Only the account's own list must work; the others are a bonus.
    private func archivedRepos(alsoOwners: [String] = []) -> Result<[GitHubCLI.ArchivedRepo], ArchiveError> {
        let own: [GitHubCLI.ArchivedRepo]
        switch gh.listArchived() {
        case .success(let list): own = list
        case .failure(let e): return .failure(e)
        }
        var seen = Set(own.map { $0.slug.full.lowercased() })
        var all = own
        var owners: [String] = []
        for o in gh.organizations() + alsoOwners where !owners.contains(where: { $0.lowercased() == o.lowercased() }) {
            owners.append(o)
        }
        let ownOwners = Set(own.map { $0.slug.owner.lowercased() })
        for owner in owners where !ownOwners.contains(owner.lowercased()) {
            guard case .success(let list) = gh.listArchived(owner: owner) else { continue }
            for repo in list where seen.insert(repo.slug.full.lowercased()).inserted { all.append(repo) }
        }
        return .success(all)
    }

    // MARK: Reactivate

    /// Brings a repository back: unarchived on GitHub (visibility stays as it is – never public again), back into
    /// Relaybox (category from the record, the kept backlog reappears), cloned here when the folder is missing.
    /// `query`: project name, `owner/repo`, a GitHub address, or the bare name of an archived repository.
    public func reactivate(_ query: String) throws -> ReactivationReport {
        try refuseLegacyPool()
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else {
            throw ArchiveError("Welches Projekt? Bitte Namen oder owner/repo angeben.", hint: "rb archiv zeigt alle archivierten Repos.", appHint: Self.archiveListAppHint)
        }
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
            // a bare repository name: look it up among the archived repositories of the account and its organizations
            let hits = try archivedRepos().get().filter { $0.slug.repo.lowercased() == q.lowercased() }
            guard hits.count == 1 else {
                throw hits.isEmpty
                    ? ArchiveError("Ein archiviertes Projekt „\(q)“ gibt es nicht.", hint: "rb archiv zeigt alle archivierten Repos; auch owner/repo geht.", appHint: Self.archiveListAppHint)
                    : ArchiveError("„\(q)“ passt auf mehrere archivierte Repos: \(hits.map(\.slug.full).joined(separator: ", ")).", hint: "Bitte als owner/repo angeben.")
            }
            slug = hits[0].slug
        }
        let state = try gh.repoState(slug).get()

        // the same repository may already be a project – under its own name (archived on github.com directly)
        let projects = pool.loadProjects()
        let sameRepo = projects.first { GitHubSlug.parseResolvingAliases(remote: $0.remote)?.sameRepo(as: slug) == true }
        let name = record?.name ?? sameRepo?.name ?? slug.repo
        let existing = sameRepo ?? projects.first { $0.name.lowercased() == name.lowercased() }
        if let existing, GitHubSlug.parseResolvingAliases(remote: existing.remote)?.sameRepo(as: slug) != true {
            throw ArchiveError(
                "In Relaybox gibt es schon ein anderes Projekt „\(existing.name)“ – es wurde nichts geändert.",
                hint: "Das andere Projekt erst entfernen oder umbenennen.",
                appHint: "Das andere Projekt erst entfernen oder umbenennen."
            )
        }
        // the record's address is only taken over when it points to the repository checked above (an SSH alias of
        // this machine counts) – otherwise the clone could come from somewhere else than what was just unarchived
        let recordedRemote = record.map(\.remote).flatMap { $0.isEmpty ? nil : $0 }
        let recordedFits = recordedRemote.flatMap { GitHubSlug.parseResolvingAliases(remote: $0) }?.sameRepo(as: slug) == true
        let entry: ProjectEntry = existing ?? ProjectEntry(
            name: name,
            remote: recordedFits ? (recordedRemote ?? slug.httpsRemote) : slug.httpsRemote,
            relativePath: record?.relativePath
        )
        // a folder of that name that belongs to something else must not be taken over
        let folder = entry.localPath(projectsDir: projectsDir)
        // a folder of another system's machine (`isForeignPath`) doesn't lie here
        let folderExists = !entry.isForeignPath && FileManager.default.fileExists(atPath: folder)
        let folderMismatch = folderExists && Self.originSlug(in: folder)?.sameRepo(as: slug) != true
        if folderMismatch, existing == nil {
            throw ArchiveError(
                "Unter \(Self.displayPath(folder)) liegt schon ein Ordner, der nicht zu \(slug.full) gehört – es wurde nichts geändert.",
                hint: "Den Ordner umbenennen oder wegräumen, dann nochmal."
            )
        }

        var report = ReactivationReport(name: entry.name, slug: slug)
        let wasPublic = record?.wasPublic ?? false
        let visibility = state.isPublic
            ? " – es ist öffentlich, Relaybox ändert daran nichts"
            : (wasPublic ? " – es bleibt privat (vor dem Archivieren war es öffentlich)" : " – es bleibt \(GitHubCLI.visibilityLabel(state.visibility))")
        if state.isArchived {
            let r = gh.unarchive(slug)
            guard r.ok else {
                throw ArchiveError("GitHub hat \(slug.full) nicht wieder aktiviert (\(GitHubCLI.firstLine(r))) – es wurde nichts geändert.", hint: "Dafür braucht es Admin-Rechte am Repo; gh auth status zeigt die Anmeldung.", appHint: Self.adminAppHint)
            }
            report.lines.append("Auf GitHub wieder aktiv: \(slug.full)\(visibility).")
        } else {
            report.lines.append("Auf GitHub war \(slug.full) schon aktiv\(visibility).")
        }

        // back into Relaybox
        if existing == nil {
            do {
                try pool.addProject(entry, keepingName: true)
            } catch {
                report.problem(
                    "„\(entry.name)“ ließ sich nicht wieder in Relaybox aufnehmen (\(error.localizedDescription)).",
                    cli: "Nochmal: rb reaktivieren \(slug.full)",
                    app: "Nochmal mit „Wieder aktivieren“ im Archiv."
                )
                return report
            }
            if recordedRemote != nil, !recordedFits {
                report.lines.append("Die Adresse im Archiv-Eintrag passte nicht zu \(slug.full) – Relaybox nimmt \(slug.httpsRemote).")
            }
        }
        var categoryNote = ""
        if let current = pool.loadOrganization().category(of: entry.name) {
            categoryNote = " (Kategorie \(current))"
        } else if let cat = record?.category, !cat.isEmpty {
            do {
                try pool.updateOrganization { org in
                    guard org.category(of: entry.name) == nil else { return }
                    if let idx = org.categories.firstIndex(where: { $0.name == cat }) {
                        org.categories[idx].projects.append(entry.name)
                    } else {
                        org.categories.append(ProjectCategory(name: cat, projects: [entry.name]))
                    }
                }
                categoryNote = " (Kategorie \(cat))"
            } catch {
                report.problem("Die Kategorie „\(cat)“ ließ sich nicht wiederherstellen (\(error.localizedDescription)) – bitte von Hand zuordnen.", cli: "", app: "")
            }
        }
        // a shared backlog: the setting back first (it went into the record before the project left the list)
        if let kept = record?.backlog, kept.isShared {
            do {
                try pool.setBacklogSetting(kept, for: entry.name)
            } catch {
                report.problem("Das gemeinsame Backlog ließ sich nicht wieder einstellen (\(error.localizedDescription)).",
                               cli: "Von Hand: \(SharedBacklog.sharedCommand(project: entry.name, branch: kept.branch))",
                               app: "Bitte im Kontextmenü des Projekts unter „Backlog“ wieder „Gemeinsam im Projekt-Repo …“ wählen.")
            }
        }
        let shared = (try? pool.backlogSetting(of: entry.name))?.isShared == true
        let open = shared ? 0 : pool.openItemCount(project: entry.name)
        let items = open == 0 ? "." : (open == 1 ? " – 1 offenes Vorhaben ist wieder da." : " – \(open) offene Vorhaben sind wieder da.")
        report.lines.append("„\(entry.name)“ ist wieder in Relaybox\(categoryNote)\(items)")
        if let record {
            do {
                try pool.removeArchiveRecord(named: record.name)
            } catch {
                report.problem("Der Archiv-Eintrag im Pool ließ sich nicht löschen (\(error.localizedDescription)) – er taucht deshalb noch im Archiv auf.", cli: "", app: "")
            }
        }

        // the folder on this machine
        if folderMismatch {
            report.problem(
                "Der Ordner \(Self.displayPath(folder)) gehört nicht zu \(slug.full) – Relaybox hat ihn so gelassen.",
                cli: "Erst klären, welches Repo gemeint ist (git remote -v im Ordner).",
                app: "Erst klären, welches Repo darin liegt."
            )
        } else if entry.isForeignPath {
            report.problem("\(entry.name): \(GitSync.foreignFolderSentence(entry))",
                           cli: "Hier neu zuordnen: rb projekt add <Ordner>", app: "Ordne das Projekt hier neu zu.")
        } else if entry.hasUnsafePath {
            report.problem("Der Ordner im Pool ist ungültig („\(entry.relativePath ?? "")“) – bitte das Projekt neu hinzufügen.", cli: "", app: "")
        } else if folderExists {
            report.lines.append("Der Ordner \(Self.displayPath(folder)) liegt schon auf diesem Rechner.")
        } else if !entry.isInsideProjectsDir(projectsDir) {
            // GitSync.sync would refuse too – here in words without `rb` commands, for the app as well
            report.problem(
                "Der Pool nennt einen Ordner außerhalb des Projekte-Ordners (\(Self.displayPath(folder))) – "
                    + "bitte den Ordner selbst dorthin holen oder das Projekt neu hinzufügen.",
                cli: "", app: ""
            )
        } else {
            let res = GitSync.sync(project: entry, projectsDir: projectsDir, machine: machine)
            if res.ok {
                report.lines.append("Geholt nach \(Self.displayPath(folder)).")
            } else {
                report.problem("Holen ging nicht: \(res.message)", cli: "Später nochmal mit „Stand holen“ (rb sync \(entry.name)).", app: "Später nochmal mit „Stand holen“.")
            }
        }
        // the shared backlog: fetched anew (or, when its copy stayed here, carried); without the server the setting
        // stays and „Stand holen“ fetches it later
        if shared {
            let projectFolder = FileManager.default.fileExists(atPath: folder) && !folderMismatch ? URL(fileURLWithPath: folder) : nil
            if let fetched = SharedBacklog.bringUpToDate(project: entry.name, pool: pool, projectFolder: projectFolder), !fetched.ok {
                let missing = SharedBacklog.result(.notConnected, project: entry.name)
                report.problems.append(missing.message)
                report.appProblems.append(missing.appMessage)
            } else {
                let back = pool.openItemCount(project: entry.name)
                let items = back == 0 ? "" : (back == 1 ? " – 1 offenes Vorhaben ist wieder da" : " – \(back) offene Vorhaben sind wieder da")
                report.lines.append("Das gemeinsame Backlog ist wieder verbunden\(items).")
            }
        }
        pool.syncBacklogFile(project: entry, projectsDir: projectsDir)
        return report
    }

    // MARK: Safety

    /// The GitHub repository the folder's `origin` points to: the configured address first (before `insteadOf`
    /// rewriting), then the effective one; SSH host aliases of this machine count when they lead to github.com.
    public static func originSlug(in folder: String) -> GitHubSlug? {
        let raw = GitSync.runGit(["config", "--get", "remote.origin.url"], cwd: folder)
        if raw.ok, let slug = GitHubSlug.parseResolvingAliases(remote: raw.stdout) { return slug }
        let effective = GitSync.remoteURL(in: folder)
        return effective.isEmpty ? nil : GitHubSlug.parseResolvingAliases(remote: effective)
    }

    /// Why the folder must not go to the trash yet, or nil: open changes (also in further working copies of the
    /// same repository), set-aside changes (stash), or commits on any branch that GitHub doesn't have – neither on a
    /// branch of `origin` nor parked by `rb park` (`refs/relaybox/*`). `origin` must be the GitHub repository
    /// `slug`, otherwise „on GitHub“ can't be checked. A git call that fails refuses too.
    /// `fetch` first brings the view of `origin` up to date (otherwise the last known state counts).
    /// `repoIsArchived`: the repository is read-only on GitHub already, so the hints can't say „push“.
    public static func localSafetyProblem(folder: String, name: String, slug: GitHubSlug?, fetch: Bool, repoIsArchived: Bool = false) -> ArchiveError? {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: folder, isDirectory: &isDir) else { return nil }
        guard isDir.boolValue, GitSync.isGitProject(at: folder) else {
            return ArchiveError(
                "\(displayPath(folder)) ist kein Git-Projekt – Relaybox kann nicht prüfen, ob dabei etwas verloren ginge.",
                hint: "Den Ordner selbst sichern und mit „Aus Relaybox entfernen“ (rb projekt entfernen \(name)) herausnehmen.",
                appHint: "Den Ordner selbst sichern und mit „Aus Relaybox entfernen“ herausnehmen."
            )
        }
        let target = slug?.full ?? "das GitHub-Repo"
        let origin = GitSync.runGit(["config", "--get", "remote.origin.url"], cwd: folder).stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !origin.isEmpty else {
            return ArchiveError(
                "Der Ordner von „\(name)“ ist mit keinem Repo verbunden – ungesicherte Arbeit ließe sich nicht erkennen.",
                hint: "Erst origin auf \(slug?.httpsRemote ?? "das GitHub-Repo") setzen (git remote add origin …), dann nochmal.",
                appHint: "Erst den Ordner mit \(target) auf GitHub verbinden, dann nochmal."
            )
        }
        if let slug {
            let local = originSlug(in: folder)
            if let local, !local.sameRepo(as: slug) {
                return ArchiveError("Der Ordner von „\(name)“ gehört zu \(local.full), das Projekt aber zu \(slug.full).", hint: "Erst klären, welches Repo gemeint ist.")
            }
            if local == nil {
                return ArchiveError(
                    "Der Ordner von „\(name)“ ist mit \(origin) verbunden, nicht mit \(slug.full) auf GitHub – ob alles auf GitHub liegt, lässt sich so nicht prüfen.",
                    hint: "Erst origin auf \(slug.httpsRemote) umstellen (git remote set-url origin …), dann nochmal.",
                    appHint: "Erst den Ordner mit \(slug.full) auf GitHub verbinden, dann nochmal."
                )
            }
        }
        if fetch {
            let f = GitSync.runGit(["fetch", "--quiet", "origin", "--prune", "+refs/heads/*:refs/remotes/origin/*", "+refs/relaybox/*:refs/relaybox/*"], cwd: folder)
            guard f.ok else {
                return ArchiveError("Der Stand von „\(name)“ ließ sich nicht mit GitHub abgleichen (\(f.timedOut ? "GitHub hat nicht rechtzeitig geantwortet" : GitSync.errorReason(f.stderr, exitCode: f.exitCode))) – es wurde nichts geändert.", hint: "Netz prüfen, dann nochmal.")
            }
        }
        return Inspection(folder: folder, name: name, repoIsArchived: repoIsArchived).problem()
    }

    /// The checks of `localSafetyProblem` after `origin` is known to be the right repository.
    private struct Inspection {
        let folder: String
        let name: String
        let repoIsArchived: Bool

        private struct GitFailure: Error { let reason: String }

        private func git(_ args: [String], in dir: String? = nil) throws -> String {
            let r = GitSync.runGit(args, cwd: dir ?? folder)
            guard r.ok else { throw GitFailure(reason: GitSync.errorReason(r.stderr, exitCode: r.exitCode)) }
            return r.stdout
        }

        /// Commits reachable from `ref` that neither a branch of `origin` nor a parked state has.
        private func missing(_ ref: String, in dir: String? = nil) throws -> Int {
            let out = try git(["rev-list", "--count", ref, "--not", "--remotes=origin", "--glob=refs/relaybox/*"], in: dir)
            guard let n = Int(out.trimmingCharacters(in: .whitespacesAndNewlines)) else { throw GitFailure(reason: "unerwartete Antwort von git") }
            return n
        }

        private func dirtyCount(in dir: String? = nil) throws -> Int {
            try git(["status", "--porcelain"] + GitSync.pathspecWithoutBacklog, in: dir).split(separator: "\n").filter { !$0.isEmpty }.count
        }

        private static func changes(_ n: Int) -> String { n == 1 ? "1 Änderung" : "\(n) Änderungen" }

        /// Hints for work that isn't on GitHub yet – or, when the repository is read-only there already, the way out.
        private func advise(_ message: String, cli: String, app: String, parkHelps: Bool = false) -> ArchiveError {
            guard repoIsArchived else { return ArchiveError(message, hint: cli, appHint: app, kind: parkHelps ? .parkHelps : .other) }
            return ArchiveError(
                message,
                hint: "Das Repo ist auf GitHub schon archiviert und nimmt nichts mehr an: erst wieder aktivieren (rb reaktivieren \(name)), sichern, dann nochmal archivieren – oder den Ordner selbst beiseitelegen.",
                appHint: "Das Repo ist auf GitHub schon archiviert und nimmt nichts mehr an: erst im Archiv „Wieder aktivieren“, sichern, dann nochmal archivieren – oder den Ordner selbst beiseitelegen."
            )
        }

        func problem() -> ArchiveError? {
            do {
                return try check()
            } catch let failure as GitFailure {
                return ArchiveError(
                    "Relaybox konnte in „\(name)“ nicht prüfen, ob alles auf GitHub liegt (\(failure.reason)) – es wurde nichts geändert.",
                    hint: "Nochmal versuchen; klappt es dann nicht, den Ordner selbst prüfen."
                )
            } catch {
                return ArchiveError("Relaybox konnte in „\(name)“ nicht prüfen, ob alles auf GitHub liegt – es wurde nichts geändert.")
            }
        }

        private func check() throws -> ArchiveError? {
            let dirty = try dirtyCount()
            if dirty > 0 {
                return advise(
                    "„\(name)“ hat auf diesem Rechner \(dirty == 1 ? "1 ungesicherte Änderung" : "\(dirty) ungesicherte Änderungen").",
                    cli: "Erst „Stand sichern“ (rb park \(name)), dann nochmal archivieren.",
                    app: "Erst „Stand sichern“, dann nochmal archivieren.",
                    parkHelps: true
                )
            }
            if GitSync.runGit(["rev-parse", "--verify", "--quiet", "refs/stash"], cwd: folder).ok {
                return advise(
                    "„\(name)“ hat beiseitegelegte Änderungen, die nicht auf GitHub liegen.",
                    cli: "Erst zurückholen und sichern (git stash pop, dann rb park \(name)) oder verwerfen (git stash drop).",
                    app: "Erst zurückholen und mit „Stand sichern“ sichern oder verwerfen – das geht im Terminal."
                )
            }
            if let p = try worktreeProblem() { return p }

            var unpushed: [String] = []
            var localOnly: [String] = []
            var unpushedBranches: [String] = []
            let current = GitSync.runGit(["symbolic-ref", "--short", "-q", "HEAD"], cwd: folder)
            let currentBranch = current.ok ? current.stdout.trimmingCharacters(in: .whitespacesAndNewlines) : nil
            let branches = try git(["for-each-ref", "--format=%(refname)%09%(refname:short)%09%(upstream:short)", "refs/heads"])
            for line in branches.split(separator: "\n") {
                let cols = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
                guard cols.count >= 2 else { continue }
                let n = try missing(cols[0])
                guard n > 0 else { continue }
                let label = "„\(cols[1])“ (\(Self.changes(n)))"
                if cols.count >= 3, !cols[2].isEmpty { unpushed.append(label); unpushedBranches.append(cols[1]) } else { localOnly.append(label) }
            }
            if !GitSync.runGit(["symbolic-ref", "-q", "HEAD"], cwd: folder).ok {
                let n = try missing("HEAD")
                if n > 0 {
                    return advise(
                        "„\(name)“ steht auf einem Stand ohne Zweig mit \(Self.changes(n)), die nicht auf GitHub liegen.",
                        cli: "Erst einen Zweig dafür anlegen (git switch -c <Name>) und sichern (rb park \(name)), dann nochmal.",
                        app: "Erst im Terminal einen Zweig dafür anlegen, dann „Stand sichern“ und nochmal archivieren."
                    )
                }
            }
            if !unpushed.isEmpty {
                return advise(
                    "In „\(name)“ liegen Änderungen, die noch nicht auf GitHub sind: Zweig \(unpushed.joined(separator: ", Zweig ")).",
                    cli: "Erst hochladen (git push) oder „Stand sichern“ (rb park \(name) – sichert nur den gerade offenen Zweig, also vorher hinwechseln), dann nochmal archivieren.",
                    app: "Erst auf GitHub hochladen oder „Stand sichern“ (sichert nur den gerade offenen Zweig), dann nochmal archivieren.",
                    // „Stand sichern“ brings exactly the open branch to GitHub: enough when it is the only one missing
                    parkHelps: localOnly.isEmpty && currentBranch != nil && unpushedBranches == [currentBranch!]
                )
            }
            if !localOnly.isEmpty {
                return advise(
                    "In „\(name)“ gibt es Zweige nur auf diesem Rechner: \(localOnly.joined(separator: ", ")).",
                    cli: "Erst hochladen (git push -u origin <Zweig>) – rb park sichert nur den gerade offenen Zweig, also vorher hinwechseln – oder den Zweig löschen, dann nochmal.",
                    app: "Erst auf GitHub hochladen (oder hinwechseln und „Stand sichern“) oder den Zweig löschen, dann nochmal."
                )
            }
            return nil
        }

        /// Further working copies of the repository (`git worktree`, e.g. the ones agents put under
        /// `.claude/worktrees/`): `git status` in the folder doesn't see their changes. One outside the folder would
        /// stop working once the folder (with the repository inside) is in the trash.
        private func worktreeProblem() throws -> ArchiveError? {
            // the folder is itself a further working copy: the repository lives elsewhere and isn't affected
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: folder + "/.git", isDirectory: &isDir), isDir.boolValue else { return nil }
            let list = try git(["worktree", "list", "--porcelain"])
            let me = Self.canonical(folder)
            for block in list.components(separatedBy: "\n\n") {
                var path = ""
                var detached = false
                var head = ""
                for line in block.split(separator: "\n") {
                    if line.hasPrefix("worktree ") { path = String(line.dropFirst("worktree ".count)) }
                    if line == "detached" { detached = true }
                    if line.hasPrefix("HEAD ") { head = String(line.dropFirst("HEAD ".count)) }
                }
                guard !path.isEmpty, Self.canonical(path) != me else { continue }
                guard FileManager.default.fileExists(atPath: path) else { continue }  // gone already (prunable)
                let shown = displayPath(path)
                let inside = Self.canonical(path).hasPrefix(me + "/")
                let dirty = try dirtyCount(in: path)
                if dirty > 0 {
                    return advise(
                        "„\(name)“ hat in der weiteren Arbeitskopie \(shown) \(dirty == 1 ? "1 ungesicherte Änderung" : "\(dirty) ungesicherte Änderungen").",
                        cli: "Erst dort sichern (git commit, dann git push) oder verwerfen, dann nochmal.",
                        app: "Erst dort sichern oder verwerfen, dann nochmal."
                    )
                }
                if detached, !head.isEmpty {
                    let n = try missing(head)
                    if n > 0 {
                        return advise(
                            "In der weiteren Arbeitskopie \(shown) von „\(name)“ liegen \(Self.changes(n)) ohne Zweig, die nicht auf GitHub sind.",
                            cli: "Erst dort einen Zweig anlegen (git switch -c <Name>) und hochladen (git push -u origin <Name>), dann nochmal.",
                            app: "Erst dort im Terminal einen Zweig anlegen und hochladen, dann nochmal."
                        )
                    }
                }
                if !inside {
                    return ArchiveError(
                        "Zu „\(name)“ gehört eine weitere Arbeitskopie außerhalb des Ordners (\(shown)) – sie ginge kaputt, wenn der Ordner in den Papierkorb kommt.",
                        hint: "Erst entfernen (git worktree remove \(shown)), dann nochmal.",
                        appHint: "Erst die weitere Arbeitskopie entfernen (im Terminal), dann nochmal."
                    )
                }
            }
            return nil
        }

        private static func canonical(_ path: String) -> String {
            PathRules.standardizedPath(PathRules.resolvingSymlinks(URL(fileURLWithPath: path)))
        }
    }
    #endif

    private func refuseLegacyPool() throws {
        if LegacyPoolImport.isLegacyPool(pool.rootURL.path) {
            throw ArchiveError(
                "Dieser Pool ist im älteren roam/Signalbox-Format – Relaybox ändert seine Projektliste nicht.",
                hint: "Erst einen neuen Pool setzen und mit rb pool importieren übernehmen.",
                appHint: "Erst einen neuen Pool einrichten und den älteren übernehmen."
            )
        }
    }

    /// `~/…` instead of the full home path (`RelayboxPaths.tildePath`).
    public static func displayPath(_ path: String) -> String {
        RelayboxPaths.tildePath(path)
    }
}
