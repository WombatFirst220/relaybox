import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

public enum Stage: String, Codable, CaseIterable, Identifiable, Sendable {
    case ideas
    case build
    case done

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .ideas: "Ideen"
        case .build: "Bauen"
        case .done: "Fertig"
        }
    }

    /// Maps legacy multi-stage values (explore, review, docs) into the 3 calm stages.
    public static func normalized(_ raw: String) -> Stage {
        switch raw.lowercased() {
        case "ideas", "ideen": .ideas
        case "done", "fertig": .done
        default: .build
        }
    }
}

public enum ReviewBadge: Equatable, Sendable {
    case passed(reviewer: String, summary: String)
    case rejected(reviewer: String, summary: String)
    case unreviewed
    case none
}

public struct Criterion: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var text: String
    public var checked: Bool

    public init(id: String = UUID().uuidString, text: String, checked: Bool = false) {
        self.id = id
        self.text = text
        self.checked = checked
    }

    private enum CodingKeys: String, CodingKey { case id, text, checked }

    /// Tolerant (see `WorkItem.init(from:)`): only `text` is required.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: c.lenient(String.self, .id) ?? UUID().uuidString,
            text: try c.decode(String.self, forKey: .text),
            checked: c.lenient(Bool.self, .checked) ?? false
        )
    }
}

public struct ItemNote: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var date: Date
    public var machine: String
    public var text: String

    public init(id: String = UUID().uuidString, date: Date = Date(), machine: String, text: String) {
        self.id = id
        self.date = date
        self.machine = machine
        self.text = text
    }

    private enum CodingKeys: String, CodingKey { case id, date, machine, text }

    /// Tolerant (see `WorkItem.init(from:)`): every field has a default.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: c.lenient(String.self, .id) ?? UUID().uuidString,
            date: c.lenient(Date.self, .date) ?? decoder.fallbackDate,
            machine: c.lenient(String.self, .machine) ?? "",
            text: c.lenient(String.self, .text) ?? ""
        )
    }
}

