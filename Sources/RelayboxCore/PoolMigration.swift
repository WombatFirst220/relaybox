import Foundation

/// Cross-platform detection & lossless migration of the shared Relaybox pool folder
/// across any sync service (kDrive, Nextcloud, Syncthing, Dropbox, Google Drive, iCloud Drive).
public enum PoolMigration {
    public struct DetectedFolder: Identifiable, Hashable, Sendable {
        public var id: String { path }
        public let service: String
        public let path: String

        public init(service: String, path: String) {
            self.service = service
            self.path = path
        }
    }

    public struct MoveReport: Equatable, Sendable {
        public let from: String
        public let to: String
        public let copiedFiles: Int
        /// The old folder got its `UMGEZOGEN.json` (other machines that still use it are told).
        public var markerWritten: Bool = false
    }

    // MARK: - Marker in a pool that moved away (`UMGEZOGEN.json`)

    /// Left in the old folder by `movePool`: other machines still connected to it learn that it moved and stop
    /// writing there. Only the last folder name of the target – an absolute path differs per machine.
    public struct MovedMarker: Codable, Equatable, Sendable {
        public var at: Date
        public var machine: String
        public var folder: String

        public init(at: Date = Date(), machine: String, folder: String) {
            self.at = at
            self.machine = machine
            self.folder = folder
        }

        /// The day of the move as TT.MM.JJJJ.
        public var dateText: String {
            let f = DateFormatter()
            f.locale = Locale(identifier: "de_DE")
            f.dateFormat = "dd.MM.yyyy"
            return f.string(from: at)
        }

        /// What the app shows in place of the band for an older-format pool.
        public var appNotice: String {
            "Dieser Pool ist am \(dateText) auf \(machine) umgezogen (neuer Ordner: „\(folder)“)."
        }

        /// What `rb status` and the head of the cockpit show (`<Pfad>` is literally that – the path differs per machine).
        public var terminalNotice: String {
            appNotice + " Bitte hier den neuen Ordner verbinden: rb pool setzen <Pfad>"
        }

        /// The question before a marked folder is used again (`rb pool setzen`, the app's confirmation).
        public var reuseQuestion: String {
            "Dieser Ordner wurde am \(dateText) als umgezogen markiert. Trotzdem wieder benutzen?"
        }
    }

    public static let movedMarkerFileName = "UMGEZOGEN.json"

    private static var markerEncoder: JSONEncoder {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        e.dateEncodingStrategy = .iso8601
        return e
    }

    /// The marker of a pool that moved away, or nil (none, or not readable as one) – for showing it.
    public static func movedMarker(in poolPath: String) -> MovedMarker? {
        (try? readMovedMarker(in: poolPath)) ?? nil
    }

    /// The marker of a pool that moved away: nil when there is none (or its content isn't a marker). Throws when it is
    /// there but can't be read – kept only online by the sync service (also `UMGEZOGEN.json.nextcloud` alone), not
    /// yet loaded (empty or only zero bytes), no rights: it may say „moved“, so nothing must be written then.
    static func readMovedMarker(in poolPath: String) throws -> MovedMarker? {
        let root = URL(fileURLWithPath: RelayboxConfig.expandTilde(poolPath))
        let url = root.appendingPathComponent(movedMarkerFileName)
        guard let data = try PoolFile.readIfPresent(url, root: root) else { return nil }
        guard !data.isEmpty else { throw TaskPool.PoolError.unreadable(movedMarkerFileName, PoolFile.notFullyLoadedReason) }
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return try? d.decode(MovedMarker.self, from: data)
    }

    public static func writeMovedMarker(_ marker: MovedMarker, in poolPath: String) throws {
        let root = URL(fileURLWithPath: RelayboxConfig.expandTilde(poolPath))
        try PoolFile.write(markerEncoder.encode(marker), to: root.appendingPathComponent(movedMarkerFileName), root: root)
    }

    /// Uses a marked folder again: the marker goes (never while it lies only online – `PoolError.notLocal`).
    public static func clearMovedMarker(in poolPath: String) throws {
        let root = URL(fileURLWithPath: RelayboxConfig.expandTilde(poolPath))
        try PoolFile.remove(root.appendingPathComponent(movedMarkerFileName), root: root)
    }

