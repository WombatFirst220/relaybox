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

    public init(poolPath: String, machineName: String = RelayboxConfig.defaultMachineName()) {
        self.rootURL = URL(fileURLWithPath: RelayboxConfig.expandTilde(poolPath))
        self.machineName = machineName
    }

    private var projectsConfURL: URL { rootURL.appendingPathComponent("projects.conf") }
    private var organizeURL: URL { rootURL.appendingPathComponent("organize.json") }
    private var inboxDir: URL { rootURL.appendingPathComponent("inbox") }

    private func projectTasksDir(_ project: String) -> URL {
        rootURL.appendingPathComponent("projects/\(project)/tasks")
    }

    private func projectFeaturesDir(_ project: String) -> URL {
        rootURL.appendingPathComponent("projects/\(project)/features")
    }

    private func attachmentsDir(for item: WorkItem) -> URL {
        if let project = item.project, !project.isEmpty {
            return rootURL.appendingPathComponent("projects/\(project)/attachments/\(item.id)")
        }
        return rootURL.appendingPathComponent("inbox/attachments/\(item.id)")
    }

    private static var encoder: JSONEncoder {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        e.dateEncodingStrategy = .iso8601
        return e
    }

    private static var decoder: JSONDecoder {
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
        if FileManager.default.fileExists(atPath: projectsConfURL.path) {
            list = Self.parseProjectsConf(try Self.readText(projectsConfURL))
        }
        for entry in readableProjectsConflictCopies().flatMap(\.entries) where !list.contains(where: { $0.name == entry.name }) {
            list.append(entry)
        }
        return list
    }

    /// The sync service's conflict copies of `projects.conf` in the pool folder (sorted by name, no hidden files).
    private func projectsConflictCopies() -> [URL] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: rootURL.path)) ?? []
        return names
            .filter { $0.hasPrefix("projects") && !$0.hasPrefix(".") && $0 != "projects.conf" && URL(fileURLWithPath: $0).pathExtension == "conf" }
            .sorted()
            .map { rootURL.appendingPathComponent($0) }
            .filter { url in
                var isDir: ObjCBool = false
                return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) && !isDir.boolValue
            }
    }

    /// The conflict copies that can be read right now, with their entries.
    private func readableProjectsConflictCopies() -> [(url: URL, entries: [ProjectEntry])] {
        projectsConflictCopies().compactMap { url in
            (try? Self.readText(url)).map { (url, Self.parseProjectsConf($0)) }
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
        if FileManager.default.fileExists(atPath: projectsConfURL.path) {
            inMain = Self.parseProjectsConf(try Self.readText(projectsConfURL))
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
        } catch {
            return error.localizedDescription
        }
    }

    /// Reads a pool file as UTF-8 text; failures carry an everyday reason.
    static func readText(_ url: URL) throws -> String {
        let fm = FileManager.default
        let name = url.lastPathComponent
        guard fm.isReadableFile(atPath: url.path) else { throw PoolError.unreadable(name, "keine Leserechte") }
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            throw PoolError.unreadable(name, error.localizedDescription)
        }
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
        for line in raw.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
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
        /// Reading a pool file took longer than allowed (name) – it counts as there, but not readable.
        case timedOut(String)
        public var errorDescription: String? {
            switch self {
            case .notLocal(let file, _):
                "„\(file)“ liegt nur online beim Sync-Dienst und ist noch nicht auf diesem Rechner – es wurde nichts geändert."
            case .timedOut(let file):
                "„\(file)“ ließ sich nicht rechtzeitig lesen."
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
    }

    /// Writes `projects.conf` and then removes the sync service's readable conflict copies of it – so `projects` must
    /// be based on `readProjects()`, which merged them.
    /// A pool that moved away (`UMGEZOGEN.json`) is only read any more: every write starts with this.
    func refuseIfMoved() throws {
        if let marker = PoolMigration.movedMarker(in: rootURL.path) { throw PoolError.moved(folder: marker.folder) }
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
        try refuseIfMoved()
        // Older tools read `name folder remote` – our layout would scramble every entry for them.
        if LegacyPoolImport.isLegacyPool(rootURL.path) { throw PoolError.legacyPool(rootURL.path) }
        try FileManager.default.createDirectory(at: rootURL, withIntermediateDirectories: true)
        var lines = ["# Relaybox projects: <Name> <Git-Remote> [Local-Path]"]
        for p in projects {
            var parts = [p.name, p.remote.isEmpty ? "-" : p.remote]
            if let rel = p.relativePath, !rel.isEmpty { parts.append(rel) }
            lines.append(parts.joined(separator: "\t"))
        }
        try (lines.joined(separator: "\n") + "\n").write(to: projectsConfURL, atomically: true, encoding: .utf8)
        // what the readable conflict copies held is in `projects` (it is based on `readProjects()`); unreadable ones stay
        for copy in readableProjectsConflictCopies() {
            try? FileManager.default.removeItem(at: copy.url)
        }
    }

    public func addProject(_ entry: ProjectEntry) throws {
        try Self.checkName(entry.name)
        var list = try readProjects()
        if let idx = list.firstIndex(where: { $0.name == entry.name }) {
            list[idx] = entry
        } else {
            list.append(entry)
        }
        try saveProjects(list)
    }

    /// Removes the project entry with exactly this name (and its place in the categories).
    /// Returns false and writes nothing when no entry has this name.
    @discardableResult
    public func removeProject(named name: String) throws -> Bool {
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
        return true
    }

    // MARK: - Organization (`organize.json`)

    public func loadOrganization() -> Organization {
        guard let data = try? Data(contentsOf: organizeURL),
              let org = try? Self.decoder.decode(Organization.self, from: data) else {
            return Organization()
        }
        return org
    }

    /// The raw content of `organize.json`: `[:]` when the file doesn't exist; throws `PoolError.unreadable` when it
    /// exists but isn't a readable JSON object (cut off, not yet downloaded, no rights) – it must not be written then.
    func readOrganizationRaw() throws -> [String: Any] {
        guard FileManager.default.fileExists(atPath: organizeURL.path) else { return [:] }
        let data: Data
        do {
            data = try Data(contentsOf: organizeURL)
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
        try refuseIfMoved()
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
    /// file exists but can't be read.
    public func updateOrganization(_ change: (inout Organization) throws -> Void) throws {
        try refuseIfMoved()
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

    private static func decodeOrganization(_ raw: [String: Any]) -> Organization {
        guard let data = try? JSONSerialization.data(withJSONObject: raw),
              let org = try? decoder.decode(Organization.self, from: data) else { return Organization() }
        return org
    }

    private func writeOrganizationRaw(_ raw: [String: Any]) throws {
        try FileManager.default.createDirectory(at: rootURL, withIntermediateDirectories: true)
        let data = try JSONSerialization.data(withJSONObject: raw, options: [.prettyPrinted, .sortedKeys])
        try data.write(to: organizeURL, options: .atomic)
    }

    // MARK: - WorkItems

    /// What a project's (or the inbox's) item folder holds: the readable items (conflict copies merged), the files
    /// that can't be read as an item even leniently (cut off, not yet downloaded, no rights), and the numbers that
    /// can still be made out in those – so a new item never takes a number an unreadable one already has.
    public struct ItemScan: Sendable {
        public var items: [WorkItem]
        public var unreadable: [String]
        public var looseNumbers: [Int]
    }

    /// Every item has the project of the folder it was loaded from (`nil` in the inbox), whatever its file says, and
    /// only attachment names that are one path part; a file whose id can't be a file name is left out.
    public func scanItems(project: String?) -> ItemScan {
        if let project, !PoolPath.isSafeComponent(project) { return ItemScan(items: [], unreadable: [], looseNumbers: []) }
        let dir = project.map(projectTasksDir) ?? inboxDir
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey]) else {
            return ItemScan(items: [], unreadable: [], looseNumbers: [])
        }
        var byID: [String: [WorkItem]] = [:]
        var unreadable: [String] = []
        var loose: [Int] = []
        for url in files.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) where url.pathExtension == "json" {
            guard let data = try? Data(contentsOf: url) else {
                unreadable.append(url.lastPathComponent)
                continue
            }
            let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            if var item = Self.decodeItem(data, fileDate: modified) {
                guard PoolPath.isSafeComponent(item.id) else { continue }
                item.project = project
                item.attachments = item.attachments.filter(PoolPath.isSafeComponent)
                byID[item.id, default: []].append(item)
            } else {
                unreadable.append(url.lastPathComponent)
                if let n = Self.looseNumber(in: data) { loose.append(n) }
            }
        }
        let items = byID.values.map(Self.mergeAll).sorted { ($0.created, $0.id) < ($1.created, $1.id) }
        return ItemScan(items: items, unreadable: unreadable, looseNumbers: loose)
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
    /// after `<id>.json` was written from a merged, freshly loaded state.
    private func removeConflictCopies(of id: String, in dir: URL) {
        guard let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else { return }
        for url in files where url.pathExtension == "json" && url.lastPathComponent != "\(id).json" && url.lastPathComponent.hasPrefix(id) {
            // ids may be prefixes of other ids (older pools): delete only files that really hold this item
            if let data = try? Data(contentsOf: url), let other = try? Self.decoder.decode(WorkItem.self, from: data), other.id == id {
                try? FileManager.default.removeItem(at: url)
            }
        }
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
        let scan = scanItems(project: project)
        return ((scan.items.compactMap(\.number) + scan.looseNumbers).max() ?? 0) + 1
    }

    /// Two machines that create an item before the sync folder caught up both pick the same number. The oldest
    /// item keeps it; every younger one gets the next free number and a note saying so. Deterministic (by creation
    /// date, then id), so machines doing this independently agree. Returns the renamed tags (old → new).
    @discardableResult
    public func renumberDuplicates(project: String?) -> [(from: String, to: String)] {
        let items = loadItems(project: project)  // oldest first
        var next = nextNumber(in: project)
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
        renumberDuplicates(project: project)  // collisions synced in from other machines: fix before counting on
        let item = WorkItem(
            number: nextNumber(in: project),
            project: project,
            // no control characters in the pool (and in `.relaybox/backlog.md`): they would reach terminals unfiltered
            title: TerminalText.line(title).trimmingCharacters(in: .whitespacesAndNewlines),
            details: TerminalText.block(details).trimmingCharacters(in: .whitespacesAndNewlines),
            stage: stage,
            isBug: isBug,
            featureID: featureID,
            criteria: criteria
        )
        try saveItem(item)
        return item
    }

    /// `keepUpdated`: keep the item's own `updated` date (imports) instead of stamping now.
    public func saveItem(_ item: WorkItem, keepUpdated: Bool = false) throws {
        try refuseIfMoved()
        try Self.checkName(item.id)
        if let project = item.project { try Self.checkName(project) }
        var copy = item
        if !keepUpdated { copy.updated = Date() }
        let dir = copy.project.map(projectTasksDir) ?? inboxDir
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("\(copy.id).json")
        let data = try Self.encoder.encode(copy)
        try data.write(to: url, options: .atomic)
        removeConflictCopies(of: copy.id, in: dir)
    }

    /// Reads one item fresh from disk (nil if it doesn't exist).
    public func loadItem(id: String, project: String?) -> WorkItem? {
        loadItems(project: project).first { $0.id == id }
    }

    /// Read-modify-write: re-reads the item right before writing and applies only `change`, so whatever other
    /// writers (the Mac app, `rb` on another machine, the AI itself) did to the item in the meantime is kept.
    /// Use this instead of saving an older snapshot. Returns nil when the item no longer exists.
    @discardableResult
    public func update(id: String, project: String?, _ change: (inout WorkItem) throws -> Void) throws -> WorkItem? {
        guard var item = loadItem(id: id, project: project) else { return nil }
        try change(&item)
        try saveItem(item)
        return item
    }

    public enum ItemLookup: Equatable, Sendable {
        case found(WorkItem)
        case notFound
        /// Several items fit (the same V-number in several projects, or a number given twice): never guess.
        case ambiguous([WorkItem])
    }

    /// Moves an item into another project (or back to the inbox, `nil`). Numbers count per project, so it gets the
    /// next free number there; attachments move along, a feature link (per project) is dropped. Returns the moved
    /// item, or nil when it doesn't exist or already is there.
    @discardableResult
    public func moveItem(id: String, from source: String?, to target: String?) throws -> WorkItem? {
        try refuseIfMoved()
        if let target { try Self.checkName(target) }
        guard source != target, var item = loadItem(id: id, project: source) else { return nil }
        let fm = FileManager.default
        let oldAttachments = attachmentsDir(for: item)
        item.project = target
        item.number = nextNumber(in: target)
        item.featureID = nil
        let newAttachments = attachmentsDir(for: item)
        if fm.fileExists(atPath: oldAttachments.path), !fm.fileExists(atPath: newAttachments.path) {
            try fm.createDirectory(at: newAttachments.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fm.moveItem(at: oldAttachments, to: newAttachments)
        }
        try saveItem(item)
        let oldDir = source.map(projectTasksDir) ?? inboxDir
        try? fm.removeItem(at: oldDir.appendingPathComponent("\(id).json"))
        removeConflictCopies(of: id, in: oldDir)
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

    /// Like items: a feature has the project of its folder, one whose id can't be a file name is left out.
    public func loadFeatures(project: String) -> [Feature] {
        guard PoolPath.isSafeComponent(project) else { return [] }
        let dir = projectFeaturesDir(project)
        guard let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else {
            return []
        }
        // one feature per id; a sync conflict copy only counts when the `<id>.json` file itself is missing
        var byID: [String: (feature: Feature, canonical: Bool)] = [:]
        for url in files where url.pathExtension == "json" {
            guard let data = try? Data(contentsOf: url), var f = try? Self.decoder.decode(Feature.self, from: data),
                  PoolPath.isSafeComponent(f.id) else { continue }
            f.project = project
            let canonical = url.lastPathComponent == "\(f.id).json"
            if let have = byID[f.id], have.canonical || !canonical { continue }
            byID[f.id] = (f, canonical)
        }
        return byID.values.map(\.feature).sorted { ($0.created, $0.id) < ($1.created, $1.id) }
    }

    @discardableResult
    public func createFeature(project: String, title: String, details: String = "") throws -> Feature {
        let existing = loadFeatures(project: project).compactMap(\.number)
        let feat = Feature(number: (existing.max() ?? 0) + 1, project: project, title: title, details: details)
        try saveFeature(feat)
        return feat
    }

    public func saveFeature(_ feature: Feature) throws {
        try refuseIfMoved()
        try Self.checkName(feature.id)
        try Self.checkName(feature.project)
        let dir = projectFeaturesDir(feature.project)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let data = try Self.encoder.encode(feature)
        try data.write(to: dir.appendingPathComponent("\(feature.id).json"), options: .atomic)
    }

    // MARK: - Attachments

    @discardableResult
    public func saveAttachment(data: Data, filename: String, to item: WorkItem) throws -> WorkItem {
        try refuseIfMoved()
        try Self.checkName(filename)
        try Self.checkName(item.id)
        if let project = item.project, !project.isEmpty { try Self.checkName(project) }
        let dir = attachmentsDir(for: item)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent(filename)
        try data.write(to: url, options: .atomic)
        let add: (inout WorkItem) -> Void = { if !$0.attachments.contains(filename) { $0.attachments.append(filename) } }
        if let fresh = try update(id: item.id, project: item.project, add) { return fresh }
        var updated = item
        add(&updated)
        try saveItem(updated)
        return updated
    }

    /// nil when the file name, the item's id or its project can't be one path part.
    public func attachmentURL(filename: String, of item: WorkItem) -> URL? {
        guard PoolPath.isSafeComponent(filename), PoolPath.isSafeComponent(item.id),
              (item.project ?? "").isEmpty || PoolPath.isSafeComponent(item.project ?? "") else { return nil }
        return attachmentsDir(for: item).appendingPathComponent(filename)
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

        let rbDir = URL(fileURLWithPath: projectDir).appendingPathComponent(".relaybox")
        try? fm.createDirectory(at: rbDir, withIntermediateDirectories: true)

        let items = loadItems(project: project.name).filter { !$0.isDiscarded && $0.stage != .done }
        let features = loadFeatures(project: project.name).filter { !$0.isDiscarded }
        let building = items.filter { $0.stage == .build }.sorted { $0.updated > $1.updated }
        let ideas = items.filter { $0.stage == .ideas }.sorted { ($0.isBug ? 0 : 1, $0.created) < ($1.isBug ? 0 : 1, $1.created) }

        let df = ISO8601DateFormatter()
        var md = """
        <!-- Automatically generated by Relaybox – do not edit manually. -->
        # Backlog · \(project.name)

        Stand: \(df.string(from: Date())) · \(items.count) offen (\(building.count) in Arbeit, \(ideas.count) Ideen)
        *Hinweis für KI-Sitzungen: Alle offenen Vorhaben stehen hier. Details: `rb show <V-Nr>`.*

        """

        if !features.isEmpty {
            md += "\n## Features\n\n"
            for f in features {
                let parts = items.filter { $0.featureID == f.id }
                let tags = parts.map(\.tag).joined(separator: ", ")
                md += "- **\(f.tag) · \(f.title)** (\(parts.count) offen\(tags.isEmpty ? "" : ": \(tags)"))\n"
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

        try? md.write(to: rbDir.appendingPathComponent("backlog.md"), atomically: true, encoding: .utf8)

        Self.excludeBacklogMirror(in: projectDir)
    }

    /// Adds `.relaybox/backlog.md` to the exclude file git reads for this working copy. In a further working copy
    /// (`git worktree`) or a submodule `.git` is a file, and the exclude file lies elsewhere – git names it.
    static func excludeBacklogMirror(in projectDir: String) {
        let fm = FileManager.default
        let entry = GitSync.backlogMirror
        func contains(_ url: URL) -> Bool {
            let current = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
            return current.components(separatedBy: .newlines).contains(entry)
        }
        func append(to url: URL) {
            let current = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
            guard !current.components(separatedBy: .newlines).contains(entry) else { return }
            let sep = current.isEmpty || current.hasSuffix("\n") ? "" : "\n"
            try? (current + sep + entry + "\n").write(to: url, atomically: true, encoding: .utf8)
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
                let url = reported.hasPrefix("/") ? URL(fileURLWithPath: reported) : project.appendingPathComponent(reported)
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
            case .passed(let r, _): " [geprüft ✓ \(r)]"
            case .rejected(let r, _): " [zurückgegeben ✗ \(r)]"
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