public struct WorkItem: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var number: Int?
    public var project: String?
    public var title: String
    public var details: String
    public var stage: Stage
    public var isBug: Bool
    public var featureID: String?
    public var criteria: [Criterion]
    public var notes: [ItemNote]
    public var attachments: [String]
    public var created: Date
    public var updated: Date
    public var isDiscarded: Bool

    public init(
        id: String = UUID().uuidString,
        number: Int? = nil,
        project: String? = nil,
        title: String,
        details: String = "",
        stage: Stage = .ideas,
        isBug: Bool = false,
        featureID: String? = nil,
        criteria: [Criterion] = [],
        notes: [ItemNote] = [],
        attachments: [String] = [],
        created: Date = Date(),
        updated: Date = Date(),
        isDiscarded: Bool = false
    ) {
        self.id = id
        self.number = number
        self.project = project
        self.title = title
        self.details = details
        self.stage = stage
        self.isBug = isBug
        self.featureID = featureID
        self.criteria = criteria
        self.notes = notes
        self.attachments = attachments
        self.created = created
        self.updated = updated
        self.isDiscarded = isDiscarded
    }

    private enum CodingKeys: String, CodingKey {
        case id, number, project, title, details, stage, isBug, featureID, criteria, notes, attachments, created, updated, isDiscarded
    }

    /// Tolerant: only `id` and `title` are required. A missing field or one this version doesn't understand (a newer
    /// version on another machine, a stage like `review` from older pools) gets its default instead of making the
    /// whole item vanish; dates fall back to the file's modification date (`CodingUserInfoKey.fallbackDate`).
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let fallback = decoder.fallbackDate
        self.init(
            id: try c.decode(String.self, forKey: .id),
            number: c.lenient(Int.self, .number),
            project: c.lenient(String.self, .project),
            title: try c.decode(String.self, forKey: .title),
            details: c.lenient(String.self, .details) ?? "",
            stage: c.lenient(String.self, .stage).map(Stage.normalized) ?? .ideas,
            isBug: c.lenient(Bool.self, .isBug) ?? false,
            featureID: c.lenient(String.self, .featureID),
            criteria: c.lenientList(Criterion.self, .criteria),
            notes: c.lenientList(ItemNote.self, .notes),
            attachments: c.lenientList(String.self, .attachments),
            created: c.lenient(Date.self, .created) ?? fallback,
            updated: c.lenient(Date.self, .updated) ?? fallback,
            isDiscarded: c.lenient(Bool.self, .isDiscarded) ?? false
        )
    }

    public var tag: String {
        if let n = number { return isBug ? "B-\(n)" : "V-\(n)" }
        return String(id.prefix(8))
    }

    /// Every AI that built on this item since its last passed review (notes `[entwickelt-mit:…]` after the newest
    /// `[pruefung:ok:…]`; without a passed review: all of them) – each once, ordered by its latest session, so
    /// `last` is the most recent builder. A cross review must come from a vendor none of them belongs to.
    /// When nothing was built since the last passed review, the code is still what that review saw: its builders
    /// (the sessions between the review before and it) count, so a second review can't be done by one of them.
    public var developerDrives: [DriveKind] {
        var rounds: [[DriveKind]] = [[]]
        for n in notes {
            if n.text.hasPrefix("[pruefung:ok:") {
                rounds.append([])
                continue
            }
            guard n.text.hasPrefix("[entwickelt-mit:"),
                  let end = n.text.firstIndex(of: "]"),
                  let kind = DriveKind.fromCLI(String(n.text[n.text.index(n.text.startIndex, offsetBy: "[entwickelt-mit:".count)..<end])) else { continue }
            rounds[rounds.count - 1].removeAll { $0 == kind }
            rounds[rounds.count - 1].append(kind)
        }
        return rounds.last { !$0.isEmpty } ?? []
    }

    public var lastDeveloperDrive: DriveKind? { developerDrives.last }

    /// The newest review state. A build session started after the last verdict (`[entwickelt-mit:` note)
    /// voids it: the code has changed since, so it counts as unreviewed again.
    public var reviewBadge: ReviewBadge {
        var sawNewerSession = false
        for n in notes.reversed() {
            if n.text.hasPrefix("[entwickelt-mit:") {
                sawNewerSession = true
                continue
            }
            let isVerdict = n.text.hasPrefix("[pruefung:ok:") || n.text.hasPrefix("[pruefung:zurueck:") || n.text.hasPrefix("[ungeprueft]")
            if isVerdict && sawNewerSession { return .unreviewed }
            if n.text.hasPrefix("[pruefung:ok:"), let end = n.text.firstIndex(of: "]") {
                let rev = String(n.text[n.text.index(n.text.startIndex, offsetBy: "[pruefung:ok:".count)..<end])
                let summary = String(n.text[n.text.index(after: end)...]).trimmingCharacters(in: .whitespaces)
                return .passed(reviewer: rev, summary: summary)
            }
            if n.text.hasPrefix("[pruefung:zurueck:"), let end = n.text.firstIndex(of: "]") {
                let rev = String(n.text[n.text.index(n.text.startIndex, offsetBy: "[pruefung:zurueck:".count)..<end])
                let summary = String(n.text[n.text.index(after: end)...]).trimmingCharacters(in: .whitespaces)
                return .rejected(reviewer: rev, summary: summary)
            }
            if n.text.hasPrefix("[ungeprueft]") {
                return .unreviewed
            }
        }
        return .none
    }
}

public struct Feature: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var number: Int?
    public var project: String
    public var title: String
    public var details: String
    public var created: Date
    public var isDiscarded: Bool

    public init(
        id: String = UUID().uuidString,
        number: Int? = nil,
        project: String,
        title: String,
        details: String = "",
        created: Date = Date(),
        isDiscarded: Bool = false
    ) {
        self.id = id
        self.number = number
        self.project = project
        self.title = title
        self.details = details
        self.created = created
        self.isDiscarded = isDiscarded
    }

    private enum CodingKeys: String, CodingKey { case id, number, project, title, details, created, isDiscarded }

    /// Tolerant like `WorkItem`: only `id`, `title` and `project` are required.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: try c.decode(String.self, forKey: .id),
            number: c.lenient(Int.self, .number),
            project: try c.decode(String.self, forKey: .project),
            title: try c.decode(String.self, forKey: .title),
            details: c.lenient(String.self, .details) ?? "",
            created: c.lenient(Date.self, .created) ?? decoder.fallbackDate,
            isDiscarded: c.lenient(Bool.self, .isDiscarded) ?? false
        )
    }

    public var tag: String {
        number.map { "F-\($0)" } ?? String(id.prefix(8))
    }
}

extension CodingUserInfoKey {
    /// Date for items and notes whose own date is missing or unreadable (the pool sets the file's modification date).
    public static let fallbackDate = CodingUserInfoKey(rawValue: "relaybox.fallbackDate")!
}

extension Decoder {
    var fallbackDate: Date { userInfo[.fallbackDate] as? Date ?? Date() }
}

