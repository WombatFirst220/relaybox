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
        let url = URL(fileURLWithPath: RelayboxConfig.expandTilde(poolPath)).appendingPathComponent(movedMarkerFileName)
        try markerEncoder.encode(marker).write(to: url, options: .atomic)
    }

    /// Uses a marked folder again: the marker goes.
    public static func clearMovedMarker(in poolPath: String) throws {
        let url = URL(fileURLWithPath: RelayboxConfig.expandTilde(poolPath)).appendingPathComponent(movedMarkerFileName)
        if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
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

    /// Detects common sync folders on macOS and Linux.
    public static func detectSyncFolders(home: String = RelayboxPaths.home) -> [DetectedFolder] {
        let fm = FileManager.default
        var found: [DetectedFolder] = []
        var seen = Set<String>()

        // a link such as `~/OneDrive` → `~/Library/CloudStorage/OneDrive-…` is the same folder: listed once
        func add(_ service: String, _ path: String) {
            var isDir: ObjCBool = false
            let key = URL(fileURLWithPath: path).resolvingSymlinksInPath().path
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
            }
        }

        let icloud = URL(fileURLWithPath: home).appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs").path
        add("iCloud Drive", icloud)
        return found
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
    /// Without a detected folder a placeholder that can't be copied by mistake.
    public static func examplePoolPath(detected: [DetectedFolder], home: String = RelayboxPaths.home) -> String {
        guard let first = detected.first else { return "<dein Sync-Ordner>/Relaybox-Pool" }
        var path = URL(fileURLWithPath: first.path).appendingPathComponent("Relaybox-Pool").path
        if path.hasPrefix(home + "/") { path = "~" + path.dropFirst(home.count) }
        return path.contains(" ") ? "\"\(path)\"" : path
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
        try FileManager.default.createDirectory(atPath: expanded, withIntermediateDirectories: true)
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
    public static func setProjectsDir(_ raw: String, configURL: URL = RelayboxConfig.configURL) throws -> String {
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
        let fm = FileManager.default
        let srcURL = URL(fileURLWithPath: RelayboxConfig.expandTilde(sourcePath)).standardizedFileURL
        let dstURL = URL(fileURLWithPath: RelayboxConfig.expandTilde(targetPath)).standardizedFileURL
        // `/tmp` and `/private/tmp` (or any linked folder) are the same place: compare where the paths really lead
        let srcReal = resolvedPath(srcURL)
        let dstReal = resolvedPath(dstURL)

        guard srcReal != dstReal else { throw MigrationError.sameLocation }
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: srcURL.path, isDirectory: &isDir), isDir.boolValue else {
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
        if fm.fileExists(atPath: dstURL.path) {
            // what an earlier, broken-off move left behind is no reason to refuse – it goes
            let inTarget = try PoolFile.list(dstURL, root: dstURL).map(\.lastPathComponent)
            for leftover in inTarget where leftover.hasPrefix(stagingPrefix) {
                try? fm.removeItem(at: dstURL.appendingPathComponent(leftover))
            }
            let existing = try PoolFile.list(dstURL, root: dstURL).map(\.lastPathComponent).filter { $0 != ".DS_Store" }
            if !existing.isEmpty {
                throw MigrationError.targetNotEmpty(dstURL.path)
            }
        } else {
            try fm.createDirectory(at: dstURL, withIntermediateDirectories: true)
        }

        // an old marker of this folder (it was moved away before and used again) stays behind
        let srcFiles = listRegularFiles(in: srcURL).filter { $0 != movedMarkerFileName }
        let staging = dstURL.appendingPathComponent(stagingPrefix + UUID().uuidString)
        defer { try? fm.removeItem(at: staging) }
        do {
            try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        } catch {
            throw MigrationError.copyFailed(file: dstURL.path, reason: error.localizedDescription)
        }
        for rel in srcFiles {
            let toFile = staging.appendingPathComponent(rel)
            do {
                try fm.createDirectory(at: toFile.deletingLastPathComponent(), withIntermediateDirectories: true)
                try fm.copyItem(at: srcURL.appendingPathComponent(rel), to: toFile)
            } catch {
                throw MigrationError.copyFailed(file: rel, reason: error.localizedDescription)
            }
        }
        try verifyCopy(files: srcFiles, from: srcURL, to: staging)

        // every file is there: move the top-level entries up into the target
        var moved: [URL] = []
        func undoMove() {
            for url in moved { try? fm.removeItem(at: url) }
        }
        do {
            for entry in try PoolFile.list(staging, root: dstURL).map(\.lastPathComponent) {
                let to = dstURL.appendingPathComponent(entry)
                try fm.moveItem(at: staging.appendingPathComponent(entry), to: to)
                moved.append(to)
            }
        } catch {
            undoMove()
            throw MigrationError.copyFailed(file: dstURL.path, reason: error.localizedDescription)
        }
        try? fm.removeItem(at: staging)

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
        func size(_ url: URL) -> Int64? {
            ((try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? NSNumber)?.int64Value
        }
        for rel in files {
            let have = size(copy.appendingPathComponent(rel))
            guard have != nil, have == size(original.appendingPathComponent(rel)) else {
                throw MigrationError.verificationFailed(file: rel)
            }
        }
    }

    /// Relative paths of all regular files below `root`, hidden ones included – only `.DS_Store` stays behind.
    static func listRegularFiles(in root: URL) -> [String] {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(atPath: root.path) else { return [] }
        var out: [String] = []
        while let rel = enumerator.nextObject() as? String {
            if (rel as NSString).lastPathComponent == ".DS_Store" { continue }
            let type = (try? fm.attributesOfItem(atPath: root.appendingPathComponent(rel).path))?[.type] as? FileAttributeType
            if type == .typeRegular { out.append(rel) }
        }
        return out.sorted()
    }

    /// The path with every link resolved, also for a folder that doesn't exist yet (its nearest existing parent is
    /// resolved).
    private static func resolvedPath(_ url: URL) -> String {
        var existing = url
        var rest: [String] = []
        while !FileManager.default.fileExists(atPath: existing.path), existing.pathComponents.count > 1 {
            rest.insert(existing.lastPathComponent, at: 0)
            existing.deleteLastPathComponent()
        }
        var resolved = existing.resolvingSymlinksInPath()
        for part in rest { resolved.appendPathComponent(part) }
        return resolved.standardizedFileURL.path
    }
}
