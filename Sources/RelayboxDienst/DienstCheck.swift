import Foundation
import RelayboxCore

/// One line of `rb-dienst pruefen`: `✓`, `✗` or `!` and one sentence.
public struct DienstCheckLine: Equatable, Sendable {
    public enum Mark: Equatable, Sendable { case ok, fail, warn }
    public var mark: Mark
    public var text: String

    public init(_ mark: Mark, _ text: String) {
        self.mark = mark
        self.text = text
    }
}

/// The self-test of `rb-dienst pruefen` – without any task for an AI: rights of the files, git identity, daily limit,
/// pool, git, the CLIs (installed, signed in, version), the permission of each project (both sides), access to its
/// repository and whether the server takes branches of the dienst (`git push --dry-run`, creates nothing).
public enum DienstCheck {
    /// The branch the upload probe names – never created (`--dry-run`).
    public static let probeRef = "refs/heads/relaybox/dienst/probe"
    /// The last address the web page turned away, written by the web page (`DATEN/abgewiesen`, one line).
    public static let rejectedFileName = "abgewiesen"

    public static func run(configURL: URL, config: DienstConfig, programs: DienstPrograms,
                           stateDir: URL = RelayboxPaths.stateDir) -> [DienstCheckLine] {
        var lines = rights(configURL: configURL)
        lines += settings(config)
        lines += dataFolder(config)
        if config.withoutPool {
            lines.append(DienstCheckLine(.ok, "Betrieb ohne Pool: Die Projekte kommen aus PROJEKT.<Name>.REPO, ihre Vorhaben "
                + "aus dem gemeinsamen Backlog im Repo."))
            lines += tools(programs: programs)
            lines += projectsWithoutPool(config, programs: programs, stateDir: stateDir)
        } else {
            let poolLines = pool(config, stateDir: stateDir)
            lines += poolLines.lines
            lines += tools(programs: programs)
            lines += projects(config, pool: poolLines.pool, programs: programs)
        }
        if let rejected = lastRejected(config) {
            lines.append(DienstCheckLine(.warn, "Zuletzt abgewiesen: \(rejected) (nicht in ERLAUBTE_NETZE)"))
        }
        return lines
    }

    // MARK: Rights

    static func rights(configURL: URL) -> [DienstCheckLine] {
        var lines: [DienstCheckLine] = []
        let folder = configURL.deletingLastPathComponent()
        let code = DienstConfig.accessCodeURL(next: configURL)
        lines.append(fileRights(configURL, name: DienstConfig.fileName))
        if FileManager.default.fileExists(atPath: code.path) {
            lines.append(fileRights(code, name: DienstConfig.accessCodeFileName))
        } else {
            lines.append(DienstCheckLine(.fail, "Es gibt noch keinen Zugangscode für die Web-Seite. Erzeugen: rb-dienst zugangscode neu"))
        }
        if let rights = PrivateFiles.rights(folder) {
            if rights == 0o700 {
                lines.append(DienstCheckLine(.ok, "Der Ordner der Konfiguration ist nur für den Dienst zugänglich (Rechte 700)."))
            } else {
                lines.append(DienstCheckLine(.fail, "Der Ordner der Konfiguration ist für andere offen (Rechte "
                    + "\(PrivateFiles.rightsText(rights)), erwartet 700). Beheben: chmod 700 \(folder.path)"))
            }
        }
        return lines
    }

    private static func fileRights(_ url: URL, name: String) -> DienstCheckLine {
        guard let rights = PrivateFiles.rights(url) else {
            return DienstCheckLine(.fail, "\(name) lässt sich nicht ansehen (\(url.path)).")
        }
        if rights == 0o600 { return DienstCheckLine(.ok, "\(name) ist nur für den Dienst lesbar (Rechte 600).") }
        let what = rights & 0o077 != 0 ? "ist für andere lesbar" : "hat ungewöhnliche Rechte"
        return DienstCheckLine(.fail, "\(name) \(what) (Rechte \(PrivateFiles.rightsText(rights)), erwartet 600). "
            + "Beheben: chmod 600 \(url.path)")
    }

    // MARK: Settings