extension KeyedDecodingContainer {
    /// The value, or nil when it is missing, null or of a type/value this version doesn't understand.
    func lenient<T: Decodable>(_ type: T.Type, _ key: Key) -> T? {
        (try? decodeIfPresent(type, forKey: key)) ?? nil
    }

    /// The readable elements of a list; unreadable elements are left out, a missing or broken list is empty.
    func lenientList<T: Decodable>(_ type: T.Type, _ key: Key) -> [T] {
        guard var list = try? nestedUnkeyedContainer(forKey: key) else { return [] }
        var out: [T] = []
        while !list.isAtEnd {
            if let value = try? list.decode(type) {
                out.append(value)
            } else if (try? list.decode(Skipped.self)) == nil {
                break
            }
        }
        return out
    }
}

/// Consumes one element of an unkeyed container whatever it holds.
private struct Skipped: Decodable {
    init(from decoder: Decoder) throws {}
}

public struct ProjectCategory: Codable, Equatable, Identifiable, Sendable {
    public var name: String
    public var projects: [String]
    public var id: String { name }

    public init(name: String, projects: [String] = []) {
        self.name = name
        self.projects = projects
    }
}

public struct Organization: Codable, Equatable, Sendable {
    public var categories: [ProjectCategory]
    public var cli: CLIDriveConfig

    public init(categories: [ProjectCategory] = [], cli: CLIDriveConfig = CLIDriveConfig()) {
        self.categories = categories
        self.cli = cli
    }

    private enum CodingKeys: String, CodingKey { case categories, cli }

    /// Tolerant: an `organize.json` without `cli` (or written by an older tool) still yields its categories.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        categories = (try? c.decodeIfPresent([ProjectCategory].self, forKey: .categories)) ?? []
        cli = ((try? c.decodeIfPresent(CLIDriveConfig.self, forKey: .cli)) ?? nil) ?? CLIDriveConfig()
    }

    public func category(of project: String) -> String? {
        categories.first { $0.projects.contains(project) }?.name
    }
}

public struct ProjectEntry: Codable, Equatable, Identifiable, Sendable {
    public var name: String
    public var remote: String
    public var relativePath: String?

    public var id: String { name }

    public init(name: String, remote: String = "", relativePath: String? = nil) {
        self.name = name
        self.remote = remote
        self.relativePath = relativePath
    }

    /// How a project folder is stored in the shared pool: relative to the projects folder (or `~/…`) whenever
    /// possible, so the same entry works on every machine even with different user names or home folders.
    /// Returns nil when the folder is simply `<projectsDir>/<name>`.
    public static func portablePath(for absolutePath: String, name: String, projectsDir: String) -> String? {
        let abs = URL(fileURLWithPath: absolutePath).standardizedFileURL.path
        let base = URL(fileURLWithPath: projectsDir).standardizedFileURL.path
        if abs.hasPrefix(base + "/") {
            let rel = String(abs.dropFirst(base.count + 1))
            return rel == name ? nil : rel
        }
        let home = URL(fileURLWithPath: NSHomeDirectory()).standardizedFileURL.path
        if abs.hasPrefix(home + "/") {
            return "~/" + String(abs.dropFirst(home.count + 1))
        }
        return abs
    }

    public func localPath(projectsDir: String) -> String {
        if let rel = relativePath, !rel.isEmpty {
            if rel.hasPrefix("/") { return rel }
            if rel.hasPrefix("~/") { return NSHomeDirectory() + String(rel.dropFirst()) }
            return URL(fileURLWithPath: projectsDir).appendingPathComponent(rel).path
        }
        return URL(fileURLWithPath: projectsDir).appendingPathComponent(name).path
    }
}

/// Local per-machine configuration stored in `~/.config/relaybox/config` (or wherever `RELAYBOX_CONFIG` points).
/// Machines are completely independent and never need to know about each other.
public struct RelayboxConfig: Equatable, Sendable {
    public var poolPath: String
    public var projectsDir: String
    public var machineName: String

    /// `machineName` is cleaned up (`sanitizedMachineName`), so `save()` writes a name that works as a ref; nothing left
    /// of it gives the default name.
    public init(poolPath: String, projectsDir: String, machineName: String = RelayboxConfig.defaultMachineName()) {
        self.poolPath = poolPath
        self.projectsDir = projectsDir
        let clean = Self.sanitizedMachineName(machineName)
        self.machineName = clean.isEmpty ? Self.defaultMachineName() : clean
    }

    /// True when the pool path is an existing folder. A sync folder that isn't set up (or a drive that isn't
    /// mounted) on this machine must not be taken for an empty pool – nor silently created as a local one.
    public var poolFolderExists: Bool {
        var isDir: ObjCBool = false
        return FileManager.default.fileExists(atPath: Self.expandTilde(poolPath), isDirectory: &isDir) && isDir.boolValue
    }