    public enum MigrationError: LocalizedError, Sendable {
        case sameLocation
        case sourceMissing(String)
        case targetNotEmpty(String)
        case targetInsideSource
        case verificationFailed(file: String)
        case copyFailed(file: String, reason: String)
        /// Files of the old pool lie only online (how many, the most frequent service) – nothing was copied.
        case notAllLocal(count: Int, service: OnDemandService)

        public var errorDescription: String? {
            switch self {
            case .notAllLocal(let count, let service):
                PoolPresenceNotice.moveRefused(count: count, service: service)
            case .sameLocation:
                "Ziel- und Quellordner sind identisch."
            case .sourceMissing(let p):
                "Der bisherige Pool-Ordner existiert nicht: \(p)"
            case .targetNotEmpty(let p):
                "Im Zielordner liegen bereits Dateien: \(p). Bitte einen leeren oder neuen Ordner wählen."
            case .targetInsideSource:
                "Der Zielordner darf nicht innerhalb des bisherigen Pools liegen."
            case .verificationFailed(let file):
                "Prüfung fehlgeschlagen: \(file) ist im Ziel nicht vollständig angekommen. Der alte Pool bleibt unverändert, das Ziel wurde wieder geleert."
            case .copyFailed(let file, let reason):
                "Kopieren fehlgeschlagen: \(file) (\(reason)). Der alte Pool bleibt unverändert, das Ziel wurde wieder geleert."
            }
        }
    }

    /// Tests only: runs on the helper thread before the folders are looked at.
    nonisolated(unsafe) static var beforeDetectHook: (@Sendable () -> Void)?

    /// Common sync folders on macOS, Linux and Windows – only **suggestions** for choosing a pool folder, found from
    /// folder names (below `home`: `kDrive`, `Nextcloud`, `Sync`, `Dropbox`, `OneDrive…`, `iCloudDrive` – the iCloud
    /// folder under Windows; `~/Library/CloudStorage/…`; the iCloud Drive folder of macOS) and from the environment
    /// variables `OneDrive` and `OneDriveCommercial`, which OneDrive sets under Windows; never the service of a message
    /// (that comes only from what can be observed: `PoolFile.location`). Looked for on a thread of its own with
    /// `PoolFile.locationLimit` (a dead drive below `~` must not hang the caller): no answer in time → an empty list.
    public static func detectSyncFolders(home: String = RelayboxPaths.home,
                                         environment: [String: String] = ProcessInfo.processInfo.environment,
                                         style: PathStyle = .current,
                                         limit: TimeInterval = PoolFile.locationLimit) -> [DetectedFolder] {
        PoolFile.withinLimit(limit) {
            beforeDetectHook?()
            return lookForSyncFolders(home: home, environment: environment, style: style)
        } ?? []
    }

    private static func lookForSyncFolders(home: String, environment: [String: String], style: PathStyle) -> [DetectedFolder] {
        let fm = FileManager.default
        var found: [DetectedFolder] = []
        var seen = Set<String>()

        // a link such as `~/OneDrive` → `~/Library/CloudStorage/OneDrive-…` is the same folder: listed once (under
        // Windows also when only upper and lower case or `\`/`/` differ – `%OneDrive%` is usually `~\OneDrive`)
        func add(_ service: String, _ path: String) {
            var isDir: ObjCBool = false
            let key = folderKey(PathRules.resolvingSymlinks(URL(fileURLWithPath: path)).path, style: style)
            if fm.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue, seen.insert(key).inserted {
                found.append(DetectedFolder(service: service, path: path))
            }
        }

        if let entries = try? fm.contentsOfDirectory(atPath: home) {
            for entry in entries.sorted() {
                let low = entry.lowercased()
                let full = URL(fileURLWithPath: home).appendingPathComponent(entry).path
                if low == "kdrive" || low.hasPrefix("kdrive ") { add("kDrive", full) }
                else if low == "nextcloud" || low.hasPrefix("nextcloud ") { add("Nextcloud", full) }
                else if low == "syncthing" || low == "sync" { add("Syncthing", full) }
                else if low == "dropbox" { add("Dropbox", full) }
                else if low == "onedrive" || low.hasPrefix("onedrive") { add("OneDrive", full) }
                else if low == "iclouddrive" { add("iCloud Drive", full) }
            }
        }

        // OneDrive under Windows names its folders itself (personal and work or school account)
        for name in ["OneDrive", "OneDriveCommercial"] {
            if let raw = RelayboxPaths.value(name, in: environment, style: style), PathRules.isAbsolute(raw, style: style) {
                add("OneDrive", raw)
            }
        }

        let cloudStorage = URL(fileURLWithPath: home).appendingPathComponent("Library/CloudStorage").path
        if let entries = try? fm.contentsOfDirectory(atPath: cloudStorage) {
            for entry in entries.sorted() {
                let full = URL(fileURLWithPath: cloudStorage).appendingPathComponent(entry).path
                if entry.hasPrefix("kDrive") { add("kDrive", full) }
                else if entry.hasPrefix("GoogleDrive") { add("Google Drive", full) }
                else if entry.hasPrefix("OneDrive") { add("OneDrive", full) }
                else if entry.hasPrefix("Dropbox") { add("Dropbox", full) }
                else if entry.hasPrefix("Nextcloud") { add("Nextcloud", full) }
                else if entry.hasPrefix("Box") { add("Box", full) }
            }
        }

        let icloud = URL(fileURLWithPath: home).appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs").path
        add("iCloud Drive", icloud)
        return found
    }