    static func settings(_ config: DienstConfig) -> [DienstCheckLine] {
        var lines: [DienstCheckLine] = []
        if let name = config.name {
            lines.append(DienstCheckLine(.ok, "Name des Dienstes: „\(name)“"))
        } else {
            lines.append(DienstCheckLine(.fail, "Der Relaybox-Dienst braucht einen Namen. Einrichten: rb-dienst einrichten"))
        }
        if config.gitName == nil || config.gitEmail == nil {
            lines.append(DienstCheckLine(.fail, "Für die Commits des Dienstes fehlt GIT_NAME oder GIT_EMAIL (rb-dienst einrichten)."))
        } else {
            lines.append(DienstCheckLine(.ok, "Commits des Dienstes: \(TerminalText.line(config.gitName ?? "")) "
                + "<\(TerminalText.line(config.gitEmail ?? ""))>"))
        }
        if let problem = config.runsPerDayProblem {
            lines.append(DienstCheckLine(.fail, "LAEUFE_PRO_TAG ist keine ganze Zahl ab 0 („\(String(TerminalText.line(problem).prefix(40)))“) "
                + "– es gilt \(DienstConfig.defaultRunsPerDay). Beheben: rb-dienst laeufe <Zahl>"))
        } else if config.runsPerDay == 0 {
            lines.append(DienstCheckLine(.warn, "Für Läufe je Tag ist keine Grenze gesetzt (ändern: rb-dienst laeufe <Zahl>)."))
        } else {
            lines.append(DienstCheckLine(.ok, "Höchstens \(config.runsPerDay) Läufe je Tag."))
        }
        lines += web(config)
        return lines
    }

    /// The web page: where it listens (only on this computer unless `LAUSCHT_UEBERALL="ja"`) and whether every entry
    /// of `ERLAUBTE_NETZE` is a network.
    static func web(_ config: DienstConfig) -> [DienstCheckLine] {
        var lines: [DienstCheckLine] = []
        switch DienstWebSetup.listen(config) {
        case .success(let listen):
            lines.append(DienstCheckLine(.ok, "Die Web-Seite lauscht auf \(listen.display)."))
            if IPAddress(listen.host)?.isUnspecified == true, config.address == nil {
                // called under the VPN address, every request would get 421
                lines.append(DienstCheckLine(.warn, "Die Web-Seite lauscht auf allen Adressen, aber ADRESSE ist leer – unter der "
                    + "VPN-Adresse aufgerufen, weist sie jede Anfrage ab. Eintragen: ADRESSE=\"http://<VPN-Adresse>:\(listen.port)\" "
                    + "(oder rb-dienst einrichten)."))
            }
        case .failure(let problem):
            lines.append(DienstCheckLine(.fail, problem.sentence))
        }
        if let problem = DienstWebSetup.addressProblem(config) {
            lines.append(DienstCheckLine(.fail, problem))
        }
        let networks = IPNetwork.parseList(config.allowedNetworks)
        for entry in networks.invalid {
            lines.append(DienstCheckLine(.fail, DienstWebSetup.invalidNetworkSentence(entry)))
        }
        if networks.networks.isEmpty {
            lines.append(DienstCheckLine(.fail, "In ERLAUBTE_NETZE steht kein Netz – die Web-Seite weist jeden ab."))
        }
        return lines
    }

    static func dataFolder(_ config: DienstConfig) -> [DienstCheckLine] {
        guard let data = config.dataDir else {
            return [DienstCheckLine(.fail, "Für Arbeitskopien und Protokolle ist kein Ordner eingetragen (DATEN). Einrichten: rb-dienst einrichten")]
        }
        guard PathRules.isAbsolute(data) else {
            return [DienstCheckLine(.fail, "DATEN muss ein absoluter Pfad sein (eingetragen: „\(TerminalText.line(data))“).")]
        }
        let url = URL(fileURLWithPath: data)
        do {
            try PrivateFiles.makeFolder(url)
            let probe = url.appendingPathComponent(".pruefen-\(UUID().uuidString)")
            try Data().write(to: probe)
            try? FileManager.default.removeItem(at: probe)
            return [DienstCheckLine(.ok, "Daten-Ordner ist beschreibbar (\(data)).")]
        } catch {
            return [DienstCheckLine(.fail, "In den Daten-Ordner lässt sich nicht schreiben (\(data)): \(error.localizedDescription)")]
        }
    }

    // MARK: Pool

