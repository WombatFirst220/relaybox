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

    public var tag: String {
        if let n = number { return isBug ? "B-\(n)" : "V-\(n)" }
        return String(id.prefix(8))
    }

    public var lastDeveloperDrive: DriveKind? {
        for n in notes.reversed() {
            if let start = n.text.range(of: "[entwickelt-mit:"),
               let end = n.text[start.upperBound...].firstIndex(of: "]") {
                let slug = String(n.text[start.upperBound..<end])
                if let kind = DriveKind.fromCLI(slug) { return kind }
            }
        }
        return nil
    }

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

    public var tag: String {
        number.map { "F-\($0)" } ?? String(id.prefix(8))
    }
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

/// Local per-machine configuration stored in `~/.config/relaybox/config`.
/// Machines are completely independent and never need to know about each other.
public struct RelayboxConfig: Equatable, Sendable {
    public var poolPath: String
    public var projectsDir: String
    public var machineName: String

    public init(poolPath: String, projectsDir: String, machineName: String = RelayboxConfig.defaultMachineName()) {
        self.poolPath = poolPath
        self.projectsDir = projectsDir
        self.machineName = machineName
    }

    public static var configURL: URL {
        URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".config/relaybox/config")
    }

    /// The machine's own host name (as `hostname` prints it). Unlike `ProcessInfo.hostName`, which may answer
    /// with a reverse-DNS name that changes with the network, this stays the same – parked refs keep their name.
    public static func defaultMachineName() -> String {
        var buf = [CChar](repeating: 0, count: 256)
        let raw = gethostname(&buf, buf.count) == 0 ? String(cString: buf) : ProcessInfo.processInfo.hostName
        let host = (raw.hasSuffix(".local") ? String(raw.dropLast(".local".count)) : raw)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        let clean = String(host.unicodeScalars.map { allowed.contains($0) ? Character($0) : "-" })
        return clean.isEmpty ? "machine" : clean
    }

    public static func load() -> RelayboxConfig? {
        let envPool = ProcessInfo.processInfo.environment["RELAYBOX_POOL"]
        let envProjects = ProcessInfo.processInfo.environment["RELAYBOX_PROJECTS"]
        var map: [String: String] = [:]
        if let raw = try? String(contentsOf: configURL, encoding: .utf8) {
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
        let machine = map["MACHINE"].flatMap { $0.isEmpty ? nil : $0 } ?? defaultMachineName()
        return RelayboxConfig(poolPath: pool, projectsDir: projects, machineName: machine)
    }

    public func save() throws {
        let fm = FileManager.default
        try fm.createDirectory(at: Self.configURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let content = """
        # Relaybox local configuration (per machine)
        POOL="\(poolPath)"
        PROJECTS="\(projectsDir)"
        MACHINE="\(machineName)"
        """
        try content.write(to: Self.configURL, atomically: true, encoding: .utf8)
    }

    public static func expandTilde(_ path: String) -> String {
        if path == "~" { return NSHomeDirectory() }
        if path.hasPrefix("~/") { return NSHomeDirectory() + String(path.dropFirst()) }
        return path
    }
}
