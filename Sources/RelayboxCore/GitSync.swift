import Foundation

/// Pure Git-based state sync across machines (`refs/relaybox/<machine>/<branch>`).
/// Machines NEVER need to know about each other, never need SSH, and never need a central server.
public enum GitSync {
    public struct ShellResult: Sendable {
        public let exitCode: Int32
        public let stdout: String
        public let stderr: String
        /// The child ran longer than the time limit it was given and was ended (`Shell.run(…timeout:)`).
        public var timedOut = false
        /// Ctrl-C was pressed while the child ran and was passed on to it (`Shell.run(…forwardInterrupt:)`).
        public var interrupted = false
        /// The child was ended by `Shell.cancel(group:)` (or not started, because its group was cancelled).
        public var cancelled = false
        public var ok: Bool { exitCode == 0 }

        public init(exitCode: Int32, stdout: String, stderr: String) {
            self.exitCode = exitCode
            self.stdout = stdout
            self.stderr = stderr
        }
    }

    /// Why a `sync`/`park` ended the way it did – for callers that word things themselves (the app) instead of showing
    /// `message`.
    public enum SyncIssue: Sendable, Equatable {
        case none
        /// open local changes stopped `sync` (the user should save them first)
        case dirty
        /// the branch and its upstream went apart; no fast-forward possible
        case diverged
        /// parked work of `machine` on the same branch can't be fast-forwarded (reported, not taken over)
        case parkDiffers(machine: String)
        /// the git server wants a login that git couldn't ask for (no terminal) or that it refused
        case needsLogin
        /// the git server can't be reached at all (no network, name not resolvable, VPN off – `isUnreachable`)
        case unreachable
        /// stopped from outside (the app's „Abbrechen“, `Shell.cancel(group: GitSync.networkCancelGroup)`)
        case cancelled
        /// `park`: under this machine's name the server holds a parked state this folder doesn't know – two machines
        /// with the same name (or this one with its folder cloned anew); nothing was overwritten
        case sameMachineName(machine: String)
        /// the folder the pool names for the project is a path of another system (`ProjectEntry.isForeignPath`):
        /// nothing was cloned or looked at – the project has to be assigned to a folder on this machine
        case foreignFolder
        case other
    }

    /// The result of `sync`/`park`. `message` is the finished sentence `rb` prints; `techHint` an optional extra line
    /// for the terminal only (git commands).
    public struct SyncResult: Sendable {
        public var ok: Bool
        public var message: String
        public var issue: SyncIssue
        public var techHint: String?
        public var project: String
        /// `message` in the app's words, where it names an `rb` command (nil: `message` fits the app as well).
        public var appMessage: String?

        public init(ok: Bool, message: String, issue: SyncIssue, techHint: String? = nil, project: String,
                    appMessage: String? = nil) {
            self.ok = ok
            self.message = message
            self.issue = issue
            self.techHint = techHint
            self.project = project
            self.appMessage = appMessage
        }
    }

    public struct ProjectGitStatus: Sendable {
        public let project: String
        public let existsLocally: Bool
        public let branch: String
        public let dirtyCount: Int
        public let aheadCount: Int
        public let behindCount: Int
        /// The branch has an upstream (`@{u}`); without one ahead/behind are 0 and mean nothing.
        public let hasUpstream: Bool
        public let remoteRelays: [String]
    }

    #if !os(iOS)
    /// The state of the project folder `dir` for a session note (`ab:`, RF-89): `git rev-parse --short=12 HEAD`. Nil
    /// without git, without a commit yet, or when git doesn't answer within 20 s – then the note carries none.
    public static func startCommit(in dir: String) -> String? {
        let r = runGit(["rev-parse", "--verify", "--quiet", "--short=12", "HEAD"], cwd: dir, timeout: 20)
        let value = r.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        return r.ok && ItemNote.isStartCommit(value) ? value : nil
    }

    /// Runs git in `cwd`. `timeout` replaces the time limit of `networkTimeout(for:)` (e.g. a shorter one for the
    /// shared backlog); without it, calls that talk to the server get theirs and local calls none. Every call with a
    /// time limit belongs to `networkCancelGroup`.
    public static func runGit(_ args: [String], cwd: String, timeout: TimeInterval? = nil) -> ShellResult {
        let limit = timeout ?? networkTimeout(for: args)
        return startGit(args, cwd: cwd, timeout: limit, cancelGroup: limit == nil ? nil : networkCancelGroup)
    }

    /// The one place that starts git: found with `AIRunner.findExecutable` (PATH, then the usual install folders) and
    /// started directly, `environment` laid over the inherited one for this call. Without git the result says so
    /// (`gitMissingMessage`, exit code 127 like a shell).
    static func startGit(_ args: [String], cwd: String, timeout: TimeInterval? = nil, cancelGroup: String? = nil,
                         environment: [String: String] = [:]) -> ShellResult {
        guard let git = AIRunner.findExecutable("git") else {
            return ShellResult(exitCode: 127, stdout: "", stderr: gitMissingMessage)
        }
        return Shell.run(executable: git, arguments: args, cwd: cwd, timeout: timeout, cancelGroup: cancelGroup,
                         environment: environment)
    }

    /// Said when this machine has no git.
    public static let gitMissingMessage = "`git` wurde auf diesem Rechner nicht gefunden."

    /// The cancel group of every git call that talks to the server (`fetch`, `push`, `ls-remote`, `clone`):
    /// `Shell.cancel(group:)` with it stops them – the app's „Abbrechen“ while „Hole Stand …“/„Sichere Stand …“ runs.
    public static let networkCancelGroup = "git-netz"

    /// The sentence for a project whose `sync`/`park` was stopped by „Abbrechen“. Not „nichts gesichert“: an
    /// interrupted push may have reached the server already.
    static func cancelledMessage(_ project: String) -> String {
        "\(project): abgebrochen."
    }

    /// How long a git call that talks to the server may take before it is ended: a server that accepts the
    /// connection and never answers would otherwise keep `rb sync` (and the app's „Hole Stand …“) waiting forever.
    /// Generous on purpose – a slow but running fetch must not be cut off.
    public static let fetchTimeout: TimeInterval = 5 * 60
    public static let cloneTimeout: TimeInterval = 60 * 60