    static func pool(_ config: DienstConfig, stateDir: URL) -> (lines: [DienstCheckLine], pool: TaskPool?) {
        guard let path = config.pool else {
            return ([DienstCheckLine(.fail, "Es ist kein Pool-Ordner eingetragen (POOL). Einrichten: rb-dienst einrichten")], nil)
        }
        let root = URL(fileURLWithPath: path)
        do {
            guard try PoolFile.folderExists(root) else {
                return ([DienstCheckLine(.fail, "Pool-Ordner nicht gefunden: \(path) – ist der Sync-Ordner auf diesem Server eingerichtet?")], nil)
            }
            try PoolFile.probe(root)
        } catch {
            return ([DienstCheckLine(.fail, "Der Pool-Ordner ist nicht lesbar (\(path)): \(error.localizedDescription)")], nil)
        }
        let pool = TaskPool(poolPath: path, machineName: config.name ?? "rb-dienst", stateDir: stateDir)
        guard let name = config.name else {
            return ([DienstCheckLine(.ok, "Pool-Ordner ist lesbar (\(path)).")], pool)
        }
        let dir = root.appendingPathComponent(DienstStatus.folderName).appendingPathComponent(name)
        let probe = dir.appendingPathComponent(".pruefen")
        do {
            if let problem = pool.writeProblem() { throw DienstFileError.unusableLocation(problem) }
            try PoolFile.makeFolder(dir, root: root)
            try PoolFile.write(Data(), to: probe, root: root)
            _ = try? PoolFile.remove(probe, root: root)
            return ([DienstCheckLine(.ok, "Pool-Ordner ist lesbar und beschreibbar (\(path)).")], pool)
        } catch {
            return ([DienstCheckLine(.fail, "In den Pool-Ordner lässt sich nicht schreiben (\(path)): \(error.localizedDescription)")], pool)
        }
    }

    // MARK: Programs

    static func tools(programs: DienstPrograms) -> [DienstCheckLine] {
        var lines: [DienstCheckLine] = []
        if let git = programs.run("git", ["--version"], timeout: 20), git.ok {
            let version = DienstLoginProgram.versionWords(git.stdout).map { " \($0)" } ?? ""
            lines.append(DienstCheckLine(.ok, "git\(version) ist installiert."))
        } else {
            lines.append(DienstCheckLine(.fail, "git fehlt – bitte über die Paketverwaltung installieren."))
        }
        for program in DienstLoginProgram.allCases {
            switch program.state(programs: programs) {
            case .notInstalled:
                lines.append(DienstCheckLine(.warn, "\(program.label) ist nicht installiert."))
            case .loggedOut(let version):
                lines.append(DienstCheckLine(.fail, "\(program.label)\(version.map { " \($0)" } ?? "") ist nicht angemeldet. "
                    + "Anmelden: rb-dienst anmelden \(program.rawValue)"))
            case .loggedIn(let version):
                lines.append(DienstCheckLine(.ok, "\(program.label)\(version.map { " \($0)" } ?? "") ist angemeldet."))
            }
        }
        return lines
    }

    // MARK: Projects

    static func projects(_ config: DienstConfig, pool: TaskPool?, programs: DienstPrograms) -> [DienstCheckLine] {
        var lines: [DienstCheckLine] = []
        let listed = config.projects
        if listed.isEmpty {
            lines.append(DienstCheckLine(.warn, "In PROJEKTE ist noch kein Projekt eingetragen – der Dienst baut nichts."))
        }
        guard let pool, let name = config.name else { return lines }
        let entries = pool.loadProjects()
        for project in listed {
            let shown = TerminalText.line(project)
            guard let entry = entries.first(where: { $0.name == project }) else {
                lines.append(DienstCheckLine(.fail, "\(shown): steht nicht in der Projektliste des Pools."))
                continue
            }
            do {
                let permission = try pool.dienstPermission(project: project)
                if permission.isAllowed(name) {
                    lines.append(DienstCheckLine(.ok, "\(shown): Bauen ist auf beiden Seiten erlaubt."))
                } else {
                    lines.append(DienstCheckLine(.fail, "\(shown): Das Projekt erlaubt „\(name)“ das Bauen nicht "
                        + "(in Relaybox: rb -p \(shown) dienst erlauben \(name))."))
                }
            } catch {
                lines.append(DienstCheckLine(.fail, "\(shown): Die Erlaubnis (dienst.json) lässt sich nicht lesen – \(error.localizedDescription)"))
            }
            lines += repository(entry, config: config, programs: programs)
        }
        // allowed in the pool, but not listed on the server
        for entry in entries where !listed.contains(entry.name) {
            guard let permission = try? pool.dienstPermission(project: entry.name), permission.isAllowed(name) else { continue }
            lines.append(DienstCheckLine(.warn, "\(TerminalText.line(entry.name)) erlaubt „\(name)“ das Bauen, steht aber nicht in PROJEKTE."))
        }
        return lines
    }

