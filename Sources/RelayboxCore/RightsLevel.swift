import Foundation

/// How much an AI may do on its own in an interactive session (V-4, idea from T3 Code) – like the model, set per role,
/// for all projects (`organize.json › rechte`) or for one project (`rechteJeProjekt`). Only the roles that start a
/// session in the terminal have it (`bauen`, `planen`, `design`); reviewing and documenting run with fixed rights.
/// Relaybox passes the AI CLI's own switch – `standard` passes nothing.
public enum RightsLevel: String, CaseIterable, Sendable {
    /// Nothing is passed: the AI asks as it is set up itself.
    case standard
    /// Look and plan only, change nothing.
    case lesen
    /// Change files without asking (commands as the AI is set up).
    case aenderungen
    /// Everything without asking – only on the user's explicit wish.
    case voll

    /// The level named by `word` (`standard`, `lesen`/`nur-lesen`, `aenderungen`/`änderungen`, `voll`); nil otherwise.
    public static func fromCLI(_ word: String) -> RightsLevel? {
        switch word.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "standard", "default": return .standard
        case "lesen", "nur-lesen", "nurlesen", "read", "read-only", "plan": return .lesen
        case "aenderungen", "änderungen", "edits", "accept-edits": return .aenderungen
        case "voll", "full", "alles": return .voll
        default: return nil
        }
    }

    /// The words `rb` names in its help and error messages.
    public static let cliWords = "standard|lesen|aenderungen|voll"

    public var label: String {
        switch self {
        case .standard: return "wie in der KI eingestellt"
        case .lesen: return "nur lesen"
        case .aenderungen: return "Änderungen ohne Rückfrage"
        case .voll: return "volle Rechte ohne Rückfrage"
        }
    }

    /// The roles that have a level (they start a session in the terminal).
    public static let roles: [DriveRole] = [.bauen, .planen, .design]

    /// Said when a level is set for a role without one.
    public static func roleProblem(_ role: DriveRole) -> String? {
        roles.contains(role) ? nil
            : "Die Rolle „\(role.label)“ läuft mit festen Rechten – eine Rechte-Stufe gibt es nur für bauen, planen und design."
    }

    /// The switches of `drive` for `level` – nil when the AI can't be set to it (Copilot: only `standard`).
    /// - claude: `--permission-mode plan|acceptEdits|bypassPermissions`
    /// - codex: `-s read-only`, `-s workspace-write`, `--dangerously-bypass-approvals-and-sandbox`
    /// - agy: `--mode plan`, `--mode accept-edits`, `--dangerously-skip-permissions`
    public static func arguments(for drive: DriveKind, level: RightsLevel) -> [String]? {
        if level == .standard { return [] }
        switch (drive, level) {
        case (.claude, .lesen): return ["--permission-mode", "plan"]
        case (.claude, .aenderungen): return ["--permission-mode", "acceptEdits"]
        case (.claude, .voll): return ["--permission-mode", "bypassPermissions"]
        case (.codex, .lesen): return ["-s", "read-only"]
        case (.codex, .aenderungen): return ["-s", "workspace-write"]
        case (.codex, .voll): return ["--dangerously-bypass-approvals-and-sandbox"]
        case (.agy, .lesen): return ["--mode", "plan"]
        case (.agy, .aenderungen): return ["--mode", "accept-edits"]
        case (.agy, .voll): return ["--dangerously-skip-permissions"]
        default: return nil
        }
    }

    /// Said before a start when `drive` can't take `level` – the session then starts as the AI is set up.
    public static func notTakenMessage(_ drive: DriveKind, level: RightsLevel) -> String {
        "\(drive.label) lässt sich nicht auf „\(level.label)“ stellen – sie läuft, wie sie selbst eingestellt ist."
    }
}

/// Where the level of a start comes from.
public enum RightsSource: Equatable, Sendable {
    case project
    case global
    /// Nothing entered: `standard`.
    case none
}

/// The levels per role as stored in `organize.json`: `rechte` (role word → level word) and `rechteJeProjekt` (project →
/// role word → level word). Read tolerantly: unknown words are passed over (they stay in the file – only
/// `TaskPool.setRights` writes, and only its one entry).
public struct RightsSettings: Equatable, Sendable {
    public var global: [DriveRole: RightsLevel]
    public var perProject: [String: [DriveRole: RightsLevel]]

    public init(global: [DriveRole: RightsLevel] = [:], perProject: [String: [DriveRole: RightsLevel]] = [:]) {
        self.global = global
        self.perProject = perProject
    }

    public init(rawGlobal: Any?, rawPerProject: Any?) {
        global = Self.roles(rawGlobal)
        var projects: [String: [DriveRole: RightsLevel]] = [:]
        for (project, value) in (rawPerProject as? [String: Any]) ?? [:] {
            let roles = Self.roles(value)
            if !roles.isEmpty { projects[project] = roles }
        }
        perProject = projects
    }

    private static func roles(_ raw: Any?) -> [DriveRole: RightsLevel] {
        var out: [DriveRole: RightsLevel] = [:]
        for (word, value) in (raw as? [String: Any]) ?? [:] {
            guard let role = DriveRole(rawValue: word), RightsLevel.roles.contains(role),
                  let text = value as? String, let level = RightsLevel(rawValue: text) else { continue }
            out[role] = level
        }
        return out
    }

    /// The level of `role` in `project`: the project's entry → the one for all projects → `standard`.
    public func resolve(role: DriveRole, project: String?) -> (level: RightsLevel, source: RightsSource) {
        guard RightsLevel.roles.contains(role) else { return (.standard, .none) }
        if let project, let level = perProject[project]?[role] { return (level, .project) }
        if let level = global[role] { return (level, .global) }
        return (.standard, .none)
    }

    /// The dimmed line before a start – only when a level other than `standard` applies: „Rechte (bauen): nur lesen –
    /// für Projekt X.“
    public static func startLine(role: DriveRole, level: RightsLevel, source: RightsSource, project: String) -> String? {
        guard level != .standard else { return nil }
        let origin: String
        switch source {
        case .project: origin = "für \(project) eingestellt"
        case .global: origin = "für alle Projekte eingestellt"
        case .none: origin = ""
        }
        return "Rechte (\(role.label)): \(level.label)" + (origin.isEmpty ? "" : " – \(origin)") + "."
    }

    /// The lines `rb antriebe` adds: one per role with a level other than `standard`; „Rechte: überall wie in der KI
    /// eingestellt.“ when there is none.
    public func overviewLines(project: String?) -> [String] {
        var lines: [String] = []
        for role in RightsLevel.roles {
            let (level, source) = resolve(role: role, project: project)
            guard level != .standard || source == .project else { continue }
            let origin = source == .project && project != nil ? " (nur dieses Projekt)" : ""
            lines.append("Rechte \(role.label): \(level.label)\(origin)")
        }
        return lines.isEmpty ? ["Rechte: überall wie in der KI eingestellt"] : lines
    }
}
