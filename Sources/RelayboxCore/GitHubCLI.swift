import Foundation

/// `owner/repo` of a repository on github.com.
public struct GitHubSlug: Codable, Hashable, Sendable, CustomStringConvertible {
    public let owner: String
    public let repo: String

    public init?(owner: String, repo: String) {
        guard Self.isValid(owner: owner), Self.isValid(repo: repo) else { return nil }
        self.owner = owner
        self.repo = repo
    }

    /// `owner/repo`
    public var full: String { "\(owner)/\(repo)" }
    public var description: String { full }

    /// GitHub treats names case-insensitively: `Acme/Demo` and `acme/demo` are the same repository.
    public func sameRepo(as other: GitHubSlug) -> Bool {
        full.lowercased() == other.full.lowercased()
    }

    public var httpsRemote: String { "https://github.com/\(full).git" }

    /// The repository a Git remote points to – only for github.com, over https, ssh or the scp-like form:
    /// `https://github.com/o/r(.git)`, `https://user@github.com/o/r`, `git@github.com:o/r.git`,
    /// `ssh://git@github.com(:22)/o/r.git`, `git://github.com/o/r.git`. Anything else yields nil.
    public static func parse(remote raw: String) -> GitHubSlug? {
        parse(remote: raw, resolveSSHHost: { _ in nil })
    }

    /// Like `parse(remote:)`, but an SSH host alias (`github-work:o/r.git` with `Host github-work` in
    /// `~/.ssh/config`) counts when `resolveSSHHost` maps it to github.com.
    public static func parse(remote raw: String, resolveSSHHost: (String) -> String?) -> GitHubSlug? {
        guard let (host, path, isSSH) = split(remote: raw) else { return nil }
        if isGitHubHost(host) { return fromPath(path) }
        guard isSSH, let real = resolveSSHHost(host), isGitHubHost(real) else { return nil }
        return fromPath(path)
    }

    private static func isGitHubHost(_ host: String) -> Bool {
        ["github.com", "www.github.com", "ssh.github.com"].contains(host.lowercased())
    }

    /// Host and path of a remote; `isSSH` for `ssh://…` and the scp-like form (only those can be SSH aliases).
    private static func split(remote raw: String) -> (host: String, path: String, isSSH: Bool)? {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return nil }
        if let sep = s.range(of: "://") {
            let scheme = s[..<sep.lowerBound].lowercased()
            guard ["https", "http", "ssh", "git", "git+ssh", "ssh+git"].contains(scheme) else { return nil }
            let rest = s[sep.upperBound...]
            guard let slash = rest.firstIndex(of: "/") else { return nil }
            var authority = rest[..<slash]
            if let at = authority.lastIndex(of: "@") { authority = authority[authority.index(after: at)...] }
            if let colon = authority.firstIndex(of: ":") { authority = authority[..<colon] }
            return (String(authority), String(rest[rest.index(after: slash)...]), scheme.contains("ssh"))
        } else if let colon = s.firstIndex(of: ":"), !s[..<colon].contains("/") {
            // scp-like: [user@]host:owner/repo
            var userHost = s[..<colon]
            if let at = userHost.lastIndex(of: "@") { userHost = userHost[userHost.index(after: at)...] }
            return (String(userHost), String(s[s.index(after: colon)...]), true)
        }
        return nil
    }

    #if !os(iOS)
    /// The real host name SSH uses for `alias` (`ssh -G` only reads the configuration, it doesn't connect).
    public static func sshHostName(_ alias: String) -> String? {
        guard !alias.isEmpty, !alias.hasPrefix("-"), alias.allSatisfy({ $0.isLetter || $0.isNumber || "-_.".contains($0) }) else { return nil }
        guard let ssh = AIRunner.findExecutable("ssh") else { return nil }
        let r = Shell.run(executable: ssh, arguments: ["-G", alias])
        guard r.ok else { return nil }
        for line in r.stdout.split(separator: "\n") where line.hasPrefix("hostname ") {
            return String(line.dropFirst("hostname ".count)).trimmingCharacters(in: .whitespaces)
        }
        return nil
    }

    /// `parse(remote:)` that also follows SSH host aliases of this machine.
    public static func parseResolvingAliases(remote raw: String) -> GitHubSlug? {
        parse(remote: raw, resolveSSHHost: sshHostName)
    }
    #endif

    /// What a person types to name a repository: `owner/repo`, `github.com/owner/repo` or any remote `parse` takes.
    public static func parse(input raw: String) -> GitHubSlug? {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let slug = parse(remote: s) { return slug }
        let lower = s.lowercased()
        for prefix in ["github.com/", "www.github.com/"] where lower.hasPrefix(prefix) {
            return fromPath(String(s.dropFirst(prefix.count)))
        }
        guard !s.contains(":"), !s.hasPrefix("/"), !s.hasPrefix("."), !s.hasPrefix("~") else { return nil }
        return fromPath(s)
    }

    private static func fromPath(_ raw: String) -> GitHubSlug? {
        var p = Substring(raw)
        while p.hasPrefix("/") { p = p.dropFirst() }
        while p.hasSuffix("/") { p = p.dropLast() }
        if p.lowercased().hasSuffix(".git") { p = p.dropLast(4) }
        let parts = p.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 2 else { return nil }
        return GitHubSlug(owner: String(parts[0]), repo: String(parts[1]))
    }

    private static func isValid(owner: String) -> Bool {
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-")
        return !owner.isEmpty && owner.count <= 39 && owner.unicodeScalars.allSatisfy(allowed.contains)
    }

    private static func isValid(repo: String) -> Bool {
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_.")
        return !repo.isEmpty && repo != "." && repo != ".." && repo.count <= 100 && repo.unicodeScalars.allSatisfy(allowed.contains)
    }
}