    /// Without a pool (RF-66): per project of `PROJEKTE` the address from `dienst.conf`, access to the repository, the
    /// backlog branch on the server and – when the dienst already fetched it (`DATEN/pool`) – the permission in its
    /// `dienst.json`. Fetches nothing and makes nothing.
    static func projectsWithoutPool(_ config: DienstConfig, programs: DienstPrograms, stateDir: URL) -> [DienstCheckLine] {
        var lines: [DienstCheckLine] = []
        if config.projects.isEmpty {
            lines.append(DienstCheckLine(.warn, "In PROJEKTE ist noch kein Projekt eingetragen – der Dienst baut nichts."))
        }
        let local = config.dataDir.flatMap { data -> TaskPool? in
            guard PathRules.isAbsolute(data), let name = config.name else { return nil }
            let folder = DienstWithoutPool.poolFolder(data: URL(fileURLWithPath: data))
            guard FileManager.default.fileExists(atPath: folder.path) else { return nil }
            return TaskPool(poolPath: folder.path, machineName: name, stateDir: stateDir)
        }
        for project in config.projects {
            let shown = TerminalText.line(project)
            if let problem = DienstWithoutPool.configProblem(project: project, config: config) {
                lines.append(DienstCheckLine(.fail, "\(shown): \(problem)"))
                continue
            }
            let remote = config.repository(project: project) ?? ""
            let access = repository(ProjectEntry(name: project, remote: remote), config: config, programs: programs)
            lines += access
            guard !access.contains(where: { $0.mark == .fail && $0.text.contains("Kein Zugriff") }) else { continue }
            let branch = config.backlogBranch(project: project)
            if let listing = programs.run("git", ["ls-remote", "--heads", "--", remote, "refs/heads/\(branch)"], timeout: 30),
               listing.ok {
                if listing.stdout.contains("refs/heads/\(branch)") {
                    lines.append(DienstCheckLine(.ok, "\(shown): Das gemeinsame Backlog (Zweig \(TerminalText.line(branch))) liegt auf dem Server."))
                } else {
                    lines.append(DienstCheckLine(.fail, "\(shown): Auf dem Server gibt es kein gemeinsames Backlog (Zweig "
                        + "\(TerminalText.line(branch))) – in Relaybox: rb projekt backlog \(shown) gemeinsam"))
                    continue
                }
            }
            guard let local, let name = config.name,
                  FileManager.default.fileExists(atPath: SharedBacklog.copyDir(project: project, stateDir: stateDir).path) else {
                lines.append(DienstCheckLine(.warn, "\(shown): Die Erlaubnis (dienst.json) liest der Dienst, sobald er das Backlog "
                    + "beim Start geholt hat."))
                continue
            }
            do {
                if try local.dienstPermission(project: project).isAllowed(name) {
                    lines.append(DienstCheckLine(.ok, "\(shown): Bauen ist auf beiden Seiten erlaubt (Stand des letzten Abgleichs)."))
                } else {
                    lines.append(DienstCheckLine(.fail, "\(shown): Das Projekt erlaubt „\(name)“ das Bauen nicht "
                        + "(in Relaybox: rb dienst erlauben \(name) -p \(shown))."))
                }
            } catch {
                lines.append(DienstCheckLine(.fail, "\(shown): Die Erlaubnis (dienst.json) lässt sich nicht lesen – \(error.localizedDescription)"))
            }
        }
        return lines
    }

    /// Access to the project's repository (`git ls-remote`) and the upload probe.
    static func repository(_ entry: ProjectEntry, config: DienstConfig, programs: DienstPrograms) -> [DienstCheckLine] {
        let shown = TerminalText.line(entry.name)
        let remote = entry.remote.trimmingCharacters(in: .whitespaces)
        guard !remote.isEmpty else {
            return [DienstCheckLine(.fail, "\(shown): Für das Projekt ist keine Repo-Adresse eingetragen.")]
        }
        guard !remote.hasPrefix("-") else {
            return [DienstCheckLine(.fail, "\(shown): Die Repo-Adresse des Projekts ist ungültig.")]
        }
        guard let listing = programs.run("git", ["ls-remote", "--heads", remote], timeout: 30) else { return [] }
        guard listing.ok, !listing.timedOut else {
            let reason = listing.timedOut ? "keine Antwort in 30 Sekunden" : gitReason(listing.stderr)
            return [DienstCheckLine(.fail, "\(shown): Kein Zugriff auf das Repo (\(reason)).")]
        }
        var lines = [DienstCheckLine(.ok, "\(shown): Zugriff auf das Repo klappt.")]
        switch pushProbe(remote: remote, workingCopy: workingCopy(entry.name, config: config), programs: programs) {
        case .success:
            lines.append(DienstCheckLine(.ok, "\(shown): Hochladen ist erlaubt."))
        case .failure(let reason):
            lines.append(DienstCheckLine(.fail, "\(shown): Der Server nimmt Zweige des Dienstes nicht an (\(reason.reason))."))
        }
        lines.append(DienstCheckLine(.warn, "\(shown): Ob der Standardzweig geschützt ist, kann der Dienst nicht sehen – bitte am Server prüfen."))
        return lines
    }