    /// What makes two suggested folders the same: the path with links resolved – under Windows its parts without
    /// regard to upper and lower case (`C:\Users\Anna\OneDrive` is `c:/users/anna/onedrive`).
    static func folderKey(_ resolved: String, style: PathStyle) -> String {
        guard style == .windows else { return resolved }
        return PathRules.components(resolved, style: .windows).joined(separator: "/").lowercased()
    }

    /// The name of a detected folder on its button: the service – or, when `all` holds more than one folder of that
    /// service, the service with the folder's name („OneDrive (OneDrive-Firma)“).
    public static func displayName(of folder: DetectedFolder, among all: [DetectedFolder]) -> String {
        let sameService = all.filter { $0.service == folder.service }.count
        guard sameService > 1 else { return folder.service }
        return "\(folder.service) (\(URL(fileURLWithPath: folder.path).lastPathComponent))"
    }

    /// The pool path to show in setup hints (`rb pool setzen <…>`): `Relaybox-Pool` in the first detected sync folder,
    /// written with `~` when it lies in `home` and in double quotes when it contains a space (rb expands the `~` itself).
    /// Without a detected folder a placeholder that can't be copied by mistake. Windows (`style: .windows`): written with
    /// `\` and always in double quotes (`"~\kDrive\Relaybox-Pool"`), the same in PowerShell and the command prompt.
    public static func examplePoolPath(detected: [DetectedFolder], home: String = RelayboxPaths.home,
                                       style: PathStyle = .current) -> String {
        guard let first = detected.first else {
            return style == .windows ? "<dein Sync-Ordner>\\Relaybox-Pool" : "<dein Sync-Ordner>/Relaybox-Pool"
        }
        // under Windows in the form Windows writes: Foundation may give `C:/Users/a/kDrive` or `/C:/Users/a/kDrive`
        let folder = style == .windows ? PathRules.windowsNativePath(first.path) : first.path
        var path = PathRules.join(folder, "Relaybox-Pool", style: style)
        path = RelayboxPaths.tildePath(path, home: home, style: style)
        return style == .windows || path.contains(" ") ? "\"\(path)\"" : path
    }

    /// Said before the placeholder of `examplePoolPath` when no sync folder was detected.
    public static let noSyncFolderHint =
        "Kein Sync-Ordner erkannt – nimm einen Ordner, den dein Sync-Dienst (kDrive, Nextcloud, Syncthing, Dropbox …) auf allen Rechnern abgleicht."

    /// Connects this machine to the pool at `path`. In the configuration file only `POOL` changes (and `PROJECTS`
    /// when `projectsDir` is given); the other lines stay as they are in the file – environment variables such as
    /// `RELAYBOX_PROJECTS` never end up in it.
    public static func setPool(path: String, projectsDir: String? = nil) throws {
        let expanded = RelayboxConfig.expandTilde(path)
        let file = RelayboxConfig.loadFile()
        var projects = file["PROJECTS"] ?? URL(fileURLWithPath: RelayboxPaths.home).appendingPathComponent("Developer").path
        if let projectsDir, !projectsDir.isEmpty { projects = RelayboxConfig.expandTilde(projectsDir) }
        var machine = file["MACHINE"] ?? RelayboxConfig.defaultMachineName()
        // a quote typed into MACHINE= by hand mustn't block connecting the pool: it becomes what reading makes of it
        if machine.contains("\"") { machine = RelayboxConfig.sanitizedMachineName(machine) }
        for value in [expanded, projects] where value.contains("\"") || value.contains(where: \.isNewline) {
            throw RelayboxConfig.ConfigError.invalidPath(value)
        }
        try PoolFile.makeFolder(URL(fileURLWithPath: expanded))
        try RelayboxConfig.saveFile(pool: expanded, projects: projects, machine: machine)
    }