/// The few `gh` (GitHub CLI) calls Relaybox makes. The runner is injectable, so tests use a fake `gh` that records
/// its calls instead of touching GitHub.
public struct GitHubCLI: Sendable {
    public typealias Runner = @Sendable (_ args: [String]) -> GitSync.ShellResult

    /// False when `gh` isn't installed on this machine.
    public let isInstalled: Bool
    private let runner: Runner

    public init(isInstalled: Bool = true, runner: @escaping Runner) {
        self.isInstalled = isInstalled
        self.runner = runner
    }

    #if !os(iOS)
    /// The `gh` of this machine (found like the AI CLIs: PATH, ~/.local/bin, Homebrew, /usr/local/bin, /usr/bin).
    /// Prompts are switched off: Relaybox never waits for an answer nobody sees.
    public static func system() -> GitHubCLI {
        guard let gh = AIRunner.findExecutable("gh") else {
            return GitHubCLI(isInstalled: false) { _ in
                GitSync.ShellResult(exitCode: 127, stdout: "", stderr: "gh nicht gefunden")
            }
        }
        return GitHubCLI { args in
            Shell.run(executable: gh, arguments: args, environment: ["GH_PROMPT_DISABLED": "1", "NO_COLOR": "1"])
        }
    }
    #endif

    public func run(_ args: [String]) -> GitSync.ShellResult { runner(args) }

    /// `PUBLIC` → „öffentlich“, `PRIVATE` → „privat“, `INTERNAL` → „intern“.
    public static func visibilityLabel(_ visibility: String) -> String {
        switch visibility.uppercased() {
        case "PUBLIC": "öffentlich"
        case "PRIVATE": "privat"
        case "INTERNAL": "intern"
        default: visibility.lowercased()
        }
    }

    public struct RepoState: Codable, Equatable, Sendable {
        /// `PUBLIC`, `PRIVATE` or `INTERNAL`
        public var visibility: String
        public var isArchived: Bool

        public init(visibility: String, isArchived: Bool) {
            self.visibility = visibility
            self.isArchived = isArchived
        }

        public var isPublic: Bool { visibility.uppercased() == "PUBLIC" }
    }

    public struct ArchivedRepo: Equatable, Sendable {
        public var slug: GitHubSlug
        public var visibility: String
        public var description: String
        public var pushedAt: Date?
        public var url: String

