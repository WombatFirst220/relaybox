import Foundation

/// File-based backlog & organization store inside the shared sync folder (Pool).
/// Every WorkItem and Feature is its own small JSON file, so sync services (kDrive, Nextcloud,
/// Syncthing, Dropbox, iCloud Drive) only conflict when two machines change the *same* item while
/// apart. The conflict copies they then create (`<id>.sync-conflict-….json`, `<id> (conflicted copy …).json`,
/// `<id> 2.json`) are merged into one item on load (`mergeAll`: nothing written by either machine is silently lost –
/// criteria are united, an empty description is filled, a differing title/description is kept as a note) and removed
/// with the next save of that item.
public final class TaskPool: Sendable {
    public let rootURL: URL
    public let machineName: String
    /// The state folder of this machine: copies of shared backlogs lie below it (`SharedBacklog.copyDir`).
    public let stateDir: URL
    /// Where each project's backlog lies, read once per instance (see `place(_:)`).
    private let placeCache = PlaceCache()
    /// Who writes into a shared backlog (see `AuthorLookup`); nil: the machine's name.
    private let authorLookup: AuthorLookup?
    /// How the copy of a shared backlog stands, for the mirror `.relaybox/backlog.md` (see `CopyLookup`); nil: not said.
    private let copyLookup: CopyLookup?

    /// The name written as author into a shared backlog: gets the project's name, its entry in `projects.conf` (nil
    /// when it has none), the copy of its backlog and the machine's name; answers with a name, never an e-mail. Asked
    /// at most once per project and instance, and only when something is written into a shared project.
    /// `SharedBacklog.authorLookup(projectsDir:)` asks git (`TaskPool` itself never calls git).
    public typealias AuthorLookup = @Sendable (_ project: String, _ entry: ProjectEntry?, _ copy: URL, _ machine: String) -> String

    /// When the copy of a shared backlog was last carried and how many changes wait in it – asked when the mirror
    /// `.relaybox/backlog.md` of a shared project is written. `TaskPool(config:)` asks git (`SharedBacklog.lastSync`,
    /// `pendingCount`); `TaskPool` itself never calls git.
    public typealias CopyLookup = @Sendable (_ copy: URL) -> (lastSync: Date?, pending: Int)

    public init(poolPath: String, machineName: String = RelayboxConfig.defaultMachineName(),
                stateDir: URL = RelayboxPaths.stateDir, authorLookup: AuthorLookup? = nil, copyLookup: CopyLookup? = nil) {
        self.rootURL = URL(fileURLWithPath: RelayboxConfig.expandTilde(poolPath))
        self.machineName = machineName
        self.stateDir = stateDir
        self.authorLookup = authorLookup
        self.copyLookup = copyLookup
    }

    private var projectsConfURL: URL { rootURL.appendingPathComponent("projects.conf") }
    private var organizeURL: URL { rootURL.appendingPathComponent("organize.json") }
    private var inboxDir: URL { rootURL.appendingPathComponent("inbox") }

    /// The folder holding `project`'s `tasks/`, `features/` and `attachments/`: shared → the copy in the state folder
    /// (`<stateDir>/backlogs/<Projekt>`), otherwise `<Pool>/projects/<Projekt>`. Throws when that can't be said or the
    /// copy can't be used (`backlogSettingUnreadable`, `sharedBacklogMissing`, `sharedBacklogForeign`).
    public func projectRoot(_ project: String) throws -> URL {
        let place = place(project)
        if let problem = place.readProblem { throw problem }
        return place.root
    }

    private func projectTasksDir(_ project: String) throws -> URL {
        try projectRoot(project).appendingPathComponent("tasks")
    }

    private func projectFeaturesDir(_ project: String) throws -> URL {
        try projectRoot(project).appendingPathComponent("features")
    }

    private func attachmentsDir(for item: WorkItem) throws -> URL {
        if let project = item.project, !project.isEmpty {
            return try projectRoot(project).appendingPathComponent("attachments/\(item.id)")
        }
        return rootURL.appendingPathComponent("inbox/attachments/\(item.id)")
    }

    // MARK: - Where a project's backlog lies (private in the pool | shared copy in the state folder)

    /// Where the items of one project (or the inbox) lie and whether they can be read and written there.
    struct ProjectPlace {
        /// The folder holding `tasks/`, `features/`, `attachments/` (the inbox: the pool folder, see `inboxDir`).
        var root: URL
        /// What `PoolFile` gets as `root:` – the pool folder, or the copy of a shared backlog.
        var fileRoot: URL
        var isShared = false
        /// Why nothing can be read (setting unreadable, no copy, a foreign copy) – nil when it can.
        var readProblem: PoolError?
        /// What a scan names as the problem of its folder: `readProblem`, but for an unreadable setting what kept
        /// `organize.json` from being read (only online, no answer in time …) – so the notices about the pool still fit.
        var scanProblem: PoolError?
        /// Why nothing can be written: `readProblem`, or a copy of a newer format or with an unreadable marker.
        var writeProblem: PoolError?
    }

    /// What this instance learned once about the backlogs: the setting (one `PoolFile.read` of `organize.json`), the
    /// projects' addresses and the state of each copy. Forgotten when `organize.json` or `projects.conf` is written.
    private final class PlaceCache: @unchecked Sendable {
        let lock = NSLock()
        var settings: Result<[String: BacklogSetting], PoolError>?
        var remotes: [String: String]?
        var copies: [String: CopyState] = [:]
        var authors: [String: String] = [:]
    }

    /// Who writes into the shared backlog of `project` (`authorLookup`, else the machine's name) – asked once per
    /// project and instance. Also „me“ for „in Arbeit bei <Name>“ (`WorkItem.workingBadge(me:)`).
    public func author(of project: String) -> String {
        placeCache.lock.lock()
        if let known = placeCache.authors[project] {
            placeCache.lock.unlock()
            return known
        }
        placeCache.lock.unlock()
        var name = machineName
        if let authorLookup {
            let entry = loadProjects().first { $0.name == project }
            let found = TerminalText.line(authorLookup(project, entry, SharedBacklog.copyDir(project: project, stateDir: stateDir),
                                                       machineName)).trimmingCharacters(in: .whitespacesAndNewlines)
            if !found.isEmpty { name = found }
        }
        placeCache.lock.lock()
        placeCache.authors[project] = name
        placeCache.lock.unlock()
        return name
    }

    /// What a copy in the state folder is like.
    private struct CopyState {
        var exists: Bool
        /// The normalized address in `<Projekt>.herkunft`, nil without one.
        var origin: String?
        /// Why it may only be read (newer format, marker unreadable), nil when it may be written.
        var writeProblem: PoolError?
    }

    /// Makes the next access read the backlog settings, the project list and the copies again – for a window that
    /// keeps one instance open (Cockpit at `r`): another terminal, the app or another machine may have switched a
    /// backlog meanwhile, and a read that timed out once must not keep every write from working.
    public func forgetBacklogPlaces() {
        placeCache.lock.lock()
        placeCache.settings = nil
        placeCache.remotes = nil
        placeCache.copies = [:]
        placeCache.lock.unlock()
    }

    /// The backlog settings of every project, read once per instance. `organize.json` that is there but can't be read
    /// is a failure – never „all private“; one that doesn't exist (a new pool) is „all private“.
    private func backlogSettings() -> Result<[String: BacklogSetting], PoolError> {
        placeCache.lock.lock()
        defer { placeCache.lock.unlock() }
        if let known = placeCache.settings { return known }
        let result: Result<[String: BacklogSetting], PoolError>
        do {
            let raw = try readOrganizationRaw()
            result = .success(Organization.backlogs(raw: raw[Self.backlogsKey]))
        } catch let error as PoolError {
            result = .failure(error)
        } catch {
            result = .failure(.unreadable("organize.json", error.localizedDescription))
        }
        placeCache.settings = result
        return result
    }

    /// The normalized address of `project` in `projects.conf` (empty: none, or the list can't be read).
    private func normalizedRemote(of project: String) -> String {
        placeCache.lock.lock()
        defer { placeCache.lock.unlock() }
        if placeCache.remotes == nil {
            var remotes: [String: String] = [:]
            for entry in loadProjects() where !entry.remote.isEmpty {
                remotes[entry.name] = SharedBacklog.normalizedRemote(entry.remote)
            }
            placeCache.remotes = remotes
        }
        return placeCache.remotes?[project] ?? ""
    }

    private func copyState(_ project: String) -> CopyState {
        placeCache.lock.lock()
        defer { placeCache.lock.unlock() }
        if let known = placeCache.copies[project] { return known }
        let copy = SharedBacklog.copyDir(project: project, stateDir: stateDir)
        let backlogs = SharedBacklog.backlogsDir(stateDir: stateDir)
        var state = CopyState(exists: false)
        if case .found(_, directory: true) = (try? PoolFile.statOutcome(copy)) ?? .missing {
            state.exists = true
            let originURL = SharedBacklog.originFile(project: project, stateDir: stateDir)
            if let data = (try? PoolFile.readIfPresent(originURL, root: backlogs)) ?? nil {
                let line = String(decoding: data, as: UTF8.self).components(separatedBy: .newlines).first ?? ""
                let origin = line.trimmingCharacters(in: .whitespaces)
                state.origin = origin.isEmpty ? nil : origin
            }
            let marker = copy.appendingPathComponent(SharedBacklog.markerFileName)
            do {
                if let data = try PoolFile.readIfPresent(marker, root: copy) {
                    if let format = SharedBacklog.markerFormat(data) {
                        if format > SharedBacklog.format { state.writeProblem = .sharedBacklogNewer(project) }
                    } else {
                        state.writeProblem = .unreadable(SharedBacklog.markerFileName, "kein gültiges JSON")
                    }
                }
            } catch let error as PoolError {
                state.writeProblem = error
            } catch {
                state.writeProblem = .unreadable(SharedBacklog.markerFileName, error.localizedDescription)
            }
        }
        placeCache.copies[project] = state
        return state
    }

    /// Where the items of `project` lie (nil: the inbox, always in the pool). Private projects: as before in the pool.
    /// Shared ones: the copy in the state folder – or, when it can't be used, a problem and never the pool (items of a
    /// shared project must not silently land there).
    func place(_ project: String?) -> ProjectPlace {
        guard let project else { return ProjectPlace(root: rootURL, fileRoot: rootURL) }
        let pooled = ProjectPlace(root: rootURL.appendingPathComponent("projects/\(project)"), fileRoot: rootURL)
        let settings: [String: BacklogSetting]
        switch backlogSettings() {
        case .success(let all): settings = all
        case .failure(let cause):
            var unknown = pooled
            unknown.readProblem = .backlogSettingUnreadable(project)
            unknown.writeProblem = unknown.readProblem
            unknown.scanProblem = cause
            return unknown
        }
        guard settings[project]?.isShared == true else { return pooled }
        let copy = SharedBacklog.copyDir(project: project, stateDir: stateDir)
        var place = ProjectPlace(root: copy, fileRoot: copy, isShared: true)
        let state = copyState(project)
        if !state.exists {
            place.readProblem = .sharedBacklogMissing(project)
        } else if let origin = state.origin, case let expected = normalizedRemote(of: project), !expected.isEmpty,
                  origin != expected {
            place.readProblem = .sharedBacklogForeign(project, origin)
        }
        place.writeProblem = place.readProblem ?? state.writeProblem
        return place
    }

    /// The backlog setting of `project` as this instance read it once (`backlogSettings`) – nil when `organize.json`
    /// can't be read. For showing where a backlog lies; writing asks `backlogSetting(of:)`.
    func knownBacklogSetting(_ project: String) -> BacklogSetting? {
        guard case .success(let all) = backlogSettings() else { return nil }
        return all[project] ?? .private
    }

    /// The pool folder of `project` (`<Pool>/projects/<Projekt>`) – where its items lie while it is private, whatever
    /// the setting says now (moving to and from a shared backlog, items left there by an older version).
    func pooledPlace(_ project: String) -> ProjectPlace {
        ProjectPlace(root: rootURL.appendingPathComponent("projects/\(project)"), fileRoot: rootURL)
    }

    /// Runs `body` – a way of writing – once every shared project among `projects` may be written and its lock is held
    /// (in the order of their names, so two of them never wait for each other). Private projects and the inbox: as
    /// before, no lock. Throws the first `writeProblem` without running `body`.
    func writing<T>(_ projects: [String?], _ body: () throws -> T) throws -> T {
        var shared: [String] = []
        for project in projects {
            let place = place(project)
            if let problem = place.writeProblem { throw problem }
            if place.isShared, let project, !shared.contains(project) { shared.append(project) }
        }
        func locked(_ rest: ArraySlice<String>) throws -> T {
            guard let first = rest.first else { return try body() }
            return try SharedBacklog.withLock(project: first, stateDir: stateDir) {
                // while waiting for the lock the copy may have gone (back into the pool, „neu verbinden“): never make
                // it again by writing into its folder
                var isDir: ObjCBool = false
                guard FileManager.default.fileExists(atPath: SharedBacklog.copyDir(project: first, stateDir: stateDir).path,
                                                     isDirectory: &isDir), isDir.boolValue else {
                    forgetBacklogPlaces()
                    throw PoolError.sharedBacklogMissing(first)
                }
                return try locked(rest.dropFirst())
            }
        }
        return try locked(shared.sorted()[...])
    }