    /// Why a projects folder can't be used.
    public enum ProjectsFolderError: LocalizedError, Equatable, Sendable {
        /// No such folder (or a file of that name).
        case missing(String)
        /// No configuration file with a pool yet – there is nothing to change.
        case noPool

        public var errorDescription: String? {
            switch self {
            case .missing(let path): "Den Ordner \(path) gibt es nicht."
            case .noPool: "Noch kein Pool eingerichtet."
            }
        }
    }

    /// The projects folder `raw` names, as it goes into the configuration: `~` resolved, a relative path taken from
    /// the current folder. Throws `ProjectsFolderError.missing` unless it is an existing folder.
    public static func projectsFolder(_ raw: String) throws -> String {
        // `standardized`, not `standardizedFileURL`: only `.`/`..` go, `/private/tmp` stays as typed
        let path = URL(fileURLWithPath: RelayboxConfig.expandTilde(raw.trimmingCharacters(in: .whitespaces)))
            .standardized.path
        var isDir: ObjCBool = false
        guard !raw.trimmingCharacters(in: .whitespaces).isEmpty,
              FileManager.default.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue else {
            throw ProjectsFolderError.missing(path)
        }
        return path
    }

    /// Sets the folder in which the projects lie on this machine (`PROJECTS`; there rb looks for projects and
    /// clones them). Only that line of the configuration file changes – nothing is written when the folder is
    /// missing or there is no pool yet. Returns the path written.
    @discardableResult
    public static func setProjectsDir(_ raw: String, configURL: URL? = RelayboxConfig.configURL) throws -> String {
        guard let pool = RelayboxConfig.loadFile(from: configURL)["POOL"], !pool.isEmpty else {
            throw ProjectsFolderError.noPool
        }
        let path = try projectsFolder(raw)
        try RelayboxConfig.saveFile(pool: pool, projects: path, machine: nil, to: configURL)
        return path
    }

    /// Name prefix of the folder a move copies into first (inside the target). Only when every file arrived complete
    /// do its entries move up into the target – a failed move leaves the target as empty as it was.
    static let stagingPrefix = ".relaybox-umzug-"