    /// Internal switch for tests and acceptance runs only (not a user setting): seconds that replace both limits.
    static let testTimeoutVariable = "RELAYBOX_TEST_GIT_TIMEOUT"

    /// The time limit for a git call: `fetch`, `push`, `ls-remote` → `fetchTimeout`; `clone` → `cloneTimeout`;
    /// everything else (local) none. Leading global options (`-c x=y`, `-C dir`) are skipped.
    static func networkTimeout(for args: [String]) -> TimeInterval? {
        var i = 0
        while i < args.count, args[i].hasPrefix("-") {
            i += ["-c", "-C"].contains(args[i]) ? 2 : 1
        }
        guard i < args.count else { return nil }
        let limit: TimeInterval
        switch args[i] {
        case "fetch", "push", "ls-remote": limit = fetchTimeout
        case "clone": limit = cloneTimeout
        default: return nil
        }
        if let raw = ProcessInfo.processInfo.environment[testTimeoutVariable], let test = TimeInterval(raw), test > 0 {
            return test
        }
        return limit
    }

    /// „5 Minuten“, „60 Minuten“ – or seconds for the short limits of a test run.
    static func durationText(_ seconds: TimeInterval) -> String {
        if seconds >= 60, seconds.truncatingRemainder(dividingBy: 60) == 0 {
            let m = Int(seconds / 60)
            return m == 1 ? "1 Minute" : "\(m) Minuten"
        }
        let s = Int(seconds.rounded())
        return s == 1 ? "1 Sekunde" : "\(s) Sekunden"
    }

    /// The sentence for a git call that was ended after its time limit, e.g. „demo: Abholen abgebrochen – …“.
    static func timeoutMessage(_ project: String, _ what: String, args: [String]) -> String {
        let limit = durationText(networkTimeout(for: args) ?? fetchTimeout)
        return "\(project): \(what) abgebrochen – der Git-Server hat \(limit) lang nicht fertig geantwortet. "
            + "Netz prüfen und nochmal versuchen."
    }

    /// The reason `errorReason` gives when the git server wants a login.
    public static let loginReason = "Anmeldung beim Git-Server nötig"
    /// Extra line for the terminal when a login is missing.
    public static let loginTechHint = "Einmal im Projektordner `git fetch` ausführen und anmelden; git merkt sich die Anmeldung danach."
    /// The terminal line when the first clone of a project needs a login (there is no project folder yet).
    static let loginCloneTechHint = "Einmal selbst im Terminal klonen (git clone <Adresse> in den Projekte-Ordner) und anmelden; "
        + "git merkt sich die Anmeldung danach."
    /// The same advice for the app (no git commands).
    public static let loginAppHint = "Öffne das Projekt einmal im Terminal und hole dort den Stand – dabei fragt git nach der Anmeldung."

    /// True when git's error output says the server wants a login it didn't get (no terminal to ask, or refused) – also
    /// an HTTP 401/403 and the Azure DevOps / TFS codes for a missing login (TF400813) or missing access (TF401019).
    public static func isLoginProblem(_ stderr: String) -> Bool {
        let text = stderr.lowercased()
        return ["could not read username", "could not read password", "terminal prompts disabled",
                "authentication failed", "permission denied (publickey",
                "the requested url returned error: 401", "the requested url returned error: 403",
                "tf400813", "tf401019"].contains { text.contains($0) }
    }

    /// The terminal line under `unreachableMessage`: what git said (the app shows only the sentence).
    static func unreachableTechHint(_ reason: String) -> String {
        "Meldung von git: \(reason)"
    }

    /// The sentence when the git server can't be reached at all (`SyncIssue.unreachable`).
    public static func unreachableMessage(_ project: String) -> String {
        "\(project): Der Git-Server ist nicht erreichbar (VPN an?)."
    }

    /// True when git's error output says the server couldn't be reached at all: the name doesn't resolve, no connection,
    /// no route, the connection timed out (also over ssh, „Could not read from remote repository“ after it). An answer
    /// of the server (an HTTP status) or a certificate problem is no „not reachable“ – the server was there.
    public static func isUnreachable(_ stderr: String) -> Bool {
        let text = stderr.lowercased()
        // ssh says „Connection/Operation timed out“ before its „Could not read from remote repository“
        if ["could not resolve host", "failed to connect to", "connection timed out", "operation timed out",
            "network is unreachable", "no route to host"].contains(where: { text.contains($0) }) {
            return true
        }
        if text.contains("unable to access") {
            let answered = text.contains("the requested url returned error")  // git's words for every HTTP status
            let certificate = text.contains("ssl") || text.contains("certificate")
            return !answered && !certificate
        }
        return false
    }