        public var isPublic: Bool { visibility.uppercased() == "PUBLIC" }
    }

    /// nil when `gh` is installed and logged in to github.com; otherwise why not (nothing was changed).
    public func readinessProblem() -> ArchiveError? {
        guard isInstalled else {
            return ArchiveError(
                "Das Programm gh (GitHub CLI) fehlt auf diesem Rechner.",
                hint: "gh installieren (z. B. brew install gh oder über die Paketverwaltung) und mit gh auth login anmelden.",
                appHint: "Installiere es von cli.github.com und melde dich dort einmal bei GitHub an.",
                appMessage: "Für das Archiv braucht Relaybox das kostenlose Programm „GitHub CLI“ (gh) – es fehlt auf diesem Mac.",
                kind: .ghMissing
            )
        }
        let r = run(["auth", "status", "--hostname", "github.com"])
        if r.exitCode == 127 || r.exitCode == -1 {
            return ArchiveError(
                "gh (GitHub CLI) ließ sich nicht starten.",
                hint: "gh neu installieren und nochmal versuchen.",
                appHint: "Die GitHub CLI neu installieren (cli.github.com), dann nochmal.",
                appMessage: "Die GitHub CLI (gh) ließ sich auf diesem Mac nicht starten."
            )
        }
        guard r.ok else {
            return ArchiveError(
                "gh ist nicht bei GitHub angemeldet.",
                hint: "Im Terminal gh auth login ausführen, dann nochmal.",
                appHint: "Die Anmeldung läuft im Terminal und fragt dich Schritt für Schritt.",
                appMessage: "Die GitHub CLI (gh) ist auf diesem Mac nicht bei GitHub angemeldet.",
                kind: .ghNotLoggedIn
            )
        }
        return nil
    }

    public func repoState(_ slug: GitHubSlug) -> Result<RepoState, ArchiveError> {
        let r = run(["repo", "view", slug.full, "--json", "visibility,isArchived"])
        guard r.ok else {
            return .failure(ArchiveError(
                "GitHub kennt \(slug.full) nicht oder du hast keinen Zugriff (\(Self.firstLine(r))).",
                hint: "Adresse und Anmeldung (gh auth status) prüfen.",
                appHint: "Adresse prüfen und ob dein GitHub-Konto Zugriff hat."
            ))
        }
        guard let state = try? JSONDecoder().decode(RepoState.self, from: Data(r.stdout.utf8)) else {
            return .failure(ArchiveError(
                "gh hat für \(slug.full) eine unerwartete Antwort geliefert.",
                hint: "gh aktualisieren und nochmal versuchen.",
                appHint: "Die GitHub CLI aktualisieren (cli.github.com), dann nochmal."
            ))
        }
        return .success(state)
    }

    /// Visibility first: an archived repository can't change its visibility any more.
    public func makePrivate(_ slug: GitHubSlug) -> GitSync.ShellResult {
        run(["repo", "edit", slug.full, "--visibility", "private", "--accept-visibility-change-consequences"])
    }

    public func archive(_ slug: GitHubSlug) -> GitSync.ShellResult {
        run(["repo", "archive", slug.full, "--yes"])
    }

    public func unarchive(_ slug: GitHubSlug) -> GitSync.ShellResult {
        run(["repo", "unarchive", slug.full, "--yes"])
    }

