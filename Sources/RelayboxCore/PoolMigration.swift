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
    }

    public enum MigrationError: LocalizedError, Sendable {
        case sameLocation
        case sourceMissing(String)
        case targetNotEmpty(String)
        case targetInsideSource
        case verificationFailed(file: String)
        case copyFailed(file: String, reason: String)

        public var errorDescription: String? {
            switch self {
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
    public static func detectSyncFolders(home: String = NSHomeDirectory()) -> [DetectedFolder] {
        let fm = FileManager.default
        var found: [DetectedFolder] = []
        var seen = Set<String>()

        func add(_ service: String, _ path: String) {
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue, seen.insert(path).inserted {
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

    public static func setPool(path: String, projectsDir: String? = nil) throws {
        let expanded = RelayboxConfig.expandTilde(path)
        let fm = FileManager.default
        try fm.createDirectory(atPath: expanded, withIntermediateDirectories: true)
        var cfg = RelayboxConfig.load() ?? RelayboxConfig(
            poolPath: expanded,
            projectsDir: projectsDir ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Developer").path
        )
        cfg.poolPath = expanded
        if let projectsDir, !projectsDir.isEmpty {
            cfg.projectsDir = RelayboxConfig.expandTilde(projectsDir)
        }
        try cfg.save()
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
        if fm.fileExists(atPath: dstURL.path) {
            // what an earlier, broken-off move left behind is no reason to refuse – it goes
            for leftover in ((try? fm.contentsOfDirectory(atPath: dstURL.path)) ?? []) where leftover.hasPrefix(stagingPrefix) {
                try? fm.removeItem(at: dstURL.appendingPathComponent(leftover))
            }
            let existing = (try? fm.contentsOfDirectory(atPath: dstURL.path))?.filter { $0 != ".DS_Store" } ?? []
            if !existing.isEmpty {
                throw MigrationError.targetNotEmpty(dstURL.path)
            }
        } else {
            try fm.createDirectory(at: dstURL, withIntermediateDirectories: true)
        }

        let srcFiles = listRegularFiles(in: srcURL)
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
            for entry in try fm.contentsOfDirectory(atPath: staging.path) {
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
        return MoveReport(from: srcURL.path, to: dstURL.path, copiedFiles: srcFiles.count)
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