    public static func movePool(from sourcePath: String, to targetPath: String) throws -> MoveReport {
        let srcURL = PathRules.standardizedFileURL(URL(fileURLWithPath: RelayboxConfig.expandTilde(sourcePath)))
        let dstURL = PathRules.standardizedFileURL(URL(fileURLWithPath: RelayboxConfig.expandTilde(targetPath)))
        // `/tmp` and `/private/tmp` (or any linked folder) are the same place: compare where the paths really lead
        let srcReal = try resolvedPath(srcURL)
        let dstReal = try resolvedPath(dstURL)

        guard srcReal != dstReal else { throw MigrationError.sameLocation }
        guard try PoolFile.folderExists(srcURL) else {
            throw MigrationError.sourceMissing(srcURL.path)
        }
        if dstReal.hasPrefix(srcReal + "/") {
            throw MigrationError.targetInsideSource
        }
        // a file the sync service keeps only online would be loaded by copying (or block it): refuse before the target
        // is touched – it stays as it is
        if let notLocal = try PoolFile.notLocalSummary(below: srcURL) {
            throw MigrationError.notAllLocal(count: notLocal.count, service: notLocal.service)
        }
        if try PoolFile.exists(dstURL) {
            // what an earlier, broken-off move left behind is no reason to refuse – it goes
            let inTarget = try PoolFile.list(dstURL, root: dstURL).map(\.lastPathComponent)
            for leftover in inTarget where leftover.hasPrefix(stagingPrefix) {
                _ = try? PoolFile.remove(dstURL.appendingPathComponent(leftover), root: dstURL)
            }
            let existing = try PoolFile.list(dstURL, root: dstURL).map(\.lastPathComponent).filter { $0 != ".DS_Store" }
            if !existing.isEmpty {
                throw MigrationError.targetNotEmpty(dstURL.path)
            }
        } else {
            try PoolFile.makeFolder(dstURL)
        }

        // an old marker of this folder (it was moved away before and used again) stays behind
        let srcFiles = try listRegularFiles(in: srcURL).filter { $0 != movedMarkerFileName }
        let staging = dstURL.appendingPathComponent(stagingPrefix + UUID().uuidString)
        defer { _ = try? PoolFile.remove(staging, root: dstURL) }
        do {
            try PoolFile.makeFolder(staging, root: dstURL)
        } catch {
            throw MigrationError.copyFailed(file: dstURL.path, reason: error.localizedDescription)
        }
        for rel in srcFiles {
            let toFile = staging.appendingPathComponent(rel)
            do {
                try PoolFile.makeFolder(toFile.deletingLastPathComponent(), root: dstURL)
                try PoolFile.copy(srcURL.appendingPathComponent(rel), to: toFile, root: srcURL)
            } catch {
                throw MigrationError.copyFailed(file: rel, reason: error.localizedDescription)
            }
        }
        try verifyCopy(files: srcFiles, from: srcURL, to: staging)

        // every file is there: move the top-level entries up into the target
        var moved: [URL] = []
        func undoMove() {
            for url in moved { _ = try? PoolFile.remove(url, root: dstURL) }
        }
        do {
            for entry in try PoolFile.list(staging, root: dstURL).map(\.lastPathComponent) {
                let to = dstURL.appendingPathComponent(entry)
                try PoolFile.move(staging.appendingPathComponent(entry), to: to, root: dstURL)
                moved.append(to)
            }
        } catch {
            undoMove()
            throw MigrationError.copyFailed(file: dstURL.path, reason: error.localizedDescription)
        }
        _ = try? PoolFile.remove(staging, root: dstURL)

        do {
            try setPool(path: dstURL.path)
        } catch {
            // this machine still uses the old pool: the copy would only be in the way of the next try
            undoMove()
            throw error
        }
        // other machines still connected to the old folder are told there (best effort: the move itself is done)
        let marker = MovedMarker(machine: RelayboxConfig.load()?.machineName ?? RelayboxConfig.defaultMachineName(),
                                 folder: dstURL.lastPathComponent)
        let markerWritten = (try? writeMovedMarker(marker, in: srcURL.path)) != nil
        return MoveReport(from: srcURL.path, to: dstURL.path, copiedFiles: srcFiles.count, markerWritten: markerWritten)
    }

    /// Every file of `files` (relative paths) must be in `copy` with the size it has in `original`.
    static func verifyCopy(files: [String], from original: URL, to copy: URL) throws {
        for rel in files {
            let have = PoolFile.size(copy.appendingPathComponent(rel))
            guard have != nil, have == PoolFile.size(original.appendingPathComponent(rel)) else {
                throw MigrationError.verificationFailed(file: rel)
            }
        }
    }

    /// Relative paths of all regular files below `root`, hidden ones included – only `.DS_Store` stays behind. Through
    /// `PoolFile` (time limit: `PoolError.timedOut`).
    static func listRegularFiles(in root: URL) throws -> [String] {
        try PoolFile.regularFiles(below: root).filter { ($0 as NSString).lastPathComponent != ".DS_Store" }
    }

    /// The path with every link resolved, also for a folder that doesn't exist yet (its nearest existing parent is
    /// resolved). Asked through `PoolFile` (time limit: `PoolError.timedOut`).
    private static func resolvedPath(_ url: URL) throws -> String {
        var existing = url
        var rest: [String] = []
        while existing.pathComponents.count > 1, try !isThere(existing) {
            rest.insert(existing.lastPathComponent, at: 0)
            existing.deleteLastPathComponent()
        }
        var resolved = try PoolFile.resolvingLinks(existing)
        for part in rest { resolved.appendPathComponent(part) }
        return PathRules.standardizedPath(resolved)
    }

    /// Whether something is at `url` – one the sync service keeps only online is there.
    private static func isThere(_ url: URL) throws -> Bool {
        do {
            return try PoolFile.exists(url)
        } catch TaskPool.PoolError.notLocal {
            return true
        }
    }
}