    static var encoder: JSONEncoder {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        e.dateEncodingStrategy = .iso8601
        return e
    }

    static var decoder: JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }

    // MARK: - Projects (`projects.conf`)

    /// The project list, or nil-tolerant `[]` when it can't be read. Never use this as the base for writing the list
    /// back – that is what `readProjects()` is for.
    public func loadProjects() -> [ProjectEntry] {
        (try? readProjects()) ?? []
    }

    /// The project list. A missing `projects.conf` is an empty list; one that exists but can't be read (no rights,
    /// not yet downloaded by the sync service, no valid text) throws `PoolError.unreadable` – writing an empty or
    /// partial list over it would lose every project.
    ///
    /// Conflict copies the sync service made of the list (`projects.sync-conflict-….conf`,
    /// `projects (conflicted copy …).conf`, `projects 2.conf`) are read along: entries of `projects.conf` win, entries
    /// with another name from a copy are added (a project removed meanwhile on one machine may come back – the
    /// harmless direction). A copy that can't be read is left out here and kept on disk.
    public func readProjects() throws -> [ProjectEntry] {
        var list: [ProjectEntry] = []
        if let text = try readProjectsConf(projectsConfURL) {
            list = Self.parseProjectsConf(text)
        }
        for entry in readableProjectsConflictCopies().flatMap(\.entries) where !list.contains(where: { $0.name == entry.name }) {
            list.append(entry)
        }
        return list
    }

    /// The sync service's conflict copies of `projects.conf` in the pool folder (sorted by name, no hidden files).
    private func projectsConflictCopies() -> [URL] {
        let names = ((try? PoolFile.list(rootURL, root: rootURL)) ?? []).map(\.lastPathComponent)
        return names
            .filter { $0.hasPrefix("projects") && !$0.hasPrefix(".") && $0 != "projects.conf" && URL(fileURLWithPath: $0).pathExtension == "conf" }
            .sorted()
            .map { rootURL.appendingPathComponent($0) }
            .filter { url in
                if case .found(_, directory: false) = try? PoolFile.statOutcome(url) { return true }
                return false
            }
    }

    /// The conflict copies that can be read right now, with their entries.
    private func readableProjectsConflictCopies() -> [(url: URL, entries: [ProjectEntry])] {
        projectsConflictCopies().compactMap { url in
            ((try? readProjectsConf(url)) ?? nil).map { (url, Self.parseProjectsConf($0)) }
        }
    }

    /// Writes the merged project list once when the sync service left conflict copies of it (and removes them).
    /// Returns the projects that only stood in a copy – `[]` when there was no copy. Throws `PoolError.legacyPool`
    /// in an older-format pool (nothing is deleted then).
    @discardableResult
    public func mergeProjectConflictCopies() throws -> [String] {
        let copies = readableProjectsConflictCopies()
        guard !copies.isEmpty else { return [] }
        var inMain: [ProjectEntry] = []
        if let text = try readProjectsConf(projectsConfURL) {
            inMain = Self.parseProjectsConf(text)
        }
        let list = try readProjects()
        try saveProjects(list)
        return list.map(\.name).filter { name in !inMain.contains(where: { $0.name == name }) }
    }

    /// The line `rb sync` and the app show after `mergeProjectConflictCopies` found projects that were missing.
    public static func projectConflictMergedMessage(_ names: [String]) -> String {
        let count = names.count == 1 ? "1 Projekt" : "\(names.count) Projekte"
        return "Projektliste: Konfliktkopie des Sync-Dienstes zusammengeführt (\(count) wieder da: \(names.joined(separator: ", ")))."
    }

    /// Why the project list can't be read right now, as a sentence for `rb status` and the app – or nil.
    public func projectsProblem() -> String? {
        do {
            _ = try readProjects()
            return nil
        } catch PoolError.unreadable(_, let reason) {
            return "Die Projektliste im Pool lässt sich gerade nicht lesen (\(reason)). Ist der Sync-Ordner fertig geladen?"
        } catch PoolError.notLocal(_, let service) {
            return PoolPresenceNotice.projectListNotLocal(service: service)
        } catch PoolError.timedOut(let file) {
            return PoolPresenceNotice.notAnswering(file: file)
        } catch {
            return error.localizedDescription
        }
    }

    /// Reads `projects.conf` (or a conflict copy of it) as UTF-8 text – nil when there is none. Never opens a file the
    /// sync service keeps only online (`PoolError.notLocal`); an empty file is not „no projects“ but not yet loaded:
    /// `saveProjects` always writes at least one line.
    private func readProjectsConf(_ url: URL) throws -> String? {
        let name = url.lastPathComponent
        guard let data = try PoolFile.readIfPresent(url, root: rootURL) else { return nil }
        guard !data.isEmpty else { throw PoolError.unreadable(name, PoolFile.notFullyLoadedReason) }
        guard let text = String(data: data, encoding: .utf8) else { throw PoolError.unreadable(name, "kein lesbarer Text") }
        return text
    }

    /// Parses `projects.conf`. Two layouts are understood:
    /// - Relaybox: `<Name>\t<Git-Remote or ->\t[Folder]` (tab-separated, so folders may contain spaces)
    /// - older roam/Signalbox pools: `<Name> <Folder> <Git-Remote> [extras]` (whitespace-separated)
    /// Lines whose name can't be a folder in the pool (`projects/<Name>/…`, see `PoolPath`) are left out.
    public static func parseProjectsConf(_ raw: String) -> [ProjectEntry] {
        parseProjectsConfLines(raw).filter { PoolPath.isSafeComponent($0.name) }
    }

    /// Every entry of `projects.conf`, also those with a name that can't be used (for the import's report).
    static func parseProjectsConfLines(_ raw: String) -> [ProjectEntry] {
        var out: [ProjectEntry] = []
        for line in TextLines.split(raw) {
            let trimmed = line.trimmingCharacters(in: TextLines.blanks)
            if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }
            let cols: [String] = trimmed.contains("\t")
                ? trimmed.split(separator: "\t").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                : trimmed.split(whereSeparator: \.isWhitespace).map(String.init)
            guard let name = cols.first, !name.isEmpty else { continue }
            if cols.count >= 3, cols[1] != "-", !looksLikeGitRemote(cols[1]), looksLikeGitRemote(cols[2]) {
                // older layout: name, folder, remote, extras
                out.append(ProjectEntry(name: name, remote: cols[2], relativePath: cols[1] == name ? nil : cols[1]))
                continue
            }
            let remote = cols.count > 1 && cols[1] != "-" ? cols[1] : ""
            let rel = cols.count > 2 ? cols[2] : nil
            out.append(ProjectEntry(name: name, remote: remote, relativePath: rel))
        }
        return out
    }

    public static func looksLikeGitRemote(_ s: String) -> Bool {
        if s.contains("://") { return true }
        // scp-like: user@host:path
        if let at = s.firstIndex(of: "@"), let colon = s[at...].firstIndex(of: ":"), colon > at { return true }
        return s.hasSuffix(".git")
    }

    public enum PoolError: LocalizedError, Sendable {
        case legacyPool(String)
        /// A pool file exists but can't be read (file name, reason) – nothing was written.
        case unreadable(String, String)
        /// A project name, id or file name that can't be one path part (`PoolPath.isSafeComponent`) – nothing was written.
        case invalidName(String)
        /// The pool carries `UMGEZOGEN.json` (it was moved to `folder` on some machine) – nothing was written.
        case moved(folder: String)
        /// A pool file (or folder) the sync service keeps only online so far (name, service) – it was not opened,
        /// nothing was written.
        case notLocal(String, OnDemandService)
        /// Looking at, reading or listing a pool file took longer than allowed, or an earlier access of this run did
        /// (`PoolFile.stalled`) (name) – it counts as there, but not readable, like `notLocal`; nothing was written.
        case timedOut(String)
        /// Writing, deleting or moving a pool file started but didn't end in time (name): whether it was done is open –
        /// the run is `stalled`, and there is no second try (the given-up thread may still write).
        case writeUnclear(String)
        /// Another program held the file open through every try of `PoolFile.writeAtomically` (name) – only under
        /// Windows; the old file is unchanged.
        case fileInUse(String)
        /// An AI that can't be entered for a role (the sentence says why) – nothing was written.
        case invalidDrive(String)
        /// A model name of the wrong form (the sentence says why) – nothing was written.
        case invalidModel(String)
        /// A documentation folder that can't be one (`DocPaths.folderProblem`; the sentence says why) – to be entered, or
        /// stored in `doku.json`; nothing was written.
        case invalidDocFolder(String)
        /// A name that can't be the branch of a shared backlog (`BacklogSetting.isValidBranch`) – nothing was written.
        case invalidBranch(String)
        /// `organize.json` can't be read, so whether the backlog of the project is shared is unknown (project) – nothing
        /// was read from or written to either place.
        case backlogSettingUnreadable(String)
        /// The backlog of the project is shared, but this machine has no copy of it yet (project) – nothing written.
        case sharedBacklogMissing(String)
        /// The shared backlog of the project was set up by a newer Relaybox (`format` above `SharedBacklog.format`)
        /// (project) – it is only read.
        case sharedBacklogNewer(String)
        /// The copy on this machine belongs to another repository than the project's (project, normalized address of
        /// the copy) – a project of the same name from another pool; nothing read or written.
        case sharedBacklogForeign(String, String)
        /// Another Relaybox holds the lock of the project's shared backlog longer than `SharedBacklog.lockTimeout`
        /// (project) – nothing written.
        case sharedBacklogBusy(String)
        /// The state folder of this machine can't be used (path, reason) – nothing written.
        case stateFolder(String, String)
        /// An attachment above `SharedBacklog.maxAttachmentBytes` for a shared backlog (file name, size in bytes) – git
        /// forgets nothing, so nothing was written.
        case attachmentTooLarge(String, Int)
        public var errorDescription: String? {
            switch self {
            case .attachmentTooLarge(_, let bytes):
                SharedBacklog.attachmentTooLargeMessage(bytes: bytes)
            case .backlogSettingUnreadable(let project):
                "\(project): Die Einstellungen im Pool sind gerade nicht lesbar – Relaybox weiß nicht, wo das Backlog liegt, und hat nichts geändert."
            case .sharedBacklogMissing(let project):
                "Das gemeinsame Backlog von „\(project)“ ist auf diesem Rechner noch nicht geholt – erst „Stand holen“ (rb sync \(project))."
            case .sharedBacklogNewer(let project):
                "Das gemeinsame Backlog von „\(project)“ wurde mit einer neueren Relaybox angelegt – bitte Relaybox aktualisieren. Es wurde nichts geändert."
            case .sharedBacklogForeign(let project, let address):
                "\(project): Die Backlog-Kopie auf diesem Rechner gehört zu einem anderen Repo (\(address)) – es wurde nichts gelesen oder geändert. Neu verbinden: rb projekt backlog \(project) gemeinsam --neu-verbinden"
            case .sharedBacklogBusy(let project):
                "\(project): Das gemeinsame Backlog wird gerade von einem anderen Relaybox-Fenster abgeglichen – gleich nochmal."
            case .stateFolder(let path, let reason):
                "Der Zustandsordner dieses Rechners (\(path)) lässt sich nicht nutzen (\(reason)) – es wurde nichts geändert."
            case .invalidBranch(let name):
                "„\(name)“ kann kein Zweig-Name sein (keine Leerzeichen, kein „..“, nicht mit „-“ oder „/“ beginnend) – es wurde nichts geändert."
            case .invalidDrive(let sentence), .invalidModel(let sentence), .invalidDocFolder(let sentence):
                sentence
            case .writeUnclear(let file):
                PoolPresenceNotice.writeUnclearError(file: file)
            case .fileInUse(let file):
                "„\(file)“ ließ sich nicht speichern – ein anderes Programm hält sie gerade offen (Sync-Programm oder Virenscanner?). Bitte gleich nochmal."
            case .notLocal(let file, let service):
                PoolPresenceNotice.notLocalError(file: file, service: service)
            case .timedOut(let file):
                PoolPresenceNotice.timedOutError(file: file)
            case .moved(let folder):
                "Dieser Pool ist umgezogen (neuer Ordner: „\(folder)“) – hier wird nichts mehr geändert. Bitte den neuen Ordner verbinden."
            case .invalidName(let name):
                PoolPath.invalidNameMessage(name)
            case .legacyPool(let p):
                "\(p) ist ein Pool im älteren roam/Signalbox-Format; seine Projektliste schreibt Relaybox nicht um. Bitte einen neuen Pool setzen und mit `rb pool importieren` übernehmen."
            case .unreadable("organize.json", _):
                "Die Einstellungen im Pool (organize.json) lassen sich gerade nicht lesen – es wurde nichts geändert. Ist der Sync-Ordner fertig geladen? Dann nochmal."
            case .unreadable("projects.conf", let reason):
                "Die Projektliste im Pool lässt sich gerade nicht lesen (\(reason)) – es wurde nichts geändert. Ist der Sync-Ordner fertig geladen? Dann nochmal."
            case .unreadable(let file, let reason):
                "\(file) im Pool lässt sich gerade nicht lesen (\(reason)) – es wurde nichts geändert. Ist der Sync-Ordner fertig geladen? Dann nochmal."
            }
        }

        /// The sentence for the app – without `rb` commands and with „Mac“ for „Rechner“ where the terminal text has
        /// them; otherwise `errorDescription`.
        public var appMessage: String {
            switch self {
            case .backlogSettingUnreadable:
                "Die Einstellungen im Pool sind gerade nicht lesbar – Relaybox weiß nicht, wo das Backlog liegt, und hat nichts geändert."
            case .sharedBacklogMissing(let project):
                "Das gemeinsame Backlog von „\(project)“ ist auf diesem Mac noch nicht geholt – erst „Stand holen“."
            case .sharedBacklogForeign(let project, _):
                "Die Backlog-Kopie von „\(project)“ auf diesem Mac gehört zu einem anderen Projekt gleichen Namens."
            default:
                errorDescription ?? ""
            }
        }
    }

    /// Writes `projects.conf` and then removes the sync service's readable conflict copies of it – so `projects` must
    /// be based on `readProjects()`, which merged them.
    /// A pool that moved away (`UMGEZOGEN.json`) is only read any more: every write starts with this.
    /// A marker that is there but can't be read (only online, not yet loaded) refuses too – it may say „moved“.
    /// After a time limit ran out in this run (`PoolFile.stalled`) every write is refused at once: `PoolError.timedOut`
    /// with the name of the file to be written (`writing`).
    func refuseIfMoved(writing file: String? = nil) throws {
        do {
            if let marker = try PoolMigration.readMovedMarker(in: rootURL.path) { throw PoolError.moved(folder: marker.folder) }
        } catch PoolError.timedOut(let name) {
            throw PoolError.timedOut(file ?? name)
        }
    }

    /// Why nothing can be written to this pool right now (it moved away – `UMGEZOGEN.json`), or nil. Lets a caller
    /// stop before work whose result couldn't be saved (an AI session, a review).
    public func writeProblem() -> String? {
        do {
            try refuseIfMoved()
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    public func saveProjects(_ projects: [ProjectEntry]) throws {
        try refuseIfMoved(writing: "projects.conf")
        // Older tools read `name folder remote` – our layout would scramble every entry for them.
        if LegacyPoolImport.isLegacyPool(rootURL.path) { throw PoolError.legacyPool(rootURL.path) }
        try PoolFile.makeFolder(rootURL)
        var lines = ["# Relaybox projects: <Name> <Git-Remote> [Local-Path]"]
        for p in projects {
            var parts = [p.name, p.remote.isEmpty ? "-" : p.remote]
            if let rel = p.relativePath, !rel.isEmpty { parts.append(rel) }
            lines.append(parts.joined(separator: "\t"))
        }
        try PoolFile.write(Data((lines.joined(separator: "\n") + "\n").utf8), to: projectsConfURL, root: rootURL)
        forgetBacklogPlaces()
        // what the readable conflict copies held is in `projects` (it is based on `readProjects()`); unreadable ones stay
        for copy in readableProjectsConflictCopies() {
            _ = try? PoolFile.remove(copy.url, root: rootURL)
        }
    }

    /// Adds the project – or updates the entry of that name. A new name must work on every system
    /// (`PoolPath.isValidNewName`), so machines with another system can create its folder; a name already in the list
    /// stays usable, and with `keepingName` (reactivating an archived project, importing an older pool) any safe name is
    /// taken as it was.
    public func addProject(_ entry: ProjectEntry, keepingName: Bool = false) throws {
        try Self.checkName(entry.name)
        var list = try readProjects()
        if let idx = list.firstIndex(where: { $0.name == entry.name }) {
            list[idx] = entry
        } else {
            guard keepingName || PoolPath.isValidNewName(entry.name) else { throw PoolError.invalidName(entry.name) }
            list.append(entry)
        }
        try saveProjects(list)
    }

    /// Removes the project entry with exactly this name (and its place in the categories).
    /// Returns false and writes nothing when no entry has this name. Its own AIs and models (`kiJeProjekt`,
    /// `modelleJeProjekt`) and when its documentation is written (`dokuWann`) go with it – unless `keepSettings` (archiving: a reactivated project has them again). Once the
    /// entry is gone, a failed cleanup of those settings is not an error: they only apply to a listed project.
    @discardableResult
    public func removeProject(named name: String, keepSettings: Bool = false) throws -> Bool {
        var list = try readProjects()
        _ = try readOrganizationRaw()  // both files must be readable before either is changed
        guard list.contains(where: { $0.name == name }) else { return false }
        list.removeAll { $0.name == name }
        try saveProjects(list)
        try updateOrganization { org in
            for i in org.categories.indices {
                org.categories[i].projects.removeAll { $0 == name }
            }
        }
        if !keepSettings {
            try? resetProjectSettings(project: name)
            try? setBacklogSetting(.private, for: name)
            try? setDocWhen(.fragen, project: name)
        }
        return true
    }

    // MARK: - Organization (`organize.json`)

    /// The settings for showing them – the defaults when `organize.json` can't be read. Never the base for writing:
    /// that is `updateOrganization`.
    public func loadOrganization() -> Organization {
        guard let data = (try? PoolFile.readIfPresent(organizeURL, root: rootURL)) ?? nil,
              let org = try? Self.decoder.decode(Organization.self, from: data) else {
            return Organization()
        }
        return org
    }

    /// The raw content of `organize.json`: `[:]` when the file doesn't exist; throws when it exists but isn't a
    /// readable JSON object (cut off, kept only online by the sync service, not yet downloaded, no rights) – it must
    /// not be written then.
    func readOrganizationRaw() throws -> [String: Any] {
        let data: Data
        do {
            guard let read = try PoolFile.readIfPresent(organizeURL, root: rootURL) else { return [:] }
            data = read
        } catch let error as PoolError {
            throw error
        } catch {
            throw PoolError.unreadable("organize.json", error.localizedDescription)
        }
        guard let raw = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw PoolError.unreadable("organize.json", "kein gültiges JSON")
        }
        return raw
    }

    /// Writes `categories` and `cli` and keeps every other key already in `organize.json`, so a pool that other
    /// tools (or older versions) also use doesn't lose their settings. Prefer `updateOrganization`, which only
    /// writes what really changed.
    public func saveOrganization(_ org: Organization) throws {
        try refuseIfMoved(writing: "organize.json")
        var merged = try readOrganizationRaw()
        let ours = try Self.encoder.encode(org)
        if let fresh = try JSONSerialization.jsonObject(with: ours) as? [String: Any] {
            for (k, v) in fresh { merged[k] = v }
        }
        try writeOrganizationRaw(merged)
    }

    /// Read-modify-write of `organize.json`: reads it fresh, applies `change` and writes back only what changed –
    /// `categories` as a whole, and in `cli` only the roles whose value changed. A value this version doesn't know
    /// (e.g. a newer AI name) stays in the file until exactly that role is set anew. Throws without writing when the
    /// file exists but can't be read. Changes to `models` and `drives` are not written here – that is `setModel` and
    /// `setProjectDrive`.
    public func updateOrganization(_ change: (inout Organization) throws -> Void) throws {
        try refuseIfMoved(writing: "organize.json")
        var raw = try readOrganizationRaw()
        let before = Self.decodeOrganization(raw)
        var after = before
        try change(&after)
        if after.categories != before.categories {
            raw["categories"] = try JSONSerialization.jsonObject(with: Self.encoder.encode(after.categories))
        }
        if after.cli != before.cli {
            var cli = raw["cli"] as? [String: Any] ?? [:]
            if after.cli.develop != before.cli.develop { cli["develop"] = after.cli.develop.rawValue }
            if after.cli.plan != before.cli.plan { cli["plan"] = after.cli.plan.rawValue }
            if after.cli.review != before.cli.review { cli["review"] = after.cli.review.rawValue }
            if after.cli.design != before.cli.design { cli["design"] = after.cli.design.rawValue }
            // no choice of its own removes the key (the builder documents)
            if after.cli.document != before.cli.document { cli["document"] = after.cli.document?.rawValue }
            if after.cli.autoMergeAfterGreenReview != before.cli.autoMergeAfterGreenReview {
                cli["autoMergeAfterGreenReview"] = after.cli.autoMergeAfterGreenReview
            }
            if after.cli.reviewMayRunCommands != before.cli.reviewMayRunCommands {
                cli["reviewMayRunCommands"] = after.cli.reviewMayRunCommands
            }
            raw["cli"] = cli
        }
        try writeOrganizationRaw(raw)
    }

    /// Read-modify-write of the raw `organize.json` (for the keys written entry by entry): reads it fresh, applies
    /// `change` and writes it back. Throws without writing when the file exists but can't be read.
    private func updateOrganizationRaw(_ change: (inout [String: Any]) throws -> Void) throws {
        try refuseIfMoved(writing: "organize.json")
        let before = try readOrganizationRaw()
        var raw = before
        try change(&raw)
        func canonical(_ object: [String: Any]) -> Data? { try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]) }
        if let a = canonical(before), let b = canonical(raw), a == b { return }  // nothing changed: nothing is written
        try writeOrganizationRaw(raw)
    }

    static let modelsKey = "modelle"
    static let modelsPerProjectKey = "modelleJeProjekt"
    static let drivesPerProjectKey = "kiJeProjekt"
    static let docWhenKey = "dokuWann"
    static let rightsKey = "rechte"
    static let rightsPerProjectKey = "rechteJeProjekt"

    /// Sets (or with nil removes) the value at `path` inside nested objects; levels that become empty are removed, a
    /// level that isn't an object is replaced only when a value is set.
    static func setNested(_ object: inout [String: Any], _ path: [String], _ value: Any?) {
        guard let key = path.first else { return }
        if path.count == 1 {
            object[key] = value
            return
        }
        var child = object[key] as? [String: Any] ?? [:]
        if value == nil, object[key] as? [String: Any] == nil { return }
        setNested(&child, Array(path.dropFirst()), value)
        object[key] = child.isEmpty ? nil : child
    }

    // MARK: - AIs and models per role and project

    /// The AIs that apply in `project` (nil = for all projects): `kiJeProjekt` → `cli`, all rules applied. From Stapel E
    /// on, this is the only way `rb`, cockpit, app and service learn the AI of a role.
    public func drives(project: String?) -> EffectiveDrives {
        let org = loadOrganization()
        return DriveChoice.effective(cli: org.cli, project: project, settings: org.drives)
    }

    /// Enters `raw` as the AI of `role` in `project` (`kiJeProjekt`); nil removes the entry (the project uses the AI for
    /// all projects again; for `doku` also `bau-ki`: the project's builder documents) – for `bauen` also a reviewer entry
    /// that changes nothing any more (`reviewerEntryIsSpare`). An AI the role's rule forbids →
    /// `PoolError.invalidDrive`, nothing written. Setting `bauen` to
    /// an AI the project's reviewer may not check also enters a new reviewer for the project in the same step (the
    /// first allowed one that is `installed`, as `CLIDriveConfig.settingDevelop`) and returns it; `cli` stays untouched.
    @discardableResult
    public func setProjectDrive(_ raw: String?, role: DriveRole, project: String, installed: [DriveKind]) throws -> DriveKind? {
        try Self.checkName(project)
        var switchedReviewer: DriveKind?
        try updateOrganizationRaw { raw0 in
            let org = Self.decodeOrganization(raw0)
            let base = DriveChoice.effective(cli: org.cli, project: project, settings: org.drives)
            guard let raw else {
                Self.setNested(&raw0, [Self.drivesPerProjectKey, project, role.rawValue], nil)
                if role == .bauen, Self.reviewerEntryIsSpare(Self.decodeOrganization(raw0), project: project) {
                    Self.setNested(&raw0, [Self.drivesPerProjectKey, project, DriveRole.pruefen.rawValue], nil)
                }
                return
            }
            if let problem = DriveChoice.problem(setting: role, to: raw, base: base) { throw PoolError.invalidDrive(problem) }
            let slug: String
            switch role {
            case .design: slug = DesignDrive.fromCLI(raw)?.cliSlug ?? raw
            case .doku where raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == DriveSettings.buildDriveWord:
                slug = DriveSettings.buildDriveWord
            default: slug = DriveKind.fromCLI(raw)?.cliSlug ?? raw
            }
            Self.setNested(&raw0, [Self.drivesPerProjectKey, project, role.rawValue], slug)
            if role == .bauen, let kind = DriveKind.fromCLI(raw),
               let reviewer = base.config.settingDevelop(kind, installed: installed).changedReviewer {
                Self.setNested(&raw0, [Self.drivesPerProjectKey, project, DriveRole.pruefen.rawValue], reviewer.cliSlug)
                switchedReviewer = reviewer
            }
        }
        return switchedReviewer
    }

    /// After the project's builder went back to the one for all projects: a reviewer entered for the project (often by
    /// Relaybox itself when the builder was set, decision 84) that now changes nothing – the reviewer for all projects –
    /// or that the rule would switch anyway (`.adjusted`) goes along; otherwise the project would still deviate.
    static func reviewerEntryIsSpare(_ org: Organization, project: String) -> Bool {
        guard let stored = org.drives.perProject[project]?[.pruefen], let kind = DriveKind.fromCLI(stored), kind != .copilot
        else { return false }
        let after = DriveChoice.effective(cli: org.cli, project: project, settings: org.drives)
        switch after.sources[.pruefen] {
        case .adjusted?: return true
        case .project?: return kind == org.cli.effectiveReview(developedWith: org.cli.develop)
        default: return false
        }
    }

    /// Removes every AI and model entered for `project` (`kiJeProjekt` and `modelleJeProjekt`, also entries this version
    /// doesn't know) – the project uses the settings for all projects again. Nothing is written when it has none.
    public func resetProjectSettings(project: String) throws {
        let raw = try readOrganizationRaw()
        guard (raw[Self.modelsPerProjectKey] as? [String: Any])?[project] != nil
            || (raw[Self.drivesPerProjectKey] as? [String: Any])?[project] != nil
            || (raw[Self.rightsPerProjectKey] as? [String: Any])?[project] != nil else { return }
        try updateOrganizationRaw { raw in
            for key in [Self.modelsPerProjectKey, Self.drivesPerProjectKey, Self.rightsPerProjectKey] {
                Self.setNested(&raw, [key, project], nil)
            }
        }
    }

    /// Enters the model of `role` for the AI `drive` (its short name: `claude`, `codex`, `agy`, `copilot`,
    /// `claude-design`), for all projects (`modelle`) or for `project` (`modelleJeProjekt`). nil removes the entry
    /// (inherit); `""` (the AI's own default even when all projects have another) only with a project; anything else
    /// must be a `ModelName`, else `PoolError.invalidModel` and nothing is written. Only this one entry is written.
    public func setModel(_ model: String?, role: DriveRole, drive: String, project: String?) throws {
        if let project { try Self.checkName(project) }
        let known = DriveKind.allCases.map(\.cliSlug) + DesignDrive.allCases.map(\.cliSlug)
        guard known.contains(drive) else { throw PoolError.invalidDrive(DriveChoice.unknownDrive(drive)) }
        var value: String?
        if let model {
            if model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                guard project != nil else { throw PoolError.invalidModel(ModelName.problem("") ?? "") }
                value = ""
            } else {
                guard let name = ModelName(model) else { throw PoolError.invalidModel(ModelName.problem(model) ?? "") }
                value = name.value
            }
        }
        let path = project.map { [Self.modelsPerProjectKey, $0, role.rawValue, drive] }
            ?? [Self.modelsKey, role.rawValue, drive]
        try updateOrganizationRaw { raw in
            Self.setNested(&raw, path, value)
        }
    }

    /// Enters the rights level of `role` (`RightsLevel`, only `bauen`, `planen`, `design`), for all projects (`rechte`)
    /// or for `project` (`rechteJeProjekt`). nil removes the entry (inherit); for all projects `standard` removes it as
    /// well (it is the default). A role without a level → `PoolError.invalidDrive`, nothing written. Only this one entry
    /// is written.
    public func setRights(_ level: RightsLevel?, role: DriveRole, project: String?) throws {
        if let project { try Self.checkName(project) }
        if let problem = RightsLevel.roleProblem(role) { throw PoolError.invalidDrive(problem) }
        let value: String? = (project == nil && level == .standard) ? nil : level?.rawValue
        let path = project.map { [Self.rightsPerProjectKey, $0, role.rawValue] } ?? [Self.rightsKey, role.rawValue]
        try updateOrganizationRaw { raw in
            Self.setNested(&raw, path, value)
        }
    }

    // MARK: - When the documentation is written (per person)

    /// Enters when `rb` writes `project`'s documentation after a passed review (`organize.json › dokuWann`, this
    /// person's own choice): `fragen` removes the entry (it is the default; empty levels go), `immer`/`nie` write it.
    /// Only this one entry is written; nothing when it doesn't change. Never carried into a shared backlog.
    public func setDocWhen(_ when: DocSettings.When, project: String) throws {
        try Self.checkName(project)
        try updateOrganizationRaw { raw in
            Self.setNested(&raw, [Self.docWhenKey, project], when == .fragen ? nil : when.rawValue)
        }
    }

    // MARK: - Backlog per project (private in the pool | shared in the project's repository)

    static let backlogsKey = "backlogs"

    /// Where `project`'s backlog lies, read fresh from `organize.json`: private when the file or a usable entry is
    /// missing. Throws when the file exists but can't be read (only online, cut off, no answer in time) – whether the
    /// backlog is shared is unknown then, and nothing may be written as if it were private.
    public func backlogSetting(of project: String) throws -> BacklogSetting {
        let raw = try readOrganizationRaw()
        return Organization.backlogs(raw: raw[Self.backlogsKey])[project] ?? .private
    }

    /// Enters where `project`'s backlog lies (`organize.json › backlogs › <Projekt>`): shared writes `art` and `zweig`
    /// over the entry (keys this version doesn't know stay), private removes the entry. Only this one entry is
    /// written; nothing when it doesn't change. A branch name that can't be one → `PoolError.invalidBranch`; a file
    /// that can't be read → its error – nothing written either way.
    public func setBacklogSetting(_ setting: BacklogSetting, for project: String) throws {
        try Self.checkName(project)
        if setting.isShared, !BacklogSetting.isValidBranch(setting.branch) { throw PoolError.invalidBranch(setting.branch) }
        try updateOrganizationRaw { raw in
            guard setting.isShared else {
                Self.setNested(&raw, [Self.backlogsKey, project], nil)
                return
            }
            var entry = (raw[Self.backlogsKey] as? [String: Any])?[project] as? [String: Any] ?? [:]
            entry["art"] = BacklogSetting.sharedWord
            entry["zweig"] = setting.branch
            Self.setNested(&raw, [Self.backlogsKey, project], entry)
        }
    }

    private static func decodeOrganization(_ raw: [String: Any]) -> Organization {
        guard let data = try? JSONSerialization.data(withJSONObject: raw),
              let org = try? decoder.decode(Organization.self, from: data) else { return Organization() }
        return org
    }

    private func writeOrganizationRaw(_ raw: [String: Any]) throws {
        try PoolFile.makeFolder(rootURL)
        let data = try JSONSerialization.data(withJSONObject: raw, options: [.prettyPrinted, .sortedKeys])
        defer { forgetBacklogPlaces() }  // also when the write's outcome is unclear
        try PoolFile.write(data, to: organizeURL, root: rootURL)
    }

    // MARK: - What lies only online

    /// How much of the pool the sync service keeps only online right now – found by listing folders and looking at
    /// files, never by opening one.
    public struct PoolAvailability: Equatable, Sendable {
        /// Files (and folders, each counted once) that lie only online.
        public var notLocalCount = 0
        /// Files the sync service is loading right now.
        public var loadingCount = 0
        /// The service most of them belong to (on a tie the one seen first), as far as it could be made out – a pool
        /// put together from folders of several services names the most frequent.
        public var service: OnDemandService?
        /// Up to three of them, as paths inside the pool (a folder as „Ordner <Pfad>“).
        public var examples: [String] = []
        /// The folders among them (each counted once in `notLocalCount`), as paths inside the pool.
        public var notLocalFolders: [String] = []
        /// The pool folder itself lies only online.
        public var poolNotLocal = false

        public init() {}

        public var isComplete: Bool { notLocalCount == 0 && loadingCount == 0 }
    }

    /// One entry of the pool the sync service keeps only online (or is loading) – for `rb pool laden`.
    public struct NotLocalEntry: Equatable, Sendable {
        /// The file or folder as it lies in the pool (for a Nextcloud/ownCloud placeholder: the placeholder file).
        public var url: URL
        /// The path inside the pool (the placeholder without its ending; the pool folder itself: „Pool-Ordner“).
        public var label: String
        public var service: OnDemandService
        /// The sync service is loading it right now.
        public var loading: Bool
        /// A folder (or the pool folder itself) – it isn't listed, so what lies in it isn't counted yet.
        public var isFolder: Bool
        /// A placeholder file of Nextcloud's or ownCloud's virtual files (`….nextcloud`): the real file is missing –
        /// only their own program loads it.
        public var isPlaceholderFile: Bool

        public init(url: URL, label: String, service: OnDemandService, loading: Bool = false, isFolder: Bool = false,
                    isPlaceholderFile: Bool = false) {
            self.url = url
            self.label = label
            self.service = service
            self.loading = loading
            self.isFolder = isFolder
            self.isPlaceholderFile = isPlaceholderFile
        }
    }

    /// Looks at the pool folder, its files, `inbox/`, `archive/` and every project's `tasks/` and `features/`.
    public func availability() -> PoolAvailability {
        notLocalEntries().availability
    }

    /// `availability()` together with every entry it counted (same places, same looks – nothing is opened).
    public func notLocalEntries() -> (availability: PoolAvailability, entries: [NotLocalEntry]) {
        var result = PoolAvailability()
        var found: [NotLocalEntry] = []
        let memo = PoolFile.FolderMemo()
        var perService: [OnDemandService: Int] = [:]
        func count(_ presence: FilePresence, _ label: String, url: URL, folder: String? = nil, isFolder: Bool = false,
                   placeholder: Bool = false) {
            let service: OnDemandService
            switch presence {
            case .onlineOnly(let s):
                result.notLocalCount += 1
                service = s
                if let folder { result.notLocalFolders.append(folder) }
            case .loading(let s):
                result.loadingCount += 1
                service = s
            case .local, .missing:
                return
            }
            found.append(NotLocalEntry(url: url, label: label, service: service, loading: presence == .loading(service),
                                         isFolder: isFolder || folder != nil, isPlaceholderFile: placeholder))
            perService[service, default: 0] += 1
            if let current = result.service {
                if perService[service, default: 0] > perService[current, default: 0] { result.service = service }
            } else {
                result.service = service
            }
            if result.examples.count < 3 { result.examples.append(label) }
        }
        func entries(_ dir: URL, _ rel: String) -> [URL] {
            do {
                return try PoolFile.list(dir, root: rootURL, memo: memo)
            } catch PoolError.notLocal(_, let service) {
                count(.onlineOnly(service), "Ordner \(rel)", url: dir, folder: rel)
                return []
            } catch {
                return []
            }
        }
        func lookAtFiles(in dir: URL, _ rel: String, skipping: Set<String> = []) {
            let urls = entries(dir, rel).sorted(by: { $0.lastPathComponent < $1.lastPathComponent }).filter {
                !$0.lastPathComponent.hasPrefix(".") && !skipping.contains($0.lastPathComponent)
            }
            // bundled looks: one job on the reader thread per slice of time, not per file (a time limit: stop)
            let looks = (try? PoolFile.presences(of: urls, root: rootURL, memo: memo)) ?? []
            for (url, presence) in zip(urls, looks) {
                guard let presence else { continue }
                let name = url.lastPathComponent
                let target = Self.placeholderTarget(name)
                let shown = target ?? name
                count(presence, rel.isEmpty ? shown : rel + "/" + shown, url: url, placeholder: target != nil)
            }
        }
        let rootPresence = (try? PoolFile.presence(of: rootURL)) ?? .local
        switch rootPresence {
        case .onlineOnly(let service), .loading(let service):
            result.poolNotLocal = true
            result.notLocalCount = 1
            result.service = service
            result.examples = ["Pool-Ordner"]
            found = [NotLocalEntry(url: rootURL, label: "Pool-Ordner", service: service,
                                     loading: rootPresence == .loading(service), isFolder: true)]
            return (result, found)
        case .local, .missing:
            break
        }
        lookAtFiles(in: rootURL, "", skipping: ["inbox", "projects", "archive"])
        lookAtFiles(in: inboxDir, "inbox")
        lookAtFiles(in: rootURL.appendingPathComponent("archive"), "archive")
        let projectsDir = rootURL.appendingPathComponent("projects")
        for project in entries(projectsDir, "projects").sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            let name = project.lastPathComponent
            guard !name.hasPrefix(".") else { continue }
            let rel = "projects/\(name)"
            switch (try? PoolFile.presence(of: project, root: rootURL, memo: memo)) ?? .missing {
            case .onlineOnly(let service):
                count(.onlineOnly(service), "Ordner \(rel)", url: project, folder: rel)
            case .loading(let service):
                count(.loading(service), "Ordner \(rel)", url: project, isFolder: true)
            case .missing:
                continue
            case .local:
                guard case .found(_, directory: true) = try? PoolFile.statOutcome(project) else { continue }
                lookAtFiles(in: project.appendingPathComponent("tasks"), rel + "/tasks")
                lookAtFiles(in: project.appendingPathComponent("features"), rel + "/features")
            }
        }
        return (result, found)
    }

    // MARK: - WorkItems

    /// What a project's (or the inbox's) item folder holds: the readable items (conflict copies merged), the files
    /// that can't be read as an item even leniently (cut off, not yet downloaded, no rights), and the numbers that
    /// can still be made out in those – so a new item never takes a number an unreadable one already has.
    public struct ItemScan: Sendable {
        public var items: [WorkItem]
        public var unreadable: [String]
        public var looseNumbers: [Int]
        /// Files the sync service keeps only online so far – not opened, so not shown; a folder that lies only online
        /// (`tasks`, `inbox`) stands here as one entry with its name. Never in `unreadable`.
        public var notLocal: [String] = []
        /// The sync service of the first file in `notLocal`, as far as it could be made out.
        public var service: OnDemandService?
        /// `organize.json` can't be read, so whether the project's backlog is shared is unknown: nothing was read
        /// (`folderProblem` is `backlogSettingUnreadable`).
        public var settingUnreadable = false
        /// The project's backlog is shared, but this machine has no usable copy (none yet, or one of another repository):
        /// nothing was read (`folderProblem` says which).
        public var notConnected = false
        /// Why each file in `notLocal`/`unreadable` couldn't be read; key `""`: the folder itself.
        var problems: [String: PoolError] = [:]
        /// Files in `unreadable` without a number that could still be made out.
        var unnumbered: [String] = []

        /// Why the folder itself couldn't be listed (only online, no answer in time, unreadable) – then `items` says
        /// nothing about what is in it (never „empty“), nil when it could.
        public var folderProblem: PoolError? { problems[""] }

        /// Why no number may be given out in this folder right now: a file in it lies only online or can't be read
        /// and has no number that could be made out – a new number might be one that file already has (rule d).
        var numberingBlocker: PoolError? {
            if let folder = problems[""] { return folder }
            if let first = notLocal.first, let problem = problems[first] { return problem }
            if let first = unnumbered.first { return problems[first] ?? .unreadable(first, "kein lesbares Vorhaben") }
            return nil
        }

        /// Why the item `id` can't be read although its file is there (or may be: its folder lies only online), or nil.
        func problem(forItem id: String) -> PoolError? {
            problems[""] ?? problems["\(id).json"]
        }
    }

    /// The name of the pool file a Nextcloud/ownCloud placeholder (`<Datei>.nextcloud`) stands for, or nil.
    static func placeholderTarget(_ fileName: String) -> String? {
        let low = fileName.lowercased()
        for entry in PoolFile.placeholderSuffixes where low.hasSuffix(entry.suffix) && low.count > entry.suffix.count {
            return String(fileName.dropLast(entry.suffix.count))
        }
        return nil
    }

    /// Every item has the project of the folder it was loaded from (`nil` in the inbox), whatever its file says, and
    /// only attachment names that are one path part; a file whose id can't be a file name is left out. A file the
    /// sync service keeps only online is never opened (`notLocal`); a file that can't be read safely – also one of
    /// only zero bytes – is `unreadable`, never an empty item.
    public func scanItems(project: String?) -> ItemScan {
        if let project, !PoolPath.isSafeComponent(project) { return ItemScan(items: [], unreadable: [], looseNumbers: []) }
        return scanItems(project: project, in: place(project))
    }

    /// `scanItems` in a given place – `pooledPlace` reads the pool folder of a project whatever its setting says.
    func scanItems(project: String?, in place: ProjectPlace) -> ItemScan {
        var scan = ItemScan(items: [], unreadable: [], looseNumbers: [])
        if let project, !PoolPath.isSafeComponent(project) { return scan }
        if let problem = place.readProblem {
            scan.problems[""] = place.scanProblem ?? problem
            Self.flag(problem, settingUnreadable: &scan.settingUnreadable, notConnected: &scan.notConnected)
            return scan
        }
        let dir = project == nil ? inboxDir : place.root.appendingPathComponent("tasks")
        let fileRoot = place.fileRoot
        let memo = PoolFile.FolderMemo()
        let files: [URL]
        do {
            files = try PoolFile.list(dir, root: fileRoot, memo: memo)
        } catch let error as PoolError {
            Self.note(error, file: dir.lastPathComponent, key: "", in: &scan)
            return scan
        } catch {
            Self.note(.unreadable(dir.lastPathComponent, error.localizedDescription), file: dir.lastPathComponent, key: "", in: &scan)
            return scan
        }
        let names = Set(files.map(\.lastPathComponent))
        var byID: [String: [WorkItem]] = [:]
        for url in files.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            let name = url.lastPathComponent
            if let target = Self.placeholderTarget(name), URL(fileURLWithPath: target).pathExtension == "json" {
                // `<id>.json.nextcloud`: the item lies only online (unless the file itself is there as well)
                if !names.contains(target) {
                    Self.note(.notLocal(target, PoolFile.suffixService(fileName: name) ?? .other(name: nil)), file: target, key: target, in: &scan)
                }
                continue
            }
            guard url.pathExtension == "json" else { continue }
            let data: Data
            do {
                guard let read = try PoolFile.readIfPresent(url, root: fileRoot, memo: memo) else { continue }  // gone meanwhile
                data = read
            } catch let error as PoolError {
                Self.note(error, file: name, key: name, in: &scan)
                if case .notLocal = error {} else { scan.unnumbered.append(name) }
                continue
            } catch {
                Self.note(.unreadable(name, error.localizedDescription), file: name, key: name, in: &scan)
                scan.unnumbered.append(name)
                continue
            }
            let modified = PoolFile.modified(url)
            if var item = Self.decodeItem(data, fileDate: modified) {
                guard PoolPath.isSafeComponent(item.id) else { continue }
                item.project = project
                item.attachments = item.attachments.filter(PoolPath.isSafeComponent)
                byID[item.id, default: []].append(item)
            } else {
                Self.note(.unreadable(name, "kein lesbares Vorhaben"), file: name, key: name, in: &scan)
                if let n = Self.looseNumber(in: data) { scan.looseNumbers.append(n) } else { scan.unnumbered.append(name) }
            }
        }
        scan.items = byID.values.map(Self.mergeAll).sorted { ($0.created, $0.id) < ($1.created, $1.id) }
        return scan
    }

    /// Sets the flag of a scan that read nothing because of where the backlog lies.
    private static func flag(_ problem: PoolError, settingUnreadable: inout Bool, notConnected: inout Bool) {
        switch problem {
        case .backlogSettingUnreadable: settingUnreadable = true
        case .sharedBacklogMissing, .sharedBacklogForeign: notConnected = true
        default: break
        }
    }

    /// Files a scan couldn't read: only online → `notLocal` (with the service), anything else → `unreadable`.
    private static func note(_ error: PoolError, file: String, key: String, in scan: inout ItemScan) {
        scan.problems[key] = error
        if case .notLocal(_, let service) = error {
            scan.notLocal.append(file)
            if scan.service == nil { scan.service = service }
        } else {
            scan.unreadable.append(file)
        }
    }

    public func loadItems(project: String?) -> [WorkItem] {
        scanItems(project: project).items
    }

    static func decodeItem(_ data: Data, fileDate: Date?) -> WorkItem? {
        let d = decoder
        d.userInfo[.fallbackDate] = fileDate ?? Date()
        return try? d.decode(WorkItem.self, from: data)
    }

    /// The item number written in a file that can't be read as an item (`"number": 7`), if one can be made out.
    static func looseNumber(in data: Data) -> Int? {
        let text = String(decoding: data, as: UTF8.self)
        guard let regex = try? NSRegularExpression(pattern: #"(?<!\\)"number"\s*:\s*([0-9]{1,9})"#),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let range = Range(match.range(at: 1), in: text) else { return nil }
        return Int(text[range])
    }

    /// Two copies of one item (a sync service's conflict copy). Same result whichever comes first: see `mergeAll`.
    static func merge(_ a: WorkItem, _ b: WorkItem) -> WorkItem {
        mergeAll([a, b])
    }

    /// All copies of one item merged into one – the result doesn't depend on the order of the copies (file names
    /// differ per sync service). The newest copy (`isNewer`) wins stage, bug flag, discarded flag, number, title and
    /// description; from every other copy
    /// - notes and attachments are kept (a developer note or a review verdict is never dropped),
    /// - criteria are united by id (the winner's order first, the others' missing ones behind; text of the winner,
    ///   ticked when any copy ticked it),
    /// - its description is used when the winner's is empty,
    /// - a title or (both non-empty) description that differs is kept as one note (`mergeNote`), so nothing typed on
    ///   either machine is lost when the conflict copies are removed with the next save.
    static func mergeAll(_ copies: [WorkItem]) -> WorkItem {
        let ranked = copies.sorted { isNewer($0, than: $1) }
        guard var result = ranked.first else { preconditionFailure("mergeAll needs at least one copy") }
        for other in ranked.dropFirst() {
            if result.details.isEmpty, !other.details.isEmpty {
                result.details = other.details
            }
            var lost: [String] = []
            if other.title != result.title { lost.append("Titel: „\(other.title)“") }
            if !other.details.isEmpty, other.details != result.details { lost.append("Beschreibung: \(other.details)") }

            for c in other.criteria {
                if let i = result.criteria.firstIndex(where: { $0.id == c.id }) {
                    if c.checked { result.criteria[i].checked = true }
                } else {
                    result.criteria.append(c)
                }
            }
            var seen = Set(result.notes.map(\.id))
            for n in other.notes where seen.insert(n.id).inserted { result.notes.append(n) }
            if !lost.isEmpty {
                let note = mergeNote(lost: lost, from: other)
                if seen.insert(note.id).inserted { result.notes.append(note) }
            }
            for f in other.attachments where !result.attachments.contains(f) { result.attachments.append(f) }
            if result.createdBy == nil { result.createdBy = other.createdBy }
        }
        result.notes = result.notes.enumerated()
            .sorted { ($0.element.date, $0.offset) < ($1.element.date, $1.offset) }
            .map(\.element)
        return result
    }

    /// The note keeping what a losing copy had in title/description. Its id comes from a stable hash of that copy's
    /// title and description, so loading (and saving) the same conflict copies again never adds it twice.
    static func mergeNote(lost: [String], from other: WorkItem) -> ItemNote {
        let id = "merge-" + fnv1a64(other.title + "\u{0}" + other.details)
        let text = "Zwei Rechner haben dieses Vorhaben gleichzeitig geändert. Nicht übernommener Stand – "
            + lost.joined(separator: " · ")
        return ItemNote(id: id, date: other.updated, machine: "", text: text)
    }

    /// FNV-1a (64 bit) as 16 hex digits – stable across processes and platforms, unlike `hashValue`.
    static func fnv1a64(_ text: String) -> String {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in text.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01b3
        }
        let hex = String(hash, radix: 16)
        return String(repeating: "0", count: 16 - hex.count) + hex
    }

    /// Strict order for picking the winning copy, the same on every machine: the later `updated`; on a tie the longer
    /// encoded content, then the greater title, then the greater description, then the encoded bytes.
    static func isNewer(_ a: WorkItem, than b: WorkItem) -> Bool {
        if a.updated != b.updated { return a.updated > b.updated }
        let ea = (try? encoder.encode(a)) ?? Data()
        let eb = (try? encoder.encode(b)) ?? Data()
        if ea.count != eb.count { return ea.count > eb.count }
        if a.title != b.title { return a.title > b.title }
        if a.details != b.details { return a.details > b.details }
        return eb.lexicographicallyPrecedes(ea)
    }

    /// Deletes the sync conflict copies of an item (other files in `dir` holding the same id). Only called right
    /// after `<id>.json` was written from a merged, freshly loaded state. A copy the sync service keeps only online is
    /// never opened nor deleted – it stays (and `scanItems` counts it in `notLocal`).
    private func removeConflictCopies(of id: String, in dir: URL, root: URL) {
        guard let files = try? PoolFile.list(dir, root: root) else { return }
        for url in files where url.pathExtension == "json" && url.lastPathComponent != "\(id).json" && url.lastPathComponent.hasPrefix(id) {
            // ids may be prefixes of other ids (older pools): delete only files that really hold this item
            if let data = try? PoolFile.read(url, root: root), let other = try? Self.decoder.decode(WorkItem.self, from: data), other.id == id {
                _ = try? PoolFile.remove(url, root: root)
            }
        }
    }

    /// How many item files in the given places (`nil`: the inbox) couldn't be read – only online or unreadable –,
    /// and the service of the first that lies only online. A folder that couldn't be read counts once. For „not
    /// found“: an item that couldn't be read is never „not there“.
    public func unreadItems(in places: [String?]) -> UnreadItems {
        var unread = UnreadItems()
        for place in places {
            let scan = scanItems(project: place)
            if let folder = scan.problems[""] {
                if case .notLocal = folder { unread.notLocalFolders += 1 } else { unread.unreadableFolders += 1 }
            } else {
                unread.notLocal += scan.notLocal.count
                unread.unreadable += scan.unreadable.count
            }
            if unread.service == nil { unread.service = scan.service }
        }
        return unread
    }

    /// What `unreadItems(in:)` found.
    public struct UnreadItems: Equatable, Sendable {
        public var notLocal = 0
        public var unreadable = 0
        public var notLocalFolders = 0
        public var unreadableFolders = 0
        public var service: OnDemandService?

        public init(notLocal: Int = 0, unreadable: Int = 0, notLocalFolders: Int = 0, unreadableFolders: Int = 0,
                    service: OnDemandService? = nil) {
            self.notLocal = notLocal
            self.unreadable = unreadable
            self.notLocalFolders = notLocalFolders
            self.unreadableFolders = unreadableFolders
            self.service = service
        }

        public var isEmpty: Bool { notLocal + unreadable + notLocalFolders + unreadableFolders == 0 }
    }

    /// `unreadItems(in:)` for every project and the inbox.
    public func unreadItemsEverywhere() -> UnreadItems {
        unreadItems(in: [nil] + loadProjects().map { Optional($0.name) })
    }

    public func loadAllItems() -> [WorkItem] {
        var all = loadItems(project: nil)
        for p in loadProjects() {
            all.append(contentsOf: loadItems(project: p.name))
        }
        return all
    }

    /// The next free number. Counts the numbers still recognizable in unreadable files too, but never fails because
    /// of them (a file that stays broken must not block the project); a double number is healed by
    /// `renumberDuplicates`.
    public func nextNumber(in project: String?) -> Int {
        Self.nextNumber(after: scanItems(project: project))
    }

    private static func nextNumber(after scan: ItemScan) -> Int {
        ((scan.items.compactMap(\.number) + scan.looseNumbers).max() ?? 0) + 1
    }

    /// The next free number for a new or moved item – throws instead when the folder holds a file that lies only
    /// online or can't be read and has no number that could be made out (its number is unknown, a new one might
    /// collide with it). Nothing is created, moved or renumbered then.
    private func freeNumber(in project: String?) throws -> Int {
        let scan = scanItems(project: project)
        if let blocker = scan.numberingBlocker { throw blocker }
        return Self.nextNumber(after: scan)
    }

    /// Two machines that create an item before the sync folder caught up both pick the same number. The oldest
    /// item keeps it; every younger one gets the next free number and a note saying so. Deterministic (by creation
    /// date, then id), so machines doing this independently agree. Returns the renamed tags (old → new).
    /// Throws (and renumbers nothing) while a file of that folder lies only online or can't be read without a number
    /// that could be made out – which item is the older one is unknown then.
    /// Only for private projects and the inbox: in a shared backlog what lies on the server keeps its number, and only
    /// items not yet carried get another one while carrying (`SharedBacklog.renumber`) – here nothing happens then.
    @discardableResult
    public func renumberDuplicates(project: String?) throws -> [(from: String, to: String)] {
        if place(project).isShared { return [] }
        return try writing([project]) { try renumberDuplicatesNow(project: project) }
    }

    private func renumberDuplicatesNow(project: String?) throws -> [(from: String, to: String)] {
        let scan = scanItems(project: project)
        if let blocker = scan.numberingBlocker { throw blocker }
        let items = scan.items  // oldest first
        var next = Self.nextNumber(after: scan)
        var seen = Set<Int>()
        var changes: [(from: String, to: String)] = []
        for item in items {
            guard let n = item.number, !seen.insert(n).inserted else { continue }
            let old = item.tag
            let fresh = next
            next += 1
            let renamed = try? update(id: item.id, project: project) { it in
                it.number = fresh
                it.notes.append(ItemNote(machine: machineName, text: "Nummer \(old) war doppelt vergeben – jetzt \(it.tag)"))
            }
            if let renamed { changes.append((old, renamed.tag)) }
        }
        return changes
    }

    @discardableResult
    public func createItem(
        project: String?,
        title: String,
        details: String = "",
        stage: Stage = .ideas,
        isBug: Bool = false,
        featureID: String? = nil,
        criteria: [Criterion] = []
    ) throws -> WorkItem {
        try writing([project]) {
            try createItemNow(project: project, title: title, details: details, stage: stage, isBug: isBug,
                              featureID: featureID, criteria: criteria)
        }
    }

    private func createItemNow(project: String?, title: String, details: String, stage: Stage, isBug: Bool,
                               featureID: String?, criteria: [Criterion]) throws -> WorkItem {
        // collisions synced in from other machines: fix before counting on (private projects only, see there)
        try renumberDuplicates(project: project)
        var item = WorkItem(
            number: try freeNumber(in: project),
            project: project,
            // no control characters in the pool (and in `.relaybox/backlog.md`): they would reach terminals unfiltered
            title: TerminalText.line(title).trimmingCharacters(in: .whitespacesAndNewlines),
            details: TerminalText.block(details).trimmingCharacters(in: .whitespacesAndNewlines),
            stage: stage,
            isBug: isBug,
            featureID: featureID,
            criteria: criteria
        )
        // a shared backlog names who put it there (saving would, too – here the returned item knows it as well)
        if let project, place(project).isShared { item.createdBy = author(of: project) }
        try saveItem(item)
        return item
    }

    /// `keepUpdated`: keep the item's own `updated` date (imports) instead of stamping now.
    /// In a shared project the item's file is written over its raw JSON: keys this version doesn't know stay, also in
    /// the entries of `notes` and `criteria` (`overlay`) – teams never update all at once. Private projects: as before.
    public func saveItem(_ item: WorkItem, keepUpdated: Bool = false) throws {
        try refuseIfMoved(writing: "\(item.id).json")
        try Self.checkName(item.id)
        if let project = item.project { try Self.checkName(project) }
        try writing([item.project]) {
            var copy = item
            if !keepUpdated { copy.updated = Date() }
            let place = place(copy.project)
            let dir = copy.project == nil ? inboxDir : place.root.appendingPathComponent("tasks")
            try PoolFile.makeFolder(dir, root: place.fileRoot)
            let url = dir.appendingPathComponent("\(copy.id).json")
            var data: Data
            if place.isShared, let project = copy.project {
                // nil: the file couldn't be read – then nobody can say what is new, and nothing is stamped
                let before: Data?? = try? PoolFile.readIfPresent(url, root: place.fileRoot)
                if let before {
                    Self.stampAuthor(author(of: project), on: &copy, machine: machineName, before: before)
                }
                data = try Self.encoder.encode(copy)
                data = Self.overlaid(data, on: before ?? nil, known: WorkItem.codingKeyNames,
                                     nested: ["notes": ItemNote.codingKeyNames, "criteria": Criterion.codingKeyNames])
            } else {
                data = try Self.encoder.encode(copy)
            }
            try PoolFile.write(data, to: url, root: place.fileRoot)
            removeConflictCopies(of: copy.id, in: dir, root: place.fileRoot)
        }
    }

    /// `fresh` (this version's encoding) laid over the raw JSON of the file at `url`, when there is a readable one: the
    /// keys this version writes (`known`) come from `fresh` – one it leaves out (an optional that became nil) is
    /// removed –, every other key of the file stays. The lists named in `nested` are taken from `fresh` in its order;
    /// an entry whose `id` the file has as well keeps the keys of that entry this version doesn't know. When nothing
    /// unknown is kept, the bytes are exactly `fresh`.
    static func overlaid(_ fresh: Data, onFileAt url: URL, root: URL, known: [String], nested: [String: [String]]) -> Data {
        overlaid(fresh, on: (try? PoolFile.readIfPresent(url, root: root)) ?? nil, known: known, nested: nested)
    }

    /// See `overlaid(_:onFileAt:…)`: with the file's content already read (nil: no file, or not readable).
    static func overlaid(_ fresh: Data, on oldData: Data?, known: [String], nested: [String: [String]]) -> Data {
        guard let oldData,
              let old = (try? JSONSerialization.jsonObject(with: oldData)) as? [String: Any],
              let new = (try? JSONSerialization.jsonObject(with: fresh)) as? [String: Any] else { return fresh }
        let merged = overlay(new, on: old, known: known, nested: nested)
        func canonical(_ object: [String: Any]) -> Data? { try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]) }
        if let a = canonical(merged), let b = canonical(new), a == b { return fresh }
        return (try? JSONSerialization.data(withJSONObject: merged, options: [.prettyPrinted, .sortedKeys])) ?? fresh
    }

    /// RF-21: writing into a shared backlog names the person. Every note not yet in the file (`before`: its content,
    /// nil when there is no file yet) that was written on this machine and has no author gets `author`; a new item
    /// gets `createdBy`. Notes of other machines and automatic ones (merging, without a machine) stay without.
    static func stampAuthor(_ author: String, on item: inout WorkItem, machine: String, before: Data?) {
        var known = Set<String>()
        if let before, let object = (try? JSONSerialization.jsonObject(with: before)) as? [String: Any] {
            for case let note as [String: Any] in object["notes"] as? [Any] ?? [] {
                if let id = note["id"] as? String { known.insert(id) }
            }
        }
        for i in item.notes.indices where item.notes[i].author == nil && item.notes[i].machine == machine
            && !machine.isEmpty && !known.contains(item.notes[i].id) {
            item.notes[i].author = author
        }
        if before == nil, item.createdBy == nil { item.createdBy = author }
    }

    /// See `overlaid`: the raw objects.
    static func overlay(_ fresh: [String: Any], on old: [String: Any], known: [String], nested: [String: [String]]) -> [String: Any] {
        var out = old
        for key in known { out[key] = fresh[key] }
        for (key, innerKnown) in nested {
            guard let freshList = fresh[key] as? [Any], let oldList = old[key] as? [Any] else { continue }
            var oldByID: [String: [String: Any]] = [:]
            for case let entry as [String: Any] in oldList {
                if let id = entry["id"] as? String, oldByID[id] == nil { oldByID[id] = entry }
            }
            out[key] = freshList.map { element -> Any in
                guard let entry = element as? [String: Any], let id = entry["id"] as? String, let before = oldByID[id]
                else { return element }
                var merged = before
                for innerKey in innerKnown { merged[innerKey] = entry[innerKey] }
                return merged
            }
        }
        return out
    }

    /// Reads one item fresh from disk (nil if it doesn't exist).
    public func loadItem(id: String, project: String?) -> WorkItem? {
        loadItems(project: project).first { $0.id == id }
    }

    /// Read-modify-write: re-reads the item right before writing and applies only `change`, so whatever other
    /// writers (the Mac app, `rb` on another machine, the AI itself) did to the item in the meantime is kept.
    /// Use this instead of saving an older snapshot. Returns nil when the item no longer exists.
    /// An item whose file lies only online or can't be read throws (`notLocal`/`unreadable`) and stays as it is.
    @discardableResult
    public func update(id: String, project: String?, _ change: (inout WorkItem) throws -> Void) throws -> WorkItem? {
        try writing([project]) {
            let scan = scanItems(project: project)
            guard var item = scan.items.first(where: { $0.id == id }) else {
                if let problem = scan.problem(forItem: id) { throw problem }
                return nil
            }
            try change(&item)
            try saveItem(item)
            return item
        }
    }

    public enum ItemLookup: Equatable, Sendable {
        case found(WorkItem)
        case notFound
        /// Several items fit (the same V-number in several projects, or a number given twice): never guess.
        case ambiguous([WorkItem])
    }

    /// Moves an item into another project (or back to the inbox, `nil`). Numbers count per project, so it gets the
    /// next free number there; attachments move along, a feature link (per project) is dropped. Returns the moved
    /// item, or nil when it doesn't exist or already is there. An item whose file lies only online or can't be read
    /// throws (`notLocal`/`unreadable`) – that is never „doesn't exist“.
    /// Between the pool and a shared backlog (or two of them) – folders that may lie on different drives – the item and
    /// its attachments are copied, and only then the source is deleted.
    @discardableResult
    public func moveItem(id: String, from source: String?, to target: String?) throws -> WorkItem? {
        try refuseIfMoved(writing: "\(id).json")
        if let target { try Self.checkName(target) }
        guard source != target else { return nil }
        return try writing([source, target]) { try moveItemNow(id: id, from: source, to: target) }
    }

    private func moveItemNow(id: String, from source: String?, to target: String?) throws -> WorkItem? {
        let scan = scanItems(project: source)
        guard var item = scan.items.first(where: { $0.id == id }) else {
            if let problem = scan.problem(forItem: id) { throw problem }
            return nil
        }
        let from = place(source)
        let to = place(target)
        let oldAttachments = try attachmentsDir(for: item)
        // into a shared backlog only what fits there (`SharedBacklog.maxAttachmentBytes`) – checked before anything moves
        if to.isShared, from.fileRoot != to.fileRoot, try PoolFile.exists(oldAttachments, root: from.fileRoot) {
            for file in try PoolFile.list(oldAttachments, root: from.fileRoot) {
                if let size = PoolFile.size(file), size > Int64(SharedBacklog.maxAttachmentBytes) {
                    throw PoolError.attachmentTooLarge(file.lastPathComponent, Int(size))
                }
            }
        }
        item.project = target
        item.number = try freeNumber(in: target)
        item.featureID = nil
        if let target, to.isShared, item.createdBy == nil { item.createdBy = author(of: target) }
        let newAttachments = try attachmentsDir(for: item)
        var copiedAttachments = false
        if try PoolFile.exists(oldAttachments, root: from.fileRoot), !(try PoolFile.exists(newAttachments, root: to.fileRoot)) {
            try PoolFile.makeFolder(newAttachments.deletingLastPathComponent(), root: to.fileRoot)
            if from.fileRoot == to.fileRoot {
                try PoolFile.move(oldAttachments, to: newAttachments, root: from.fileRoot)
            } else {
                try PoolFile.copy(oldAttachments, to: newAttachments, root: from.fileRoot)
                copiedAttachments = true
            }
        }
        try saveItem(item)
        let oldDir = source == nil ? inboxDir : from.root.appendingPathComponent("tasks")
        _ = try? PoolFile.remove(oldDir.appendingPathComponent("\(id).json"), root: from.fileRoot)
        removeConflictCopies(of: id, in: oldDir, root: from.fileRoot)
        if copiedAttachments { _ = try? PoolFile.remove(oldAttachments, root: from.fileRoot) }
        return item
    }

    /// Resolves `V-3`, `B-3`, `3` or an item id (or its first 8+ characters). Titles are never searched, and an
    /// unknown number is "not found" – a destructive command must not silently pick some other item.
    public func lookupItem(_ ref: String, in items: [WorkItem]) -> ItemLookup {
        let q = ref.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return .notFound }
        func verdict(_ hits: [WorkItem]) -> ItemLookup? {
            switch hits.count {
            case 0: nil
            case 1: .found(hits[0])
            default: .ambiguous(hits)
            }
        }
        let exact = items.filter {
            $0.tag.lowercased() == q || $0.id.lowercased() == q || (q.count >= 8 && $0.id.lowercased().hasPrefix(q))
        }
        if let v = verdict(exact) { return v }
        var digits = Substring(q)
        if digits.hasPrefix("v-") || digits.hasPrefix("b-") { digits = digits.dropFirst(2) }
        if let n = Int(digits), let v = verdict(items.filter { $0.number == n }) { return v }
        return .notFound
    }

    /// True for input shaped like an item reference (`V-12`, `b-3`, `12`) rather than free text.
    public static func looksLikeItemRef(_ ref: String) -> Bool {
        var q = Substring(ref.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
        if q.hasPrefix("v-") || q.hasPrefix("b-") { q = q.dropFirst(2) }
        return !q.isEmpty && q.allSatisfy(\.isNumber)
    }

    /// The single item `ref` refers to, or nil when there is none or more than one (see `lookupItem`).
    public func findItem(_ ref: String, in items: [WorkItem]) -> WorkItem? {
        if case .found(let item) = lookupItem(ref, in: items) { return item }
        return nil
    }

    // MARK: - Features

    /// What a project's feature folder holds – like `ItemScan`: features the sync service keeps only online are
    /// counted in `notLocal` (never opened, never silently missing), files that can't be read in `unreadable`.
    public struct FeatureScan: Sendable {
        public var features: [Feature] = []
        public var unreadable: [String] = []
        public var notLocal: [String] = []
        public var service: OnDemandService?
        /// As `ItemScan.settingUnreadable`.
        public var settingUnreadable = false
        /// As `ItemScan.notConnected`.
        public var notConnected = false
        var looseNumbers: [Int] = []
        /// Why no feature number may be given out right now (see `ItemScan.numberingBlocker`).
        var numberingBlocker: PoolError?
    }

    /// Like items: a feature has the project of its folder, one whose id can't be a file name is left out.
    public func loadFeatures(project: String) -> [Feature] {
        scanFeatures(project: project).features
    }

    public func scanFeatures(project: String) -> FeatureScan {
        guard PoolPath.isSafeComponent(project) else { return FeatureScan() }
        return scanFeatures(project: project, in: place(project))
    }

    /// `scanFeatures` in a given place (see `scanItems(project:in:)`).
    func scanFeatures(project: String, in place: ProjectPlace) -> FeatureScan {
        var scan = FeatureScan()
        guard PoolPath.isSafeComponent(project) else { return scan }
        if let problem = place.readProblem {
            scan.numberingBlocker = problem
            Self.flag(problem, settingUnreadable: &scan.settingUnreadable, notConnected: &scan.notConnected)
            return scan
        }
        let dir = place.root.appendingPathComponent("features")
        let fileRoot = place.fileRoot
        let memo = PoolFile.FolderMemo()
        func note(_ error: PoolError, _ file: String, blocks: Bool) {
            if case .notLocal(_, let service) = error {
                scan.notLocal.append(file)
                if scan.service == nil { scan.service = service }
            } else {
                scan.unreadable.append(file)
            }
            if blocks, scan.numberingBlocker == nil { scan.numberingBlocker = error }
        }
        let files: [URL]
        do {
            files = try PoolFile.list(dir, root: fileRoot, memo: memo)
        } catch {
            note(error as? PoolError ?? .unreadable(dir.lastPathComponent, error.localizedDescription), dir.lastPathComponent, blocks: true)
            return scan
        }
        let names = Set(files.map(\.lastPathComponent))
        // one feature per id; a sync conflict copy only counts when the `<id>.json` file itself is missing
        var byID: [String: (feature: Feature, canonical: Bool)] = [:]
        for url in files.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            let name = url.lastPathComponent
            if let target = Self.placeholderTarget(name), URL(fileURLWithPath: target).pathExtension == "json" {
                if !names.contains(target) {
                    note(.notLocal(target, PoolFile.suffixService(fileName: name) ?? .other(name: nil)), target, blocks: true)
                }
                continue
            }
            guard url.pathExtension == "json" else { continue }
            let data: Data
            do {
                guard let read = try PoolFile.readIfPresent(url, root: fileRoot, memo: memo) else { continue }
                data = read
            } catch {
                note(error as? PoolError ?? .unreadable(name, error.localizedDescription), name, blocks: true)
                continue
            }
            guard var f = try? Self.decoder.decode(Feature.self, from: data) else {
                let n = Self.looseNumber(in: data)
                note(.unreadable(name, "kein lesbares Feature"), name, blocks: n == nil)
                if let n { scan.looseNumbers.append(n) }
                continue
            }
            guard PoolPath.isSafeComponent(f.id) else { continue }
            f.project = project
            let canonical = name == "\(f.id).json"
            if let have = byID[f.id], have.canonical || !canonical { continue }
            byID[f.id] = (f, canonical)
        }
        scan.features = byID.values.map(\.feature).sorted { ($0.created, $0.id) < ($1.created, $1.id) }
        return scan
    }

    /// Throws (and creates nothing) while a feature file of the project lies only online or can't be read without a
    /// number that could be made out – a new number might be the one it has.
    @discardableResult
    public func createFeature(project: String, title: String, details: String = "") throws -> Feature {
        try writing([project]) {
            let scan = scanFeatures(project: project)
            if let blocker = scan.numberingBlocker { throw blocker }
            let existing = scan.features.compactMap(\.number) + scan.looseNumbers
            let feat = Feature(number: (existing.max() ?? 0) + 1, project: project, title: title, details: details)
            return try saveFeature(feat)
        }
    }

    /// In a shared project over the raw JSON of the file, like `saveItem`. Stamps `updated` (whole seconds, as the
    /// file keeps it) and returns the feature as written.
    @discardableResult
    public func saveFeature(_ feature: Feature) throws -> Feature {
        try refuseIfMoved(writing: "\(feature.id).json")
        try Self.checkName(feature.id)
        try Self.checkName(feature.project)
        return try writing([feature.project]) {
            var stamped = feature
            stamped.updated = Date(timeIntervalSince1970: Date().timeIntervalSince1970.rounded(.down))
            let place = place(feature.project)
            let dir = place.root.appendingPathComponent("features")
            try PoolFile.makeFolder(dir, root: place.fileRoot)
            let url = dir.appendingPathComponent("\(feature.id).json")
            var data = try Self.encoder.encode(stamped)
            if place.isShared {
                data = Self.overlaid(data, onFileAt: url, root: place.fileRoot, known: Feature.codingKeyNames, nested: [:])
            }
            try PoolFile.write(data, to: url, root: place.fileRoot)
            return stamped
        }
    }

    // MARK: - Attachments

    @discardableResult
    public func saveAttachment(data: Data, filename: String, to item: WorkItem) throws -> WorkItem {
        try refuseIfMoved(writing: filename)
        // a new file in the pool: its name must work on every system
        guard PoolPath.isValidNewName(filename) else { throw PoolError.invalidName(filename) }
        try Self.checkName(item.id)
        if let project = item.project, !project.isEmpty { try Self.checkName(project) }
        let project = (item.project ?? "").isEmpty ? nil : item.project
        return try writing([project]) {
            // a shared backlog keeps every file for good: a fixed upper limit (2 MB)
            if place(project).isShared, data.count > SharedBacklog.maxAttachmentBytes {
                throw PoolError.attachmentTooLarge(filename, data.count)
            }
            let fileRoot = place(project).fileRoot
            let dir = try attachmentsDir(for: item)
            try PoolFile.makeFolder(dir, root: fileRoot)
            let url = dir.appendingPathComponent(filename)
            // a big picture on a slow drive is no hang: the attachments' limit
            try PoolFile.write(data, to: url, root: fileRoot, limit: max(PoolFile.writeLimit, PoolFile.attachmentLimit))
            let add: (inout WorkItem) -> Void = { if !$0.attachments.contains(filename) { $0.attachments.append(filename) } }
            if let fresh = try update(id: item.id, project: item.project, add) { return fresh }
            var updated = item
            add(&updated)
            try saveItem(updated)
            return updated
        }
    }

    /// nil when the file name, the item's id or its project can't be one path part, or the project's shared backlog
    /// can't be used here.
    public func attachmentURL(filename: String, of item: WorkItem) -> URL? {
        guard PoolPath.isSafeComponent(filename), PoolPath.isSafeComponent(item.id),
              (item.project ?? "").isEmpty || PoolPath.isSafeComponent(item.project ?? "") else { return nil }
        return (try? attachmentsDir(for: item))?.appendingPathComponent(filename)
    }

    /// The `root:` for `PoolFile` of an item's attachments.
    private func attachmentsFileRoot(of item: WorkItem) -> URL {
        place((item.project ?? "").isEmpty ? nil : item.project).fileRoot
    }

    /// The content of an attachment – never opened while the sync service keeps it only online (`PoolError.notLocal`).
    /// It may take `PoolFile.attachmentLimit` seconds (a big picture on a slow drive is no hang); a limit that runs out
    /// throws `PoolError.timedOut` but doesn't make the rest of the run give up.
    public func readAttachment(filename: String, of item: WorkItem) throws -> Data {
        guard PoolPath.isSafeComponent(filename), PoolPath.isSafeComponent(item.id),
              (item.project ?? "").isEmpty || PoolPath.isSafeComponent(item.project ?? "") else { throw PoolError.invalidName(filename) }
        let url = try attachmentsDir(for: item).appendingPathComponent(filename)
        return try PoolFile.read(url, root: attachmentsFileRoot(of: item), limit: PoolFile.attachmentLimit, stalls: false)
    }

    /// The attachment files of an item in its folder (sorted, no hidden files) – a folder the sync service keeps only
    /// online is not listed (`PoolError.notLocal`).
    public func listAttachments(of item: WorkItem) throws -> [String] {
        guard PoolPath.isSafeComponent(item.id), (item.project ?? "").isEmpty || PoolPath.isSafeComponent(item.project ?? "") else {
            throw PoolError.invalidName(item.id)
        }
        return try PoolFile.list(attachmentsDir(for: item), root: attachmentsFileRoot(of: item)).map(\.lastPathComponent)
            .filter { !$0.hasPrefix(".") }.sorted()
    }

    /// File endings the Mac app opens directly from an item's attachments: images and PDFs. Anything else in the
    /// shared pool (`.command`, `.app`, `.terminal`, `.workflow` …) would run on a click – it is only shown in the
    /// Finder. Only the ending counts (no UniformTypeIdentifiers, so this builds on Linux too), any case.
    public static let viewableAttachmentExtensions: Set<String> = ["png", "jpg", "jpeg", "gif", "heic", "tiff", "webp", "pdf"]

    public static func isViewableAttachment(filename: String) -> Bool {
        let ext = (filename as NSString).pathExtension.lowercased()
        return !ext.isEmpty && viewableAttachmentExtensions.contains(ext)
    }

    /// Throws `PoolError.invalidName` unless `name` is usable as one path part in the pool.
    static func checkName(_ name: String) throws {
        guard PoolPath.isSafeComponent(name) else { throw PoolError.invalidName(name) }
    }

    // MARK: - Backlog Mirror (`.relaybox/backlog.md`)

    /// Writes a read-only Markdown mirror into `<project>/.relaybox/backlog.md` and excludes it
    /// via `.git/info/exclude`, so every AI CLI inside the project folder sees all open items.
    public func syncBacklogFile(project: ProjectEntry, projectsDir: String) {
        let projectDir = project.localPath(projectsDir: projectsDir)
        let fm = FileManager.default
        // only into a git project at a valid place: never create `.relaybox/` in some other folder the pool names
        guard !project.hasUnsafePath,
              fm.fileExists(atPath: URL(fileURLWithPath: projectDir).appendingPathComponent(".git").path) else { return }

        // what couldn't be read is never „not there“ (rule d): a folder that can't be read leaves the mirror as it
        // is; single files that can't be read are named in it
        let itemScan = scanItems(project: project.name)
        let featureScan = scanFeatures(project: project.name)
        guard itemScan.problems[""] == nil, !featureScan.settingUnreadable, !featureScan.notConnected,
              !(featureScan.notLocal + featureScan.unreadable).contains("features") else { return }
        let missingItems = itemScan.notLocal.count + itemScan.unreadable.count
        let missingFeatures = featureScan.notLocal.count + featureScan.unreadable.count

        let rbDir = URL(fileURLWithPath: projectDir).appendingPathComponent(".relaybox")
        try? fm.createDirectory(at: rbDir, withIntermediateDirectories: true)

        let items = itemScan.items.filter { !$0.isDiscarded && $0.stage != .done }
        let features = featureScan.features.filter { !$0.isDiscarded }
        let building = items.filter { $0.stage == .build }.sorted { $0.updated > $1.updated }
        let ideas = items.filter { $0.stage == .ideas }.sorted { ($0.isBug ? 0 : 1, $0.created) < ($1.isBug ? 0 : 1, $1.created) }

        let df = ISO8601DateFormatter()
        var md = """
        <!-- Automatically generated by Relaybox – do not edit manually. -->
        # Backlog · \(project.name)

        Stand: \(df.string(from: Date())) · \(items.count) offen (\(building.count) in Arbeit, \(ideas.count) Ideen)

        """
        // a shared backlog says so in a second line of the head (where it lies, last carried, what waits)
        let place = place(project.name)
        if place.isShared, let setting = knownBacklogSetting(project.name) {
            let copy = copyLookup?(place.root)
            let status = BacklogStatus(isShared: true, branch: setting.branch, lastSync: copy?.lastSync, pending: copy?.pending ?? 0)
            md += status.mirrorLine(known: copy != nil) + "\n"
        }
        md += """
        *Hinweis für KI-Sitzungen: Alle offenen Vorhaben stehen hier. Details: `rb show <V-Nr>`.*

        """
        if let gap = Self.backlogGapLine(items: missingItems, features: missingFeatures) { md += gap + "\n" }

        if !features.isEmpty {
            md += "\n## Features\n\n"
            // where a feature's documentation lies in the project – so AI sessions find what is built already (RF-95);
            // a doku.json that can't be read names no documentation rather than a wrong folder
            let docSettings = try? loadDocSettings(project: project.name)
            let docIndex = docSettings.map {
                DocIndex.read(kind: .feature, projectDir: URL(fileURLWithPath: projectDir, isDirectory: true), settings: $0)
            }
            for f in features {
                let parts = items.filter { $0.featureID == f.id }
                let tags = parts.map(\.tag).joined(separator: ", ")
                var line = "- **\(f.tag) · \(f.title)** (\(parts.count) offen\(tags.isEmpty ? "" : ": \(tags)"))"
                if let docSettings, let path = docIndex?.relativePath(of: f.id, kind: .feature, settings: docSettings) {
                    line += " · Doku: \(path)"
                }
                md += line + "\n"
            }
        }

        if !building.isEmpty {
            md += "\n## Bauen\n\n"
            for item in building { md += formatItemLine(item) }
        }

        md += "\n## Ideen\n\n"
        if ideas.isEmpty {
            md += "_Keine offenen Ideen._\n"
        } else {
            for item in ideas { md += formatItemLine(item) }
        }

        try? PoolFile.writeAtomically(Data(md.utf8), to: rbDir.appendingPathComponent("backlog.md"))

        Self.excludeBacklogMirror(in: projectDir)
    }

    /// The mirror's line about pool files that couldn't be read (only online, unreadable) – nil when there are none.
    static func backlogGapLine(items: Int, features: Int) -> String? {
        var parts: [String] = []
        if items > 0 { parts.append(items == 1 ? "1 Vorhaben" : "\(items) Vorhaben") }
        if features > 0 { parts.append(features == 1 ? "1 Feature" : "\(features) Features") }
        guard !parts.isEmpty else { return nil }
        let one = items + features == 1
        return "*Achtung: \(parts.joined(separator: " und ")) \(one ? "liegt" : "liegen") nur online oder \(one ? "ist" : "sind") "
            + "nicht lesbar und \(one ? "fehlt" : "fehlen") hier – das Backlog ist unvollständig.*\n"
    }

    /// Adds `.relaybox/backlog.md` to the exclude file git reads for this working copy. In a further working copy
    /// (`git worktree`) or a submodule `.git` is a file, and the exclude file lies elsewhere – git names it.
    static func excludeBacklogMirror(in projectDir: String) {
        let fm = FileManager.default
        let entry = GitSync.backlogMirror
        // line ends written under Windows (`\r\n`) are read along; the added line always ends with `\n`
        func listed(_ text: String) -> Bool {
            TextLines.split(text).contains(entry)
        }
        func contains(_ url: URL) -> Bool {
            listed((try? String(contentsOf: url, encoding: .utf8)) ?? "")
        }
        func append(to url: URL) {
            let current = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
            guard !listed(current) else { return }
            let sep = TextLines.endsWithLineEnd(current) ? "" : "\n"
            try? PoolFile.writeAtomically(Data((current + sep + entry + "\n").utf8), to: url)
        }
        let project = URL(fileURLWithPath: projectDir)
        let localExclude = project.appendingPathComponent(".git/info/exclude")
        if contains(localExclude) { return }
        #if !os(iOS)
        // Only ask git inside a project of its own: in a plain folder below some other repository git would name
        // that repository's exclude file.
        if fm.fileExists(atPath: project.appendingPathComponent(".git").path) {
            let r = GitSync.runGit(["rev-parse", "--git-path", "info/exclude"], cwd: projectDir)
            let reported = r.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
            if r.ok, !reported.isEmpty {
                let url = PathRules.isAbsolute(reported) ? URL(fileURLWithPath: reported) : project.appendingPathComponent(reported)
                if (try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)) != nil {
                    append(to: url)
                    return
                }
            }
        }
        #endif
        // no git (or no repository): as before, only where a `.git/info` folder already exists – never create one
        if fm.fileExists(atPath: localExclude.deletingLastPathComponent().path) { append(to: localExclude) }
    }

    private func formatItemLine(_ item: WorkItem) -> String {
        let bugTag = item.isBug ? " [BUG]" : ""
        let rev: String = {
            switch item.reviewBadge {
            case .passed(let r, _, _): " [geprüft ✓ \(r)]"
            case .rejected(let r, _, _): " [zurückgegeben ✗ \(r)]"
            case .unreviewed: " [ungeprüft]"
            case .none: ""
            }
        }()
        var out = "- **\(item.tag)**\(bugTag)\(rev) \(item.title)\n"
        if !item.details.isEmpty {
            let one = item.details.replacingOccurrences(of: "\n", with: " ").prefix(220)
            out += "  \(one)\(item.details.count > 220 ? "…" : "")\n"
        }
        if !item.criteria.isEmpty {
            out += "  Kriterien: " + item.criteria.map { ($0.checked ? "[x] " : "[ ] ") + $0.text }.joined(separator: " · ") + "\n"
        }
        return out
    }
}