    /// `~/.config/relaybox/config` – or the file named by `RELAYBOX_CONFIG` (an absolute path), so tests and scripts
    /// can read and write a configuration of their own without touching the real one.
    public static var configURL: URL {
        if let raw = ProcessInfo.processInfo.environment["RELAYBOX_CONFIG"] {
            let path = expandTilde(raw.trimmingCharacters(in: .whitespaces))
            if path.hasPrefix("/") { return URL(fileURLWithPath: path) }
        }
        return URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".config/relaybox/config")
    }

    /// The machine's own host name (as `hostname` prints it). Unlike `ProcessInfo.hostName`, which may answer
    /// with a reverse-DNS name that changes with the network, this stays the same – parked refs keep their name.
    public static func defaultMachineName() -> String {
        var buf = [CChar](repeating: 0, count: 256)
        let raw = gethostname(&buf, buf.count) == 0 ? String(cString: buf) : ProcessInfo.processInfo.hostName
        let host = raw.hasSuffix(".local") ? String(raw.dropLast(".local".count)) : raw
        // dots of the host name become `-` as they always did (parked refs keep their name)
        let clean = sanitizedMachineName(host.replacingOccurrences(of: ".", with: "-"))
        return clean.isEmpty ? "machine" : clean
    }

    /// The machine name as it goes into `refs/relaybox/<machine>/<branch>`: letters, digits, `-`, `_` and `.` stay,
    /// everything else (spaces, `/`, …) becomes `-`; `..` becomes `-`, leading and trailing dots go, and an ending
    /// `.lock` becomes `-lock` – all things git refuses in a ref (or, with `/`, a name no other machine could read
    /// back). Empty when nothing is left. „Mac von Anna“ → `Mac-von-Anna`, `buero/mac` → `buero-mac`.
    public static func sanitizedMachineName(_ raw: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_."))
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        var name = String(String.UnicodeScalarView(trimmed.unicodeScalars.map { allowed.contains($0) ? $0 : "-" }))
        while name.contains("..") { name = name.replacingOccurrences(of: "..", with: "-") }
        while name.hasPrefix(".") { name.removeFirst() }
        while name.hasSuffix(".") { name.removeLast() }
        if name.hasSuffix(".lock") { name = String(name.dropLast(".lock".count)) + "-lock" }
        return name
    }

    public static func load(from url: URL = configURL) -> RelayboxConfig? {
        let envPool = ProcessInfo.processInfo.environment["RELAYBOX_POOL"]
        let envProjects = ProcessInfo.processInfo.environment["RELAYBOX_PROJECTS"]
        var map: [String: String] = [:]
        if let raw = try? String(contentsOf: url, encoding: .utf8) {
            for line in raw.components(separatedBy: .newlines) {
                let t = line.trimmingCharacters(in: .whitespaces)
                if t.isEmpty || t.hasPrefix("#") { continue }
                guard let eq = t.firstIndex(of: "=") else { continue }
                let k = String(t[..<eq]).trimmingCharacters(in: .whitespaces)
                var v = String(t[t.index(after: eq)...]).trimmingCharacters(in: .whitespaces)
                if (v.hasPrefix("\"") && v.hasSuffix("\"")) || (v.hasPrefix("'") && v.hasSuffix("'")) {
                    v = String(v.dropFirst().dropLast())
                }
                map[k] = expandTilde(v)
            }
        }
        let pool = envPool.map(expandTilde) ?? map["POOL"] ?? ""
        guard !pool.isEmpty else { return nil }
        let projects = envProjects.map(expandTilde) ?? map["PROJECTS"] ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Developer").path
        let machine = map["MACHINE"].map(sanitizedMachineName).flatMap { $0.isEmpty ? nil : $0 } ?? defaultMachineName()
        return RelayboxConfig(poolPath: pool, projectsDir: projects, machineName: machine)
    }

    public func save(to url: URL = RelayboxConfig.configURL) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let content = """
        # Relaybox local configuration (per machine)
        POOL="\(poolPath)"
        PROJECTS="\(projectsDir)"
        MACHINE="\(machineName)"
        """
        try content.write(to: url, atomically: true, encoding: .utf8)
    }

    public static func expandTilde(_ path: String) -> String {
        if path == "~" { return NSHomeDirectory() }
        if path.hasPrefix("~/") { return NSHomeDirectory() + String(path.dropFirst()) }
        return path
    }
}