    /// A folder Relaybox may take in as a project: a directory with `.git` (folder, or file for worktrees).
    public static func isGitProject(at dir: String) -> Bool {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: dir, isDirectory: &isDir), isDir.boolValue else { return false }
        return FileManager.default.fileExists(atPath: URL(fileURLWithPath: dir).appendingPathComponent(".git").path)
    }

    public static func gitBranch(in dir: String) -> String {
        guard FileManager.default.fileExists(atPath: dir) else { return "-" }
        let r = runGit(["rev-parse", "--abbrev-ref", "HEAD"], cwd: dir)
        return r.ok ? r.stdout.trimmingCharacters(in: .whitespacesAndNewlines) : "-"
    }

    /// The backlog mirror Relaybox writes into every project (`TaskPool.syncBacklogFile`). It never counts as a
    /// change, is never committed by `park` and never blocks `sync` – even where an older version (worktrees,
    /// submodules) already let it slip into the repository.
    public static let backlogMirror = ".relaybox/backlog.md"

    /// Pathspec for "everything in this working copy except the backlog mirror" (run from the project folder).
    public static let pathspecWithoutBacklog = ["--", ".", ":(exclude)\(backlogMirror)"]

    /// Stages every change of the working copy except the backlog mirror (`git add -A`). The mirror must not be named
    /// in the pathspec: git refuses a path that is ignored (`info/exclude`, the usual case) with exit code 1 even as an
    /// exclusion. A plain `add -A` leaves an ignored mirror alone; where it is tracked (older versions) or not ignored,
    /// it is taken out of the index again afterwards.
    @discardableResult
    public static func stageAllExceptBacklog(in dir: String) -> ShellResult {
        let add = runGit(["add", "-A", "--", "."], cwd: dir)
        guard add.ok else { return add }
        if runGit(["ls-files", "--error-unmatch", "--", backlogMirror], cwd: dir).ok {
            _ = runGit(["reset", "-q", "--", backlogMirror], cwd: dir)
        }
        return add
    }

    /// Why the state of a working copy couldn't be told (git's own reason).
    public struct StateError: Error, Equatable, Sendable {
        public let reason: String
    }

    /// The number of changed files (without the backlog mirror) – or why git couldn't tell. `park` and `sync` must
    /// never take a failing `git status` (broken index, no access) for a clean working copy.
    public static func dirtyState(in dir: String) -> Result<Int, StateError> {
        guard FileManager.default.fileExists(atPath: dir) else { return .failure(StateError(reason: "Ordner fehlt")) }
        let r = runGit(["status", "--porcelain"] + pathspecWithoutBacklog, cwd: dir)
        guard r.ok else { return .failure(StateError(reason: errorReason(r.stderr, exitCode: r.exitCode))) }
        return .success(r.stdout.split(separator: "\n").filter { !$0.isEmpty }.count)
    }

    /// For display only (lists, cockpit): 0 when the state can't be told. Anything that acts on it uses `dirtyState`.
    public static func gitDirtyCount(in dir: String) -> Int {
        (try? dirtyState(in: dir).get()) ?? 0
    }

    public static func remoteURL(in dir: String) -> String {
        let r = runGit(["remote", "get-url", "origin"], cwd: dir)
        return r.ok ? r.stdout.trimmingCharacters(in: .whitespacesAndNewlines) : ""
    }

    public static func status(of project: ProjectEntry, projectsDir: String) -> ProjectGitStatus {
        let path = project.localPath(projectsDir: projectsDir)
        guard !project.hasUnsafePath, FileManager.default.fileExists(atPath: path) else {
            return ProjectGitStatus(project: project.name, existsLocally: false, branch: "-", dirtyCount: 0, aheadCount: 0, behindCount: 0, hasUpstream: false, remoteRelays: [])
        }
        let branch = gitBranch(in: path)
        let dirty = gitDirtyCount(in: path)
        var ahead = 0
        var behind = 0
        let ab = runGit(["rev-list", "--left-right", "--count", "HEAD...@{u}"], cwd: path)
        if ab.ok {
            let parts = ab.stdout.trimmingCharacters(in: .whitespacesAndNewlines).split(whereSeparator: \.isWhitespace)
            if parts.count == 2 {
                ahead = Int(parts[0]) ?? 0
                behind = Int(parts[1]) ?? 0
            }
        }
        let refs = runGit(["for-each-ref", "--format=%(refname:short)", "refs/relaybox/"], cwd: path)
        let relays = refs.ok ? refs.stdout.split(separator: "\n").map(String.init) : []
        return ProjectGitStatus(project: project.name, existsLocally: true, branch: branch, dirtyCount: dirty, aheadCount: ahead, behindCount: behind, hasUpstream: ab.ok, remoteRelays: relays)
    }

    /// The ref a machine parks a branch on: `refs/relaybox/<machine>/<branch>`.
    /// Keeping the branch in the name means another machine only ever fast-forwards the same branch.
    public static func parkRef(machine: String, branch: String) -> String {
        "refs/relaybox/\(machine)/\(encodeBranch(branch))"
    }

    /// The branch is kept as ONE ref component (`feature/x` → `feature%2Fx`): otherwise parking `feature/x` after
    /// `feature` (or the other way round) collides as file vs. folder on the remote and fails for good.
    static func encodeBranch(_ branch: String) -> String {
        branch.replacingOccurrences(of: "%", with: "%25").replacingOccurrences(of: "/", with: "%2F")
    }

    static func decodeBranch(_ component: String) -> String {
        component.replacingOccurrences(of: "%2F", with: "/").replacingOccurrences(of: "%25", with: "%")
    }

    /// Splits `refs/relaybox/<machine>/<encoded branch>`. Older flat refs
    /// (`refs/relaybox/<machine>`, Relaybox 1.0.0) carry no branch and yield nil.
    public static func parseParkRef(_ ref: String) -> (machine: String, branch: String)? {
        let prefix = "refs/relaybox/"
        guard ref.hasPrefix(prefix) else { return nil }
        let rest = ref.dropFirst(prefix.count)
        guard let slash = rest.firstIndex(of: "/") else { return nil }
        let machine = String(rest[..<slash])
        let encoded = String(rest[rest.index(after: slash)...])
        guard !machine.isEmpty, !encoded.isEmpty, !encoded.contains("/") else { return nil }
        return (machine, decodeBranch(encoded))
    }

    /// The line of git's error output that says what went wrong. git surrounds it with progress („Cloning into …“)
    /// and advice („Please make sure you have the correct access rights …“), so neither the first nor the last line
    /// will do: a server's own reason first – an Azure DevOps / TFS line `remote: TF<Nr>: …`, then the reason of a
    /// `! [remote rejected] <ref> (<reason>)` (rather than git's „failed to push some refs to …“) –, then GitHub's
    /// `ERROR:` line, then the first `fatal:`/`error:` line, then the last `remote:` line.
    public static func errorReason(_ stderr: String, exitCode: Int32? = nil) -> String {
        if isLoginProblem(stderr) { return loginReason }
        let lines = stderr.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        if let hit = lines.lazy.compactMap(tfsReason).first { return hit }
        if let hit = lines.lazy.compactMap(remoteRejectedReason).first { return hit }
        func strip(_ line: String, _ prefixes: [String]) -> String? {
            for p in prefixes where line.lowercased().hasPrefix(p.lowercased()) {
                let rest = line.dropFirst(p.count).trimmingCharacters(in: .whitespaces)
                return rest.isEmpty ? nil : rest
            }
            return nil
        }
        if let hit = lines.lazy.compactMap({ strip($0, ["ERROR:"]) }).first { return hit }
        if let hit = lines.lazy.compactMap({ strip($0, ["fatal:", "error:", "Fehler:"]) }).first { return hit }
        if let hit = lines.reversed().lazy.compactMap({ strip($0, ["remote:"]) }).first { return hit }
        let noise = ["Cloning into", "Klone nach", "hint:", "Hinweis:"]
        if let last = lines.last(where: { line in !noise.contains { line.hasPrefix($0) } }) { return last }
        return exitCode.map { "Fehler \($0)" } ?? "unbekannter Fehler"
    }

    /// `remote: TF402455: Pushes to this branch …` (also `remote: error: TF…`) → `TF402455: Pushes to this branch …`.
    static func tfsReason(_ line: String) -> String? {
        guard line.lowercased().hasPrefix("remote:") else { return nil }
        var rest = line.dropFirst("remote:".count).trimmingCharacters(in: .whitespaces)
        if rest.lowercased().hasPrefix("error:") { rest = rest.dropFirst("error:".count).trimmingCharacters(in: .whitespaces) }
        guard rest.range(of: #"^TF[0-9]+:"#, options: .regularExpression) != nil else { return nil }
        return rest
    }

    /// ` ! [remote rejected] main -> main (pre-receive hook declined)` → `pre-receive hook declined`. Ref names hold no
    /// space, so the reason starts at the first ` (`.
    static func remoteRejectedReason(_ line: String) -> String? {
        let marker = "! [remote rejected]"
        guard line.hasPrefix(marker) else { return nil }
        let rest = line.dropFirst(marker.count)
        guard let open = rest.range(of: " (") else { return nil }
        var reason = rest[open.upperBound...]
        if reason.hasSuffix(")") { reason = reason.dropLast() }
        let text = reason.trimmingCharacters(in: .whitespaces)
        return text.isEmpty ? nil : text
    }

    private static func firstLine(_ s: String) -> String {
        s.split(separator: "\n").first.map { String($0).trimmingCharacters(in: .whitespaces) } ?? ""
    }

    /// The folder the pool names for `project` can't be used (`ProjectEntry.hasUnsafePath`): a `..` element, or a
    /// path of another system (`foreignFolderMessage`).
    static func invalidFolderMessage(_ project: ProjectEntry) -> String {
        if project.isForeignPath { return foreignFolderMessage(project) }
        return "\(project.name): Der Ordner im Pool ist ungültig („\(project.relativePath ?? "")“) – bitte das Projekt mit "
            + "„rb projekt add <Pfad>“ neu aufnehmen."
    }

    /// The issue of a project whose folder can't be used (`invalidFolderMessage`).
    static func invalidFolderIssue(_ project: ProjectEntry) -> SyncIssue {
        project.isForeignPath ? .foreignFolder : .other
    }

    /// The folder the pool names for `project` is a path of another system (`C:\Projekte\x` on a Mac): „wetterstation:
    /// Der im Pool gemerkte Ordner (C:\Projekte\wetterstation) gehört zu einem anderen Rechner. Hier neu zuordnen: rb
    /// projekt add <Ordner>“.
    public static func foreignFolderMessage(_ project: ProjectEntry) -> String {
        "\(project.name): \(foreignFolderSentence(project)) Hier neu zuordnen: rb projekt add <Ordner>"
    }

    /// `foreignFolderMessage` in the app's words (no `rb` command).
    public static func foreignFolderAppMessage(_ project: ProjectEntry) -> String {
        "\(project.name): \(foreignFolderSentence(project)) Ordne das Projekt hier neu zu."
    }

    /// „Der im Pool gemerkte Ordner (<Pfad>) gehört zu einem anderen Rechner.“
    public static func foreignFolderSentence(_ project: ProjectEntry) -> String {
        "Der im Pool gemerkte Ordner (\(project.relativePath ?? "")) gehört zu einem anderen Rechner."
    }

    /// Parks current open work on `refs/relaybox/<machine>/<branch>` so any other machine can pick it up.
    public static func park(project: ProjectEntry, projectsDir: String, machine: String) -> SyncResult {
        func failed(_ message: String, _ issue: SyncIssue = .other, techHint: String? = nil) -> SyncResult {
            SyncResult(ok: false, message: message, issue: issue, techHint: techHint, project: project.name,
                       appMessage: issue == .foreignFolder ? foreignFolderAppMessage(project) : nil)
        }
        func timedOut(_ args: [String]) -> SyncResult {
            failed(timeoutMessage(project.name, "Sichern", args: args))
        }
        func stopped(_ r: ShellResult) -> Bool { r.timedOut || r.cancelled }
        func stop(_ r: ShellResult, _ args: [String]) -> SyncResult {
            r.cancelled ? failed(cancelledMessage(project.name), .cancelled) : timedOut(args)
        }
        if project.hasUnsafePath { return failed(invalidFolderMessage(project), invalidFolderIssue(project)) }
        let path = project.localPath(projectsDir: projectsDir)
        guard FileManager.default.fileExists(atPath: path) else {
            return failed("\(project.name): liegt nicht lokal unter \(path).")
        }
        let branch = gitBranch(in: path)
        guard branch != "-", branch != "HEAD" else {
            return failed("\(project.name): Kein Branch ausgecheckt (losgelöster Stand) – bitte erst einen Branch wählen.")
        }
        // `git add -A` would mark every conflict as solved and the commit would close the merge with conflict markers
        if hasUnmergedPaths(in: path) {
            return failed("\(project.name): Hier läuft gerade ein Zusammenführen mit ungelösten Konflikten – bitte erst "
                + "abschließen oder abbrechen, dann nochmal sichern. Es wurde nichts geändert.")
        }
        let dirty: Int
        switch dirtyState(in: path) {
        case .success(let count): dirty = count
        case .failure(let error):
            return failed("\(project.name): Der Zustand des Ordners ließ sich nicht prüfen (\(error.reason)) – nichts gesichert.")
        }
        if dirty > 0 {
            let add = stageAllExceptBacklog(in: path)
            if !add.ok {
                return failed("\(project.name): Konnte Stand nicht sichern – \(errorReason(add.stderr, exitCode: add.exitCode)). "
                    + "Es wurde nichts gesichert.")
            }
            let commit = runGit(["commit", "-m", "relaybox: Stand gesichert (\(machine))"], cwd: path)
            if !commit.ok {
                let stderr = commit.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
                let reason = stderr.isEmpty ? firstLine(commit.stderr + commit.stdout) : errorReason(commit.stderr, exitCode: commit.exitCode)
                return failed("\(project.name): Konnte Stand nicht sichern (\(reason)).")
            }
        }
        // Relaybox 1.0.0 parked on the flat ref refs/relaybox/<machine>; it would block refs/relaybox/<machine>/<branch>.
        let legacy = "refs/relaybox/\(machine)"
        let legacyArgs = ["ls-remote", "--exit-code", "origin", legacy]
        let legacyProbe = runGit(legacyArgs, cwd: path)
        if stopped(legacyProbe) { return stop(legacyProbe, legacyArgs) }
        if legacyProbe.ok {
            let dropArgs = ["push", "origin", ":\(legacy)"]
            let drop = runGit(dropArgs, cwd: path)
            if stopped(drop) { return stop(drop, dropArgs) }
            _ = runGit(["update-ref", "-d", legacy], cwd: path)
        }
        let ref = parkRef(machine: machine, branch: branch)
        let foreign = foreignParkedCommit(ref: ref, branch: branch, in: path)
        if foreign.cancelled { return failed(cancelledMessage(project.name), .cancelled) }
        if foreign.timedOut { return timedOut(["ls-remote", "origin", ref]) }
        if foreign.id != nil {
            return failed("\(project.name): Unter dem Rechnernamen „\(machine)“ liegt auf dem Server schon ein gesicherter Stand, "
                + "den dieser Rechner nicht kennt – heißen zwei Rechner gleich? Bitte einem der beiden einen eigenen Namen geben "
                + "(rb rechner <neuer Name>, in der Mac-App: Einstellungen › Pool & Rechner › Dieser Rechner), dann nochmal. "
                + "Es wurde nichts überschrieben. "
                + "War es dieser Rechner selbst (Ordner neu geholt)? Dann ebenso: diesem Rechner einen neuen Namen geben und "
                + "„Stand holen“ – der alte Stand wird dann wie der eines anderen Rechners abgeholt.", .sameMachineName(machine: machine))
        }
        let pushArgs = ["push", "--force", "origin", "HEAD:\(ref)"]
        let push = runGit(pushArgs, cwd: path)
        if stopped(push) { return stop(push, pushArgs) }
        if !push.ok {
            let reason = errorReason(push.stderr, exitCode: push.exitCode)
            if isLoginProblem(push.stderr) {
                return failed("\(project.name): Push fehlgeschlagen (\(reason)).", .needsLogin, techHint: loginTechHint)
            }
            if isUnreachable(push.stderr) {
                return failed(unreachableMessage(project.name), .unreachable, techHint: unreachableTechHint(reason))
            }
            return failed("\(project.name): Push fehlgeschlagen (\(reason)).")
        }
        if let pushed = commitID("HEAD", in: path) {
            _ = runGit(["config", "--local", parkedConfigKey(branch: branch), pushed], cwd: path)
        }
        let saved = dirty == 0 ? "aktueller Commit" : dirty == 1 ? "1 Datei" : "\(dirty) Dateien"
        return SyncResult(ok: true, message: "\(project.name): Stand gesichert (\(saved)) → \(branch) auf \(machine)",
                          issue: .none, project: project.name)
    }

    /// True while files with unsolved conflicts (a merge, cherry-pick or revert that stopped) are in the working copy.
    public static func hasUnmergedPaths(in dir: String) -> Bool {
        let r = runGit(["ls-files", "--unmerged"], cwd: dir)
        return r.ok && !r.stdout.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Where a working copy remembers the commit it last parked for a branch. It lies outside `refs/relaybox/`, so no
    /// fetch overwrites it. The branch is the subsection (`relaybox.<encoded branch>.parked`): a variable name may only
    /// hold letters, digits and `-`.
    static func parkedConfigKey(branch: String) -> String {
        "relaybox.\(encodeBranch(branch)).parked"
    }

    private static func commitID(_ rev: String, in dir: String) -> String? {
        let r = runGit(["rev-parse", "--verify", "--quiet", rev + "^{commit}"], cwd: dir)
        let id = r.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        return r.ok && !id.isEmpty ? id : nil
    }

    /// The commit on the server's park ref that this working copy doesn't know as its own – a second machine with the
    /// same name parked there, and a force push would throw its work away. nil when the ref is empty, the commit is
    /// known here (`knowsParkedCommit`), or the server can't be asked (the push then reports that). `timedOut` when the
    /// server didn't answer in time (then `id` is nil and parking must stop).
    static func foreignParkedCommit(ref: String, branch: String, in dir: String) -> (id: String?, timedOut: Bool, cancelled: Bool) {
        let remote = runGit(["ls-remote", "origin", ref], cwd: dir)
        guard remote.ok else { return (nil, remote.timedOut, remote.cancelled) }
        let hit = remote.stdout.split(separator: "\n").lazy
            .map { $0.split(separator: "\t", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) } }
            .first { $0.count == 2 && $0[1] == ref }
        guard let id = hit?[0], !id.isEmpty else { return (nil, false, false) }
        return knowsParkedCommit(id, branch: branch, in: dir) ? (nil, false, false) : (id, false, false)
    }

    /// True when overwriting the parked commit `id` loses nothing of another machine: this working copy parked it last
    /// (remembered in the config), contains it, had it checked out itself (HEAD's reflog – a parked commit later
    /// rewritten by amend, squash or reset, also one parked by a version that didn't remember it yet), or a branch on
    /// the server contains it. A fetch never writes HEAD's reflog, so a same-named machine's commit isn't taken for
    /// one of ours after `sync`. Every check fails as well when the object isn't known here at all.
    static func knowsParkedCommit(_ id: String, branch: String, in dir: String) -> Bool {
        let remembered = runGit(["config", "--local", "--get", parkedConfigKey(branch: branch)], cwd: dir)
        if remembered.ok, remembered.stdout.trimmingCharacters(in: .whitespacesAndNewlines) == id { return true }
        if runGit(["merge-base", "--is-ancestor", id, "HEAD"], cwd: dir).ok { return true }
        let reflog = runGit(["reflog", "show", "--format=%H", "HEAD", "--"], cwd: dir)
        if reflog.ok, reflog.stdout.split(separator: "\n").contains(where: { $0.trimmingCharacters(in: .whitespaces) == id }) {
            return true
        }
        let onServer = runGit(["for-each-ref", "--count=1", "--contains", id, "--format=%(refname)", "refs/remotes/origin/"], cwd: dir)
        return onServer.ok && !onServer.stdout.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Pulls latest `origin` + parked work of the *same branch* from other machines into the local checkout.
    public static func sync(project: ProjectEntry, projectsDir: String, machine: String) -> SyncResult {
        func result(_ ok: Bool, _ message: String, _ issue: SyncIssue, techHint: String? = nil) -> SyncResult {
            SyncResult(ok: ok, message: message, issue: issue, techHint: techHint, project: project.name,
                       appMessage: issue == .foreignFolder ? foreignFolderAppMessage(project) : nil)
        }
        if project.hasUnsafePath { return result(false, invalidFolderMessage(project), invalidFolderIssue(project)) }
        let path = project.localPath(projectsDir: projectsDir)
        let fm = FileManager.default
        if !fm.fileExists(atPath: path) {
            guard !project.remote.isEmpty, project.remote != "-" else {
                return result(false, "\(project.name): Liegt nicht lokal und hat keine Git-Adresse.", .other)
            }
            // a leading `-` would be read as an option of git
            guard !project.remote.hasPrefix("-") else {
                return result(false, "\(project.name): Die Git-Adresse im Pool ist ungültig („\(project.remote)“).", .other)
            }
            // whoever can write the shared pool must not decide where this machine creates folders
            guard project.isInsideProjectsDir(projectsDir) else {
                return result(false, "\(project.name): Liegt auf diesem Rechner nicht vor. Der Pool nennt dafür einen Ordner "
                    + "außerhalb des Projekte-Ordners (\(ProjectArchive.displayPath(path))) – dorthin holt Relaybox nichts von selbst. "
                    + "Bitte selbst dorthin klonen oder mit „rb projekt add <Pfad>“ neu aufnehmen.", .other)
            }
            let parent = URL(fileURLWithPath: path).deletingLastPathComponent().path
            try? fm.createDirectory(atPath: parent, withIntermediateDirectories: true)
            let cloneArgs = ["-c", "protocol.ext.allow=never", "clone", "--", project.remote, path]
            let clone = runGit(cloneArgs, cwd: parent)
            if clone.cancelled {
                // like after the time limit: git clone removes its half-written folder itself when it is ended
                return result(false, cancelledMessage(project.name), .cancelled)
            }
            if clone.timedOut {
                // git clone removes its half-written folder itself when it is ended (SIGTERM)
                return result(false, timeoutMessage(project.name, "Holen", args: cloneArgs), .other)
            }
            if !clone.ok {
                let reason = errorReason(clone.stderr)
                if !isLoginProblem(clone.stderr), isUnreachable(clone.stderr) {
                    return result(false, unreachableMessage(project.name), .unreachable, techHint: unreachableTechHint(reason))
                }
                let message = "\(project.name): Klonen fehlgeschlagen (\(reason)).",
                    login = isLoginProblem(clone.stderr)
                return result(false, message, login ? .needsLogin : .other, techHint: login ? loginCloneTechHint : nil)
            }
        }

        switch dirtyState(in: path) {
        case .success(let count) where count > 0:
            return result(false, "\(project.name): Offene lokale Änderungen – bitte erst mit `rb park` sichern.", .dirty)
        case .success:
            break
        case .failure(let error):
            return result(false, "\(project.name): Der Zustand des Ordners ließ sich nicht prüfen (\(error.reason)) – nichts geholt.", .other)
        }

        let fetchArgs = ["fetch", "origin", "--prune", "+refs/heads/*:refs/remotes/origin/*", "+refs/relaybox/*:refs/relaybox/*"]
        let fetch = runGit(fetchArgs, cwd: path)
        if fetch.cancelled {
            // git writes the fetched refs only at the end: nothing half-done stays behind
            return result(false, cancelledMessage(project.name), .cancelled)
        }
        if fetch.timedOut {
            return result(false, timeoutMessage(project.name, "Abholen", args: fetchArgs), .other)
        }
        if !fetch.ok {
            let reason = errorReason(fetch.stderr, exitCode: fetch.exitCode)
            if !isLoginProblem(fetch.stderr), isUnreachable(fetch.stderr) {
                return result(false, unreachableMessage(project.name), .unreachable, techHint: unreachableTechHint(reason))
            }
            let message = "\(project.name): Abholen fehlgeschlagen (\(reason)).",
                login = isLoginProblem(fetch.stderr)
            return result(false, message, login ? .needsLogin : .other, techHint: login ? loginTechHint : nil)
        }

        let branch = gitBranch(in: path)
        guard branch != "-", branch != "HEAD" else {
            return result(true, "\(project.name): Losgelöster Stand – nur abgeholt, nichts vorgespult.", .none)
        }

        // A mirror that an older version let into the repository doesn't count as a change (see gitDirtyCount), but a
        // local edit of it would stop the fast-forward: put it back, it is written fresh after every sync anyway.
        if runGit(["ls-files", "--error-unmatch", backlogMirror], cwd: path).ok {
            _ = runGit(["checkout", "--", backlogMirror], cwd: path)
        }

        var notes: [String] = []
        var differs: String?  // the first machine whose parked work couldn't be taken over
        var differingRefs: [String] = []
        // 1. origin/<branch>
        let upstream = runGit(["rev-parse", "--abbrev-ref", "--symbolic-full-name", "@{u}"], cwd: path)
        if upstream.ok {
            let ff = runGit(["merge", "--ff-only", "@{u}"], cwd: path)
            if !ff.ok {
                return result(false, "\(project.name): \(branch) und der Server sind auseinandergelaufen – bitte zusammenführen (nicht vorspulbar).", .diverged)
            }
            switch ownParkState(machine: machine, branch: branch, in: path) {
            case .outdated:
                notes.append("der früher gesicherte Stand dieses Rechners ist überholt; „Stand sichern“ aktualisiert ihn")
            case .unknown:
                notes.append("unter dem Namen „\(machine)“ liegt ein gesicherter Stand, den dieser Ordner nicht kennt – "
                    + "„Stand sichern“ überschreibt ihn nicht (heißen zwei Rechner gleich? Dann einem einen eigenen Namen geben)")
            case .fine:
                break
            }
        } else {
            notes.append("kein Upstream")
        }

        // 2. the newest parked work of this branch from another machine, if it is ahead of us
        let parked = parkedRefs(in: path)
        func finished(_ head: String) -> SyncResult {
            let parts = notes + otherBranchHints(parked, machine: machine, branch: branch, in: path)
            let suffix = parts.isEmpty ? "" : " – " + parts.joined(separator: ", ")
            let look = differingRefs.isEmpty ? nil
                : "ansehen: " + differingRefs.map { "git log HEAD..\($0)" }.joined(separator: "; ")
            return result(true, "\(project.name): \(head)\(suffix).", differs.map { .parkDiffers(machine: $0) } ?? .none,
                          techHint: look)
        }
        for entry in parked where entry.machine != machine && entry.branch == branch {
            // already contained? then nothing to take over
            if runGit(["merge-base", "--is-ancestor", entry.ref, "HEAD"], cwd: path).ok { continue }
            let ff = runGit(["merge", "--ff-only", entry.ref], cwd: path)
            if ff.ok {
                return finished("Stand von \(entry.machine) übernommen (\(branch))")
            }
            // typically that machine parked and then brought the same work to the server as another commit
            // (amend, squash): its next „Stand sichern“ replaces the old parked state
            notes.append("Stand von \(entry.machine) weicht ab – nicht übernommen (dort erneut „Stand sichern“, dann passt es wieder)")
            differingRefs.append(entry.ref)
            if differs == nil { differs = entry.machine }
        }
        return finished("Aktuell (\(branch))")
    }

    enum OwnParkState: Equatable {
        case fine
        /// This machine's own parked state of the branch is left behind: not contained in HEAD, while HEAD is completely
        /// on the server (and the working copy clean) – the work went up as other commits (amend, squash), and other
        /// machines are told the parked state „weicht ab“ until it is parked again.
        case outdated
        /// The ref of this machine's name holds a commit this working copy doesn't know (`knowsParkedCommit`): a
        /// same-named machine, or this machine before its folder was cloned anew. `park` refuses to overwrite it.
        case unknown
    }

    /// How this machine's own parked state of `branch` (as fetched) relates to the working copy. Never pushes anything.
    static func ownParkState(machine: String, branch: String, in dir: String) -> OwnParkState {
        let ref = parkRef(machine: machine, branch: branch)
        let id = runGit(["rev-parse", "--verify", "--quiet", ref + "^{commit}"], cwd: dir)
        let commit = id.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        guard id.ok, !commit.isEmpty,
              !runGit(["merge-base", "--is-ancestor", commit, "HEAD"], cwd: dir).ok else { return .fine }
        guard knowsParkedCommit(commit, branch: branch, in: dir) else { return .unknown }
        let unpushed = runGit(["rev-list", "--count", "@{u}..HEAD"], cwd: dir)
        guard unpushed.ok, unpushed.stdout.trimmingCharacters(in: .whitespacesAndNewlines) == "0" else { return .fine }
        return (try? dirtyState(in: dir).get()) == 0 ? .outdated : .fine
    }

    /// A parked ref as `sync` reads it: newest first, with its commit time.
    struct ParkedRef {
        let ref: String
        let machine: String
        let branch: String
        let committed: Date
    }

    /// Every `refs/relaybox/<machine>/<branch>` of this working copy, newest commit first (older flat refs skipped).
    static func parkedRefs(in dir: String) -> [ParkedRef] {
        let list = runGit(["for-each-ref", "--sort=-committerdate", "--format=%(refname) %(committerdate:unix)", "refs/relaybox/"],
                          cwd: dir)
        guard list.ok else { return [] }
        return list.stdout.split(separator: "\n").compactMap { line in
            // a ref name never holds a space, so the time is what follows the last one
            guard let space = line.lastIndex(of: " ") else { return nil }
            let ref = String(line[..<space])
            guard let parsed = parseParkRef(ref) else { return nil }
            let seconds = TimeInterval(line[line.index(after: space)...]) ?? 0
            return ParkedRef(ref: ref, machine: parsed.machine, branch: parsed.branch, committed: Date(timeIntervalSince1970: seconds))
        }
    }

    /// Why the server couldn't be asked or refused (for `parkedRefs(of:in:)` and `moveParkedRefs`).
    public struct ServerProblem: Error, Equatable, Sendable {
        public let reason: String
    }

    /// The parked states of `machine` on the server: `git ls-remote origin "refs/relaybox/<machine>/*"`, as ref and
    /// commit ID. A project without `origin` has none. Failure: why the server couldn't be asked.
    public static func parkedRefs(of machine: String, in dir: String) -> Result<[(ref: String, sha: String)], ServerProblem> {
        guard !remoteURL(in: dir).isEmpty else { return .success([]) }
        let prefix = "refs/relaybox/\(machine)/"
        let args = ["ls-remote", "origin", prefix + "*"]
        let r = runGit(args, cwd: dir)
        if r.timedOut {
            return .failure(ServerProblem(reason: "der Git-Server hat \(durationText(networkTimeout(for: args) ?? fetchTimeout)) lang nicht geantwortet"))
        }
        guard r.ok else { return .failure(ServerProblem(reason: errorReason(r.stderr, exitCode: r.exitCode))) }
        let refs: [(ref: String, sha: String)] = r.stdout.split(separator: "\n").compactMap { line in
            let cols = line.split(separator: "\t", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            // `*` of ls-remote also matches deeper names: only `<prefix><encoded branch>` is a parked state
            guard cols.count == 2, cols[1].hasPrefix(prefix), parseParkRef(cols[1])?.machine == machine else { return nil }
            return (ref: cols[1], sha: cols[0])
        }
        return .success(refs)
    }

    /// What `moveParkedRefs` did.
    public struct ParkMove: Equatable, Sendable {
        /// States now under the new name.
        public var moved = 0
        /// States under the old name this working copy doesn't know as its own (`knowsParkedCommit`): left there.
        public var notOurs = 0
        /// Of `moved`: states whose old ref the server didn't let go (only on the way without `--atomic`) – they lie under
        /// both names now.
        public var oldKept = 0
        /// Why the server didn't let the first of them go (`errorReason`).
        public var oldKeptReason: String?
    }

    /// The sentence when parked states were moved to `new`, but the server didn't let their refs under `old` go (the
    /// way without `--atomic`). `reason` nil: without git's reason (the app).
    public static func oldParkedRefsKeptMessage(new: String, old: String, reason: String?) -> String {
        "Die gesicherten Stände liegen jetzt unter „\(new)“; die alten unter „\(old)“ ließen sich nicht entfernen"
            + (reason.map { " (\($0))." } ?? ".")
    }

    /// True when git's error output says the server can't do `git push --atomic` (Azure DevOps / TFS: „the receiving end
    /// does not support --atomic push“). Only that message names the option; translations keep its name.
    static func atomicUnsupported(_ stderr: String) -> Bool {
        stderr.contains("--atomic")
    }

    /// Moves the parked states of `old` on the server to the same branch under `new` (`rb rechner`): one atomic push per
    /// ref creates the new ref and deletes the old one; locally the old ref goes, the new one is set. A server without
    /// `--atomic` (Azure DevOps / TFS) gets two pushes instead: first the new ref, then the old one deleted; when the
    /// delete is refused, both stay (`ParkMove.oldKept`, also locally) – nothing is lost. Only states this
    /// working copy knows as its own move – one it doesn't know belongs to a same-named machine (or to this machine
    /// before its folder was cloned anew, RB-10) and stays under `old`, where `sync` treats it like any other machine's.
    /// An existing ref under `new` is never overwritten (the push then fails). Failure: why (states moved until then
    /// stay moved, the rest stays under `old`).
    public static func moveParkedRefs(from old: String, to new: String, in dir: String) -> Result<ParkMove, ServerProblem> {
        let list: [(ref: String, sha: String)]
        switch parkedRefs(of: old, in: dir) {
        case .success(let refs): list = refs
        case .failure(let problem): return .failure(ServerProblem(reason: "Server nicht erreichbar (\(problem.reason))"))
        }
        let oldPrefix = "refs/relaybox/\(old)/"
        var result = ParkMove()
        var atomic = true
        for entry in list {
            guard let branch = parseParkRef(entry.ref)?.branch, knowsParkedCommit(entry.sha, branch: branch, in: dir) else {
                result.notOurs += 1
                continue
            }
            let newRef = "refs/relaybox/\(new)/\(entry.ref.dropFirst(oldPrefix.count))"
            // remembered as parked here, but the object is gone (cleaned up): fetch it, or the push has nothing to send
            if !runGit(["cat-file", "-e", entry.sha + "^{commit}"], cwd: dir).ok {
                let fetch = runGit(["fetch", "origin", entry.ref], cwd: dir)
                if !fetch.ok {
                    let reason = fetch.timedOut ? "keine Antwort vom Git-Server" : errorReason(fetch.stderr, exitCode: fetch.exitCode)
                    return .failure(ServerProblem(reason: "Abholen fehlgeschlagen (\(reason))"))
                }
            }
            func failure(_ push: ShellResult) -> Result<ParkMove, ServerProblem> {
                let reason = push.timedOut ? "keine Antwort vom Git-Server" : errorReason(push.stderr, exitCode: push.exitCode)
                return .failure(ServerProblem(reason: "Übertragen fehlgeschlagen (\(reason))"))
            }
            if atomic {
                let push = runGit(["push", "--atomic", "origin", "\(entry.sha):\(newRef)", ":\(entry.ref)"], cwd: dir)
                if push.ok {
                    _ = runGit(["update-ref", newRef, entry.sha], cwd: dir)
                    _ = runGit(["update-ref", "-d", entry.ref], cwd: dir)
                    result.moved += 1
                    continue
                }
                guard !push.timedOut, !push.cancelled, atomicUnsupported(push.stderr) else { return failure(push) }
                atomic = false  // the same server for every further ref
            }
            // without --atomic: first the new ref (never overwriting another), only then the old one goes
            let create = runGit(["push", "origin", "\(entry.sha):\(newRef)"], cwd: dir)
            guard create.ok else { return failure(create) }
            _ = runGit(["update-ref", newRef, entry.sha], cwd: dir)
            result.moved += 1
            let delete = runGit(["push", "origin", ":\(entry.ref)"], cwd: dir)
            if delete.ok {
                _ = runGit(["update-ref", "-d", entry.ref], cwd: dir)
            } else {
                result.oldKept += 1
                if result.oldKeptReason == nil {
                    result.oldKeptReason = delete.timedOut ? "keine Antwort vom Git-Server"
                        : errorReason(delete.stderr, exitCode: delete.exitCode)
                }
            }
        }
        return .success(result)
    }

    /// Parked work younger than this on another branch is pointed out by `sync` – older work would only be noise
    /// (parked refs are never deleted, and after a squash merge with a deleted branch no other check would ever hit).
    static let otherBranchHintMaxAge: TimeInterval = 14 * 24 * 60 * 60

    /// Hints for parked work of other machines on another branch than `branch`, which neither HEAD nor that branch on
    /// the server contains – `sync` never switches or merges it, but to someone who doesn't program it would look lost.
    static func otherBranchHints(_ parked: [ParkedRef], machine: String, branch: String, in dir: String,
                                 now: Date = Date()) -> [String] {
        let found = parked.filter { entry in
            guard entry.machine != machine, entry.branch != branch,
                  now.timeIntervalSince(entry.committed) < otherBranchHintMaxAge else { return false }
            if runGit(["merge-base", "--is-ancestor", entry.ref, "HEAD"], cwd: dir).ok { return false }
            let server = "refs/remotes/origin/\(entry.branch)"
            if runGit(["rev-parse", "--verify", "--quiet", server], cwd: dir).ok,
               runGit(["merge-base", "--is-ancestor", entry.ref, server], cwd: dir).ok { return false }
            return true
        }
        guard !found.isEmpty else { return [] }
        var hints = found.prefix(3).map { "gesicherte Arbeit von \($0.machine) liegt auf Branch \($0.branch)" }
        if found.count > 3 { hints[hints.count - 1] += " und \(found.count - 3) weitere" }
        hints[hints.count - 1] += " (hier ist \(branch) gewählt)"
        return hints
    }
    #endif
}