// MARK: - Moving a project's backlog between the pool and a shared backlog (RF-22)

/// Everything of one project that lies privately in the pool (`<Pool>/projects/<Projekt>/`): the items and features
/// with the raw bytes of their files (keys this version doesn't know stay when they move) and the attachments.
public struct PrivateBacklog: Sendable {
    public var items: [WorkItem] = []
    public var features: [Feature] = []
    public var attachments: [BacklogAttachment] = []
    /// The raw content of each item's file, by id (the merged item's encoding when conflict copies were merged).
    var itemData: [String: Data] = [:]
    var featureData: [String: Data] = [:]

    public var isEmpty: Bool { items.isEmpty && features.isEmpty }
}

extension TaskPool {
    /// Reads everything of `project` in its pool folder, whatever the setting says. Throws the first file that lies
    /// only online or can't be read: moving a backlog must never leave an item behind unnoticed (rule d).
    public func readPrivateBacklog(project: String) throws -> PrivateBacklog {
        try Self.checkName(project)
        let place = pooledPlace(project)
        let scan = scanItems(project: project, in: place)
        if let problem = scan.problems.sorted(by: { $0.key < $1.key }).first?.value { throw problem }
        let features = scanFeatures(project: project, in: place)
        if let blocker = features.numberingBlocker { throw blocker }
        if let first = features.unreadable.first { throw PoolError.unreadable(first, "kein lesbares Feature") }
        var out = PrivateBacklog(items: scan.items, features: features.features)
        for item in scan.items {
            let url = place.root.appendingPathComponent("tasks/\(item.id).json")
            // the file as it is (unknown keys stay); merged conflict copies: the merged item
            if let raw = try PoolFile.readIfPresent(url, root: rootURL), let read = Self.decodeItem(raw, fileDate: nil),
               read == item {
                out.itemData[item.id] = raw
            } else {
                out.itemData[item.id] = try Self.encoder.encode(item)
            }
            let folder = place.root.appendingPathComponent("attachments/\(item.id)")
            for file in try PoolFile.list(folder, root: rootURL).sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
                let name = file.lastPathComponent
                guard !name.hasPrefix("."), PoolPath.isSafeComponent(name) else { continue }
                let data = try PoolFile.read(file, root: rootURL, limit: PoolFile.attachmentLimit, stalls: false)
                out.attachments.append(BacklogAttachment(itemID: item.id, filename: name, data: data))
            }
        }
        for feature in features.features {
            let url = place.root.appendingPathComponent("features/\(feature.id).json")
            out.featureData[feature.id] = try PoolFile.readIfPresent(url, root: rootURL) ?? Self.encoder.encode(feature)
        }
        return out
    }

    /// How many items lie in the pool folder of `project` (also while its backlog is shared: left there by an older
    /// Relaybox on another machine). Files that can't be read count as well.
    public func privateItemCount(project: String) -> Int {
        guard PoolPath.isSafeComponent(project) else { return 0 }
        let scan = scanItems(project: project, in: pooledPlace(project))
        return scan.items.count + scan.unreadable.count + scan.notLocal.filter { $0 != "tasks" }.count
    }

    /// The backup folder of a project's pool files after its backlog moved into the repository:
    /// `projects/<Projekt>/privat-<JJJJ-MM-TT>` (`-2`, `-3` … when it exists). `scanItems` never reads it.
    public static func privateBackupName(date: Date) -> String {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "yyyy-MM-dd"
        return "privat-\(df.string(from: date))"
    }

    /// Moves `tasks`, `features` and `attachments` of `project`'s pool folder into its backup folder
    /// (`privateBackupName`) – nothing is deleted. Returns the folder, nil when there was nothing to move.
    @discardableResult
    public func moveToPrivateBackup(project: String, date: Date = Date()) throws -> URL? {
        try Self.checkName(project)
        let root = pooledPlace(project).root
        let parts = try ["tasks", "features", "attachments"].filter {
            try PoolFile.exists(root.appendingPathComponent($0), root: rootURL)
        }
        guard !parts.isEmpty else { return nil }
        let base = Self.privateBackupName(date: date)
        var backup = root.appendingPathComponent(base)
        var n = 2
        while try PoolFile.exists(backup, root: rootURL) {
            backup = root.appendingPathComponent("\(base)-\(n)")
            n += 1
        }
        try PoolFile.makeFolder(backup, root: rootURL)
        for part in parts {
            try PoolFile.move(root.appendingPathComponent(part), to: backup.appendingPathComponent(part), root: rootURL)
        }
        return backup
    }

    /// Copies the items, features and attachments of a shared backlog's copy (`copy`, outside the pool) into the pool
    /// folder of `project` as they are (unknown keys stay). A file of the same name there is replaced; on a failure
    /// the files written so far are removed again and the error is thrown. Returns the number of items copied.
    @discardableResult
    public func copyIntoPool(project: String, from copy: URL) throws -> Int {
        try Self.checkName(project)
        let root = pooledPlace(project).root
        let fm = FileManager.default
        var files: [String] = []
        for folder in ["tasks", "features"] {
            let names = (try? fm.contentsOfDirectory(atPath: copy.appendingPathComponent(folder).path)) ?? []
            files += names.filter { $0.hasSuffix(".json") && !$0.contains(".konflikt-") && PoolPath.isSafeComponent($0) }
                .sorted().map { "\(folder)/\($0)" }
        }
        let attachments = copy.appendingPathComponent("attachments")
        for id in ((try? fm.contentsOfDirectory(atPath: attachments.path)) ?? []).sorted() where PoolPath.isSafeComponent(id) {
            let names = (try? fm.contentsOfDirectory(atPath: attachments.appendingPathComponent(id).path)) ?? []
            files += names.filter { !$0.hasPrefix(".") && PoolPath.isSafeComponent($0) }.sorted().map { "attachments/\(id)/\($0)" }
        }
        var written: [URL] = []
        do {
            for file in files {
                let data = try Data(contentsOf: copy.appendingPathComponent(file))
                let target = root.appendingPathComponent(file)
                try PoolFile.makeFolder(target.deletingLastPathComponent(), root: rootURL)
                let existed = try PoolFile.exists(target, root: rootURL)
                try PoolFile.write(data, to: target, root: rootURL)
                if !existed { written.append(target) }
            }
        } catch {
            for url in written.reversed() { _ = try? PoolFile.remove(url, root: rootURL) }
            throw error
        }
        return files.filter { $0.hasPrefix("tasks/") }.count
    }
}