    /// Every archived repository of the logged-in account – or, with `owner`, of that organization or user
    /// (`gh repo list` without an owner leaves out organization repositories).
    public func listArchived(owner: String? = nil) -> Result<[ArchivedRepo], ArchiveError> {
        let r = run(["repo", "list"] + (owner.map { [$0] } ?? []) + ["--archived", "--limit", "1000", "--json", "nameWithOwner,visibility,description,pushedAt,url"])
        guard r.ok else {
            return .failure(ArchiveError(
                "Die archivierten Repos ließen sich nicht von GitHub holen (\(Self.firstLine(r))).",
                hint: "Netz und Anmeldung (gh auth status) prüfen.",
                appHint: Self.unreachableAppHint,
                appMessage: Self.unreachableAppMessage,
                kind: .githubUnreachable
            ))
        }
        struct Raw: Decodable {
            var nameWithOwner: String
            var visibility: String?
            var description: String?
            var pushedAt: String?
            var url: String?
        }
        guard let raw = try? JSONDecoder().decode([Raw].self, from: Data(r.stdout.utf8)) else {
            return .failure(ArchiveError(
                "gh hat eine unerwartete Liste geliefert.",
                hint: "gh aktualisieren und nochmal versuchen.",
                appHint: "Die GitHub CLI aktualisieren (cli.github.com), dann „Neu laden“."
            ))
        }
        let iso = ISO8601DateFormatter()
        return .success(raw.compactMap { item in
            guard let slug = GitHubSlug.parse(input: item.nameWithOwner) else { return nil }
            return ArchivedRepo(
                slug: slug,
                visibility: item.visibility ?? "",
                description: item.description ?? "",
                pushedAt: item.pushedAt.flatMap { iso.date(from: $0) },
                url: item.url ?? "https://github.com/\(slug.full)"
            )
        })
    }

    /// The organizations of the logged-in account (empty when `gh` can't tell, e.g. an old version).
    public func organizations() -> [String] {
        let r = run(["org", "list", "--limit", "100"])
        guard r.ok else { return [] }
        return r.stdout.split(separator: "\n").compactMap { line in
            let login = line.split(whereSeparator: \.isWhitespace).first.map(String.init) ?? ""
            return GitHubSlug(owner: login, repo: "x") == nil ? nil : login
        }
    }

    /// The archive's list couldn't be fetched: the app's words (the English text of `gh` stays in `message`).
    public static let unreachableAppMessage = "GitHub war nicht erreichbar – das Archiv zeigt nur, was im Pool vermerkt ist."
    public static let unreachableAppHint = "Internetverbindung prüfen, dann „Neu laden“."

    static func firstLine(_ r: GitSync.ShellResult) -> String {
        let text = r.stderr.isEmpty ? r.stdout : r.stderr
        let line = text.split(separator: "\n").first.map { String($0).trimmingCharacters(in: .whitespaces) } ?? ""
        return line.isEmpty ? "Fehler \(r.exitCode)" : line
    }
}

/// Why archiving or reactivating can't go ahead: one sentence what is wrong, plus what to do about it – `hint` for
/// the terminal (may name `rb`/`git` commands), `appHint` in the Mac app's words (no commands). `appMessage`: the
/// app's sentence where `message` holds terminal words or English text of `gh` (nil: `message` is fine for both).
public struct ArchiveError: LocalizedError, Equatable, Sendable {
    /// What the app can offer: a guide for a missing `gh`, the login in the Terminal, or nothing to click.
    public enum Kind: Sendable, Equatable {
        case other, ghMissing, ghNotLoggedIn, githubUnreachable
    }

    public let message: String
    public let hint: String
    public let appHint: String
    public let appMessage: String?
    public let kind: Kind

    public init(_ message: String, hint: String = "", appHint: String? = nil, appMessage: String? = nil, kind: Kind = .other) {
        self.message = message
        self.hint = hint
        self.appHint = appHint ?? hint
        self.appMessage = appMessage
        self.kind = kind
    }

    /// The sentence the app shows.
    public var appText: String { appMessage ?? message }

    public var errorDescription: String? { hint.isEmpty ? message : "\(message) \(hint)" }

    /// The same problem, saying that nothing was changed (for archiving and reactivating).
    public var nothingChanged: ArchiveError {
        guard !message.contains("nichts geändert") else { return self }
        func unchanged(_ text: String) -> String {
            let base = text.hasSuffix(".") ? String(text.dropLast()) : text
            return "\(base) – es wurde nichts geändert."
        }
        return ArchiveError(unchanged(message), hint: hint, appHint: appHint, appMessage: appMessage.map(unchanged), kind: kind)
    }
}