    /// `DATEN/arbeit/<Projekt>` when it is a git working copy.
    static func workingCopy(_ project: String, config: DienstConfig) -> URL? {
        guard let data = config.dataDir, PoolPath.isSafeComponent(project) else { return nil }
        let folder = URL(fileURLWithPath: data).appendingPathComponent("arbeit").appendingPathComponent(project)
        return FileManager.default.fileExists(atPath: folder.appendingPathComponent(".git").path) ? folder : nil
    }

    struct ProbeFailure: Error, Equatable {
        var reason: String
    }

    /// `git push --dry-run origin HEAD:refs/heads/relaybox/dienst/probe` – in the working copy, or in a throwaway
    /// repository with one empty commit whose `origin` is `remote`. Creates nothing on the server (with `--dry-run`
    /// git asks the server for its refs and whether it may upload – where the server checks the right to write, e.g.
    /// GitHub over HTTPS – but sends nothing; hooks on the server don't run).
    static func pushProbe(remote: String, workingCopy: URL?, programs: DienstPrograms) -> Result<Void, ProbeFailure> {
        let fm = FileManager.default
        var throwaway: URL?
        defer { if let throwaway { try? fm.removeItem(at: throwaway) } }
        let folder: URL
        if let workingCopy {
            folder = workingCopy
        } else {
            let temp = fm.temporaryDirectory.appendingPathComponent("rb-dienst-probe-\(UUID().uuidString)")
            throwaway = temp
            do { try fm.createDirectory(at: temp, withIntermediateDirectories: true) } catch {
                return .failure(ProbeFailure(reason: "kein Platz für die Probe: \(error.localizedDescription)"))
            }
            let identity = ["-c", "user.name=Relaybox-Dienst", "-c", "user.email=probe@relaybox.invalid"]
            let steps: [[String]] = [["init", "-q"], identity + ["commit", "-q", "--allow-empty", "-m", "probe"],
                                     ["remote", "add", "origin", remote]]
            for step in steps {
                guard let result = programs.run("git", step, cwd: temp.path, timeout: 20), result.ok else {
                    return .failure(ProbeFailure(reason: "die Probe ließ sich nicht vorbereiten"))
                }
            }
            folder = temp
        }
        guard let push = programs.run("git", ["push", "--dry-run", "--porcelain", "origin", "HEAD:\(probeRef)"],
                                      cwd: folder.path, timeout: 30) else {
            return .failure(ProbeFailure(reason: "git fehlt"))
        }
        if push.timedOut { return .failure(ProbeFailure(reason: "keine Antwort in 30 Sekunden")) }
        if push.ok, !push.stdout.contains("[rejected]"), !push.stdout.contains("[remote rejected]") { return .success(()) }
        let reason = gitReason(push.stderr + "\n" + push.stdout)
        return .failure(ProbeFailure(reason: reason))
    }

    /// The first telling line of git's error output, without „fatal:“/„error:“/„remote:“ and without git's standard
    /// advice; at most 120 characters.
    static func gitReason(_ output: String) -> String {
        let skip = ["please make sure", "and the repository exists", "to ", "!", "done"]
        for raw in output.split(whereSeparator: \.isNewline) {
            var line = TerminalText.line(String(raw)).trimmingCharacters(in: .whitespaces)
            for prefix in ["fatal:", "error:", "remote:", "ERROR:"] where line.hasPrefix(prefix) {
                line = String(line.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
            }
            let lower = line.lowercased()
            if line.isEmpty || skip.contains(where: { lower.hasPrefix($0) }) { continue }
            return line.count > 120 ? String(line.prefix(119)) + "…" : line
        }
        return "ohne Begründung"
    }

    static func lastRejected(_ config: DienstConfig) -> String? {
        guard let data = config.dataDir else { return nil }
        let url = URL(fileURLWithPath: data).appendingPathComponent(rejectedFileName)
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        let line = TerminalText.line(text.split(whereSeparator: \.isNewline).last.map(String.init) ?? "")
            .trimmingCharacters(in: .whitespaces)
        return line.isEmpty ? nil : String(line.prefix(64))
    }
}
