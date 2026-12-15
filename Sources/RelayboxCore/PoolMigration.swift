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
        case verificationFailed(expected: Int, actual: Int)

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
            case .verificationFailed(let exp, let act):
                "Prüfung fehlgeschlagen: \(act) von \(exp) Dateien im Ziel angekommen. Der alte Pool bleibt unverändert."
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

    public static func movePool(from sourcePath: String, to targetPath: String) throws -> MoveReport {
        let fm = FileManager.default
        let srcURL = URL(fileURLWithPath: RelayboxConfig.expandTilde(sourcePath)).standardizedFileURL
        let dstURL = URL(fileURLWithPath: RelayboxConfig.expandTilde(targetPath)).standardizedFileURL

        guard srcURL.path != dstURL.path else { throw MigrationError.sameLocation }
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: srcURL.path, isDirectory: &isDir), isDir.boolValue else {
            throw MigrationError.sourceMissing(srcURL.path)
        }
        if dstURL.path.hasPrefix(srcURL.path + "/") {
            throw MigrationError.targetInsideSource
        }
        if fm.fileExists(atPath: dstURL.path) {
            let existing = (try? fm.contentsOfDirectory(atPath: dstURL.path))?.filter { $0 != ".DS_Store" } ?? []
            if !existing.isEmpty {
                throw MigrationError.targetNotEmpty(dstURL.path)
            }
        } else {
            try fm.createDirectory(at: dstURL, withIntermediateDirectories: true)
        }

        let srcFiles = listRegularFiles(in: srcURL)
        for rel in srcFiles {
            let fromFile = srcURL.appendingPathComponent(rel)
            let toFile = dstURL.appendingPathComponent(rel)
            try fm.createDirectory(at: toFile.deletingLastPathComponent(), withIntermediateDirectories: true)
            if fm.fileExists(atPath: toFile.path) { try fm.removeItem(at: toFile) }
            try fm.copyItem(at: fromFile, to: toFile)
        }

        let dstFiles = listRegularFiles(in: dstURL)
        guard dstFiles.count >= srcFiles.count else {
            throw MigrationError.verificationFailed(expected: srcFiles.count, actual: dstFiles.count)
        }

        try setPool(path: dstURL.path)
        return MoveReport(from: srcURL.path, to: dstURL.path, copiedFiles: srcFiles.count)
    }

    private static func listRegularFiles(in root: URL) -> [String] {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]) else {
            return []
        }
        let prefix = root.path.hasSuffix("/") ? root.path : root.path + "/"
        var out: [String] = []
        for case let url as URL in enumerator {
            if (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true {
                let p = url.standardizedFileURL.path
                if p.hasPrefix(prefix) { out.append(String(p.dropFirst(prefix.count))) }
            }
        }
        return out.sorted()
    }
}
