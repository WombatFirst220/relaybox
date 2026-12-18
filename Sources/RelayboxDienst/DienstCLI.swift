import Foundation
import RelayboxCore

/// What a call of `rb-dienst` works with – exchangeable for tests (environment, terminal, programs, clock).
public struct DienstEnvironment: @unchecked Sendable {
    public var environment: [String: String]
    public var io: DienstIO
    public var programs: DienstPrograms
    public var now: () -> Date
    public var stateDir: URL
    /// Waiting in the running dienst (tests: nothing).
    public var sleep: (TimeInterval) -> Void
    /// When the running dienst ends (tests: after a round; the terminal: never – it is ended by a signal).
    public var shouldStop: () -> Bool
    /// Hands the running dienst's clean end to SIGTERM and Ctrl-C (`TerminationSignals`); nil: the signals keep their
    /// usual effect (tests).
    public var onTermination: ((@escaping @Sendable () -> Void) -> Void)?

    public init(environment: [String: String], io: DienstIO, programs: DienstPrograms = DienstPrograms(),
                now: @escaping () -> Date = Date.init, stateDir: URL? = nil,
                sleep: @escaping (TimeInterval) -> Void = { Thread.sleep(forTimeInterval: $0) },
                shouldStop: @escaping () -> Bool = { false },
                onTermination: ((@escaping @Sendable () -> Void) -> Void)? = nil) {
        self.environment = environment
        self.io = io
        self.programs = programs
        self.now = now
        self.stateDir = stateDir ?? RelayboxPaths.stateDir(environment: environment)
        self.sleep = sleep
        self.shouldStop = shouldStop
        self.onTermination = onTermination
    }

    /// This process: its environment and terminal.
    public static var process: DienstEnvironment {
        let environment = ProcessInfo.processInfo.environment
        return DienstEnvironment(environment: environment, io: .terminal(environment: environment),
                                 onTermination: { TerminationSignals.handle($0) })
    }
}

/// The commands of `rb-dienst` – all German, `--help` for each, exit codes as `rb` (0 done, 1 didn't work, 2 wrong call).
public enum DienstCLI {
    public struct Command: Sendable {
        public var words: [String]
        public var usage: String
        public var summary: String
        public var help: [String]
    }

    public static let commands: [Command] = [
        Command(words: ["einrichten"], usage: "rb-dienst einrichten",
                summary: "Dienst auf diesem Server einrichten (Name, Pool, Projekte, Tagesgrenze)",
                help: ["Fragt Name, Pool-Ordner, Daten-Ordner, Projekte, Name und E-Mail für die Commits des Dienstes und",
                       "die Tagesgrenze. Schreibt dienst.conf (Rechte 600) und erzeugt den Zugangscode der Web-Seite.",
                       "Pool-Ordner leer lassen: Betrieb ohne Pool – dann fragt es je Projekt die Adresse des Repos, in dem",
                       "sein gemeinsames Backlog liegt."]),
        Command(words: ["anmelden"], usage: "rb-dienst anmelden [claude|codex|agy|gh]",
                summary: "Eine KI-CLI oder gh auf diesem Server anmelden",
                help: ["Startet die eigene Anmeldung des Programms im Terminal und zeigt danach den Stand.",
                       "Ohne Angabe: der Stand aller Programme."]),
        Command(words: ["pruefen", "prüfen"], usage: "rb-dienst pruefen",
                summary: "Selbsttest ohne KI-Auftrag",
                help: ["Prüft Rechte der Dateien, Pool, git, die KI-CLIs, die Erlaubnis je Projekt, den Zugriff aufs Repo",
                       "und ob der Server Zweige des Dienstes annimmt (legt nichts an)."]),
        Command(words: ["zugangscode"], usage: "rb-dienst zugangscode neu",
                summary: "Neuen Zugangscode für die Web-Seite erzeugen",
                help: ["Schreibt einen neuen Zugangscode und zeigt ihn einmal. Alle Anmeldungen auf der Web-Seite werden ungültig."]),
        Command(words: ["laeufe", "läufe"], usage: "rb-dienst laeufe [<Zahl>|keine|standard]",
                summary: "Tagesgrenze zeigen oder einstellen (Standard 10)",
                help: ["Ohne Angabe: zeigt, wie viele Läufe der Dienst je Tag höchstens beginnt.",
                       "Mit Zahl: stellt die Grenze ein (jede ganze Zahl ab 0; 0 oder „keine“ = keine Grenze,",
                       "„standard“ = 10). Gilt ab dem nächsten Vorhaben – ein Neustart ist nicht nötig."]),
        Command(words: ["status"], usage: "rb-dienst status",
                summary: "Einrichtung und Zustand des Dienstes zeigen",
                help: ["Zeigt Name, Pool, Daten-Ordner, Projekte, Tagesgrenze und ob der Dienst gerade läuft."]),
        Command(words: ["start"], usage: "rb-dienst start",
                summary: "Dienst im Vordergrund starten (läuft, bis er beendet wird)",
                help: ["Baut freigegebene Vorhaben der erlaubten Projekte, eins nach dem anderen: Zweig hochladen und – bei",
                       "bestandener Prüfung auf GitHub – einen Vorschlag zum Übernehmen anlegen. Übernimmt nie selbst.",
                       "Schreibt alle 5 Minuten und bei jedem Schritt ein Lebenszeichen in den Pool."]),
    ]

    static func find(_ word: String) -> Command? {
        commands.first { $0.words.contains(word.lowercased()) }
    }

    public static func run(_ args: [String], env: DienstEnvironment) -> Int32 {
        let io = env.io
        guard let first = args.first else {
            printHelp(io)
            return 0
        }
        let word = first.lowercased()
        if ["--version", "-v", "version"].contains(word) {
            io.line("rb-dienst \(RelayboxVersion.current)")
            return 0
        }
        if ["hilfe", "help", "-h", "--help"].contains(word) {
            printHelp(io)
            return 0
        }
        guard let command = find(word) else {
            io.error("Unbekannter Befehl „\(String(TerminalText.line(first).prefix(40)))“. Übersicht: rb-dienst hilfe")
            return 2
        }
        let rest = Array(args.dropFirst())
        if rest.contains(where: { ["--help", "-h", "hilfe"].contains($0.lowercased()) }) {
            printUsage(command, io)
            return 0
        }
        if let problem = DienstConfig.variableProblem(environment: env.environment) {
            io.error(problem)
            return 2
        }
        if let problem = RelayboxPaths.stateVariableProblem(environment: env.environment) {
            io.error(problem)
            return 2
        }
        guard let url = DienstConfig.url(environment: env.environment) else { return 2 }
        switch command.words[0] {
        case "einrichten": return expectNoArguments(rest, command, io) ?? setUp(url: url, env: env)
        case "anmelden": return signIn(rest, url: url, env: env)
        case "pruefen": return expectNoArguments(rest, command, io) ?? check(url: url, env: env)
        case "zugangscode": return accessCode(rest, url: url, env: env)
        case "laeufe": return runsPerDay(rest, url: url, env: env)
        case "status": return expectNoArguments(rest, command, io) ?? status(url: url, env: env)
        case "start": return expectNoArguments(rest, command, io) ?? start(url: url, env: env)
        default: return 2
        }
    }

    private static func expectNoArguments(_ rest: [String], _ command: Command, _ io: DienstIO) -> Int32? {
        guard let extra = rest.first else { return nil }
        io.error("„\(String(TerminalText.line(extra).prefix(40)))“ passt hier nicht. Aufruf: \(command.usage)")
        return 2
    }

    static func printHelp(_ io: DienstIO) {
        io.line("rb-dienst \(RelayboxVersion.current) – der Relaybox-Dienst (freiwillig, für einen Server deiner Wahl)")
        io.line()
        io.line("Baut freigegebene Vorhaben selbstständig – nur für Projekte, die es ausdrücklich erlauben.")
        io.line("rb und die App bauen nie von selbst; sie geben frei und zeigen den Zustand. Mehr: docs/dienst.md")
        io.line()
        io.line("BEFEHLE")
        let width = commands.map(\.usage.count).max() ?? 0
        for command in commands {
            io.line("  \(command.usage.padding(toLength: width + 2, withPad: " ", startingAt: 0))\(command.summary)")
        }
        io.line("  \("rb-dienst --version".padding(toLength: width + 2, withPad: " ", startingAt: 0))Fassung zeigen")
        io.line()
        io.line("Konfiguration: dienst.conf im Konfigurationsordner (oder RELAYBOX_DIENST_CONFIG, ein absoluter Pfad).")
    }

    static func printUsage(_ command: Command, _ io: DienstIO) {
        io.line("Aufruf: \(command.usage)")
        io.line()
        for line in command.help { io.line(line) }
    }

    /// The configuration in `url`, or the sentence that there is none yet (exit 1).
    private static func loadConfig(_ url: URL, env: DienstEnvironment) -> DienstConfig? {
        if let config = DienstConfig.load(from: url, environment: env.environment) { return config }
        env.io.error("Noch keine Einrichtung gefunden (\(url.path)). Einrichten: rb-dienst einrichten")
        return nil
    }

    // MARK: einrichten

    /// The port the image publishes (`EXPOSE 8787`, compose.yml).
    static let containerPort = 8787

    /// True inside the image of `packaging/dienst/Dockerfile` (`RELAYBOX_DIENST_IM_CONTAINER=ja`).
    static func inContainer(_ environment: [String: String]) -> Bool {
        DienstConfig.yes(environment["RELAYBOX_DIENST_IM_CONTAINER"])
    }

    /// `http://<VPN_ADRESSE>:8787` from `RELAYBOX_DIENST_VPN_ADRESSE` (compose.yml hands `VPN_ADRESSE` in); nil
    /// without one or for something that is no IP address or host name.
    static func containerAddressSuggestion(_ environment: [String: String]) -> String? {
        guard var raw = environment["RELAYBOX_DIENST_VPN_ADRESSE"]?.trimmingCharacters(in: .whitespaces), !raw.isEmpty else {
            return nil
        }
        if raw.hasPrefix("["), raw.hasSuffix("]") { raw = String(raw.dropFirst().dropLast()) }
        let host: String
        if let ip = IPAddress(raw) {
            host = ip.description.contains(":") ? "[\(ip.description)]" : ip.description
        } else {
            // a host name – no port, no IPv6 piece
            guard !raw.contains(":"), let parsed = DienstWeb.hostAndPort(raw) else { return nil }
            host = parsed.host
        }
        return "http://\(host):\(containerPort)"
    }

    static func setUp(url: URL, env: DienstEnvironment) -> Int32 {
        let io = env.io
        let existing = DienstConfig.load(from: url, environment: [:])
        io.line(io.bold("Relaybox-Dienst einrichten"))
        io.dim("Konfiguration: \(url.path)")
        io.line()
        func abort() -> Int32 {
            io.line()
            io.error("Einrichten abgebrochen – es wurde nichts geschrieben.")
            return 1
        }
        // name
        var name = ""
        while name.isEmpty {
            guard let answer = io.ask("Name des Dienstes (z. B. bauserver):", default: existing?.rawName ?? "") else { return abort() }
            if let clean = DienstMarker.validName(answer) {
                if clean != answer { io.dim("Gespeichert wird „\(clean)“ (nur Buchstaben, Ziffern, - _ .).") }
                name = clean
            } else {
                io.line("Bitte einen Namen aus Buchstaben und Ziffern eingeben.")
            }
        }
        // pool – empty: without a pool, only at the shared backlogs in the projects' repositories (RF-66)
        io.dim("Ohne Pool-Ordner (leer lassen) baut der Dienst nur Projekte mit gemeinsamem Backlog im Repo.")
        var pool: String?
        while pool == nil {
            guard let answer = io.ask("Pool-Ordner:", default: existing?.values["POOL"] ?? "") else { return abort() }
            let expanded = RelayboxConfig.expandTilde(answer)
            if answer.trimmingCharacters(in: .whitespaces).isEmpty {
                pool = ""
            } else if PathRules.isAbsolute(expanded), !answer.contains("\""), !answer.contains(where: \.isNewline) {
                pool = answer
            } else {
                io.line("Bitte einen absoluten Pfad eingeben (z. B. /pool) – oder leer lassen für den Betrieb ohne Pool.")
            }
        }
        let withoutPool = (pool ?? "").isEmpty
        // data folder
        let dataDefault = existing?.values["DATEN"]
            ?? env.stateDir.appendingPathComponent("dienst").path
        var data = ""
        while data.isEmpty {
            guard let answer = io.ask("Ordner für Arbeitskopien und Protokolle:", default: dataDefault) else { return abort() }
            let expanded = RelayboxConfig.expandTilde(answer)
            if PathRules.isAbsolute(expanded), !answer.contains("\"") {
                data = answer
            } else {
                io.line("Bitte einen absoluten Pfad eingeben.")
            }
        }
        // projects
        guard let projectsAnswer = io.ask("Projekte, die der Dienst bauen darf (Komma-Liste):",
                                          default: existing?.values["PROJEKTE"] ?? "") else { return abort() }
        let projects = projectsAnswer.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && PoolPath.isSafeComponent($0) && !$0.contains("\"") }
        // without a pool: the repository of each project (its shared backlog lies there)
        var repositories: [(String, String)] = []
        if withoutPool {
            for project in projects {
                var address = ""
                while address.isEmpty {
                    guard let answer = io.ask("Repo-Adresse von \(project) (dort liegt sein gemeinsames Backlog):",
                                              default: existing?.repository(project: project) ?? "") else { return abort() }
                    let clean = answer.trimmingCharacters(in: .whitespaces)
                    if !clean.isEmpty, !clean.hasPrefix("-"), !clean.contains("\""), !clean.contains(where: { $0.isNewline || $0 == " " }) {
                        address = clean
                    } else {
                        io.line("Bitte die Adresse des Repos eingeben (z. B. https://github.com/beispiel/\(project).git).")
                    }
                }
                repositories.append(("PROJEKT.\(project).REPO", address))
            }
        }
        // git identity
        guard let gitName = io.ask("Name für die Commits des Dienstes:",
                                   default: existing?.gitName ?? "Relaybox-Dienst \(name)") else { return abort() }
        io.dim("Nimm die noreply-Adresse deines Kontos beim Git-Server, keine private Adresse.")
        var gitEmail = ""
        while gitEmail.isEmpty {
            guard let answer = io.ask("E-Mail für die Commits des Dienstes:", default: existing?.gitEmail ?? "") else { return abort() }
            if answer.contains("@"), !answer.contains(where: { $0.isWhitespace || $0 == "\"" }) {
                gitEmail = answer
            } else {
                io.line("Bitte eine E-Mail-Adresse eingeben (z. B. die noreply-Adresse deines Kontos).")
            }
        }
        // daily limit – at the end of the input: 10
        var limit: Int?
        while limit == nil {
            guard let answer = io.ask("Wie viele Läufe darf der Dienst höchstens je Tag beginnen?",
                                      default: String(DienstConfig.defaultRunsPerDay)) else {
                limit = DienstConfig.defaultRunsPerDay
                io.line()
                break
            }
            limit = DienstConfig.parseRunsPerDay(answer)
            if limit == nil { io.line("Bitte eine ganze Zahl ab 0 eingeben (0 = keine Grenze).") }
        }
        // in the container (RELAYBOX_DIENST_IM_CONTAINER, set by the image): the page listens on every address and is
        // called under the VPN address compose.yml publishes – without ADRESSE every request would get 421
        var web: [(String, String)] = []
        if Self.inContainer(env.environment) {
            io.dim("Im Container lauscht die Web-Seite auf allen Adressen; erreichbar ist sie nur über die Adresse, "
                + "die compose.yml veröffentlicht.")
            let suggestion = existing?.address ?? Self.containerAddressSuggestion(env.environment) ?? ""
            var address = ""
            while address.isEmpty {
                guard let answer = io.ask("Adresse der Web-Seite, so wie du sie im Browser aufrufst (z. B. http://<VPN-Adresse>:8787):",
                                          default: suggestion) else { return abort() }
                if DienstWeb.origin(answer) != nil, !answer.contains("\""), !answer.contains(where: \.isWhitespace) {
                    address = answer
                } else {
                    io.line("Bitte eine Adresse mit http:// oder https:// eingeben (z. B. http://<VPN-Adresse>:8787).")
                }
            }
            if existing?.values["LAUSCHT"] == nil { web.append(("LAUSCHT", "0.0.0.0:\(Self.containerPort)")) }
            if existing?.values["LAUSCHT_UEBERALL"] == nil { web.append(("LAUSCHT_UEBERALL", "ja")) }
            web.append(("ADRESSE", address))
        }
        let answers: [(String, String)] = [
            ("NAME", name), ("POOL", pool ?? ""), ("DATEN", data), ("PROJEKTE", projects.joined(separator: ",")),
            ("GIT_NAME", gitName.replacingOccurrences(of: "\"", with: "")), ("GIT_EMAIL", gitEmail),
            ("LAEUFE_PRO_TAG", String(limit ?? DienstConfig.defaultRunsPerDay)),
        ] + web + repositories
        do {
            try PrivateFiles.makeFolder(url.deletingLastPathComponent())
            if let raw = try? String(contentsOf: url, encoding: .utf8) {
                var text = raw
                for (key, value) in answers { text = ConfigLines.setting(key, to: value, in: text) }
                try PrivateFiles.replace(url, with: Data(text.utf8))
                try PrivateFiles.setRights(0o600, of: url)
            } else {
                try PrivateFiles.create(url, with: Data(DienstConfig.newFileText(answers).utf8))
            }
            let dataURL = URL(fileURLWithPath: RelayboxConfig.expandTilde(data))
            try PrivateFiles.makeFolder(dataURL)
        } catch {
            io.error("Die Einrichtung ließ sich nicht speichern: \(error.localizedDescription)")
            return 1
        }
        io.line()
        io.ok("Gespeichert: \(url.path)")
        let codeURL = DienstConfig.accessCodeURL(next: url)
        if DienstAccessCode.read(codeURL) == nil {
            do {
                let code = try DienstAccessCode.renew(at: codeURL)
                io.ok("Zugangscode für die Web-Seite (nur jetzt sichtbar): \(code)")
            } catch {
                io.error("Der Zugangscode ließ sich nicht schreiben: \(error.localizedDescription)")
                return 1
            }
        } else {
            io.info("Der Zugangscode der Web-Seite bleibt (neu: rb-dienst zugangscode neu).")
        }
        io.info("Weiter: rb-dienst anmelden <claude|codex|agy|gh> · rb-dienst pruefen · rb-dienst start")
        return 0
    }

    // MARK: anmelden

    static func signIn(_ rest: [String], url: URL, env: DienstEnvironment) -> Int32 {
        let io = env.io
        guard rest.count <= 1 else {
            io.error("Bitte nur ein Programm nennen. Aufruf: rb-dienst anmelden [claude|codex|agy|gh]")
            return 2
        }
        guard let word = rest.first else {
            for program in DienstLoginProgram.allCases { showState(program, env: env) }
            io.info("Anmelden: rb-dienst anmelden <claude|codex|agy|gh>")
            return 0
        }
        guard let program = DienstLoginProgram(rawValue: word.lowercased()) else {
            io.error("„\(String(TerminalText.line(word).prefix(40)))“ kennt der Dienst nicht – möglich sind claude, codex, agy und gh.")
            return 2
        }
        guard let path = env.programs.find(program.rawValue) else {
            io.error("\(program.label) ist auf diesem Server nicht installiert.")
            return 1
        }
        io.info("Anmeldung von \(program.label): \(program.loginCommand)")
        _ = env.programs.runAttached(path, program.loginArguments, FileManager.default.currentDirectoryPath)
        return showState(program, env: env) ? 0 : 1
    }

    /// One line about `program`; true when it is signed in.
    @discardableResult
    private static func showState(_ program: DienstLoginProgram, env: DienstEnvironment) -> Bool {
        switch program.state(programs: env.programs) {
        case .notInstalled:
            env.io.warn("\(program.label) ist nicht installiert.")
            return false
        case .loggedOut(let version):
            env.io.fail("\(program.label)\(version.map { " \($0)" } ?? "") ist nicht angemeldet.")
            return false
        case .loggedIn(let version):
            env.io.ok("\(program.label)\(version.map { " \($0)" } ?? "") ist angemeldet.")
            return true
        }
    }

    // MARK: pruefen

    static func check(url: URL, env: DienstEnvironment) -> Int32 {
        guard let config = loadConfig(url, env: env) else { return 1 }
        let io = env.io
        io.line(io.bold("Relaybox-Dienst prüfen") + (config.name.map { " – „\($0)“" } ?? ""))
        let lines = DienstCheck.run(configURL: url, config: config, programs: env.programs, stateDir: env.stateDir)
        for line in lines {
            switch line.mark {
            case .ok: io.ok(line.text)
            case .fail: io.fail(line.text)
            case .warn: io.warn(line.text)
            }
        }
        return lines.contains { $0.mark == .fail } ? 1 : 0
    }

    // MARK: zugangscode neu

    static func accessCode(_ rest: [String], url: URL, env: DienstEnvironment) -> Int32 {
        guard rest.count == 1, rest[0].lowercased() == "neu" else {
            env.io.error("Aufruf: rb-dienst zugangscode neu")
            return 2
        }
        do {
            let code = try DienstAccessCode.renew(at: DienstConfig.accessCodeURL(next: url))
            env.io.ok("Neuer Zugangscode für die Web-Seite (nur jetzt sichtbar): \(code)")
            env.io.info("Alle Anmeldungen auf der Web-Seite sind damit ungültig.")
            return 0
        } catch {
            env.io.error("Der Zugangscode ließ sich nicht schreiben: \(error.localizedDescription)")
            return 1
        }
    }

    // MARK: laeufe

    static func runsPerDay(_ rest: [String], url: URL, env: DienstEnvironment) -> Int32 {
        let io = env.io
        guard rest.count <= 1 else {
            io.error("Aufruf: rb-dienst laeufe [<Zahl>|keine|standard]")
            return 2
        }
        guard let input = rest.first else {
            guard let config = loadConfig(url, env: env) else { return 1 }
            io.line(runsPerDayLine(config, env: env))
            if let problem = config.runsPerDayProblem {
                io.warn("LAEUFE_PRO_TAG ist keine ganze Zahl ab 0 („\(String(TerminalText.line(problem).prefix(40)))“) – es gilt 10.")
            }
            return 0
        }
        guard let limit = DienstConfig.parseRunsPerDay(input) else {
            let shown = String(TerminalText.line(input).prefix(40))
            io.error("„\(shown)“ ist keine Zahl von Läufen – bitte eine ganze Zahl ab 0 angeben (0 oder „keine“ = keine Grenze, „standard“ = 10).")
            return 2
        }
        guard let config = loadConfig(url, env: env) else { return 1 }
        do {
            try DienstConfig.setRunsPerDay(limit, in: url)
        } catch {
            io.error("Die Tagesgrenze ließ sich nicht speichern: \(error.localizedDescription)")
            return 1
        }
        let who = config.name.map { "„\($0)“" } ?? "Der Dienst"
        let isDefault = input.trimmingCharacters(in: .whitespaces).lowercased() == "standard"
        if limit == 0 {
            io.line("Gespeichert: \(who) baut ohne Tagesgrenze.")
            io.warn("Ohne Grenze baut der Dienst jedes freigegebene Vorhaben – die Kosten eines Laufs begrenzt dann nur KOSTEN_MAX_USD (falls gesetzt).")
        } else {
            io.line("Gespeichert: \(who) beginnt höchstens \(limit) Läufe je Tag\(isDefault ? " (Standard)" : "").")
        }
        io.dim("Gilt ab dem nächsten Vorhaben – ein Neustart ist nicht nötig.")
        return 0
    }

    /// „Läufe je Tag: höchstens 10 (heute begonnen: 3).“ / „Läufe je Tag: keine Grenze (heute begonnen: 3).“ – the
    /// count from the journal of the running dienst (`DATEN/laeufe.json`).
    static func runsPerDayLine(_ config: DienstConfig, env: DienstEnvironment) -> String {
        var today = 0
        if let data = config.dataDir, PathRules.isAbsolute(data) {
            today = DienstJournal(data: URL(fileURLWithPath: data)).runsToday(now: env.now())
        }
        return "Läufe je Tag: \(DienstConfig.runsPerDayWords(config.runsPerDay)) (heute begonnen: \(today))."
    }

    // MARK: status

    static func status(url: URL, env: DienstEnvironment) -> Int32 {
        guard let config = loadConfig(url, env: env) else { return 1 }
        let io = env.io
        io.line(io.bold("Relaybox-Dienst") + (config.name.map { " „\($0)“" } ?? " (ohne Namen – rb-dienst einrichten)"))
        io.info("Konfiguration: \(url.path)")
        io.info(config.withoutPool ? "Pool-Ordner: keiner – Betrieb ohne Pool (Projekte aus PROJEKT.<Name>.REPO)"
                    : "Pool-Ordner: \(config.pool ?? "")")
        io.info("Daten-Ordner: \(config.dataDir ?? "nicht eingetragen")")
        let projects = config.projects.map(TerminalText.line)
        io.info("Projekte: \(projects.isEmpty ? "keine eingetragen" : projects.joined(separator: ", "))")
        io.info(runsPerDayLine(config, env: env))
        io.info(runningLine(config, env: env))
        return 0
    }

    /// Whether the dienst runs here (its lock is held) and what its sign of life in the pool says.
    static func runningLine(_ config: DienstConfig, env: DienstEnvironment) -> String {
        var here = false
        if let data = config.dataDir {
            let lockURL = URL(fileURLWithPath: data).appendingPathComponent(DienstDaemon.lockFileName)
            if FileManager.default.fileExists(atPath: lockURL.path) {
                if let lock = try? FileLock.tryAcquire(lockURL) { lock.release() } else { here = true }
            }
        }
        var beat = ""
        let poolPath = config.pool ?? config.dataDir.map { DienstWithoutPool.poolFolder(data: URL(fileURLWithPath: $0)).path }
        if let name = config.name, let path = poolPath,
           let status = (try? TaskPool(poolPath: path, machineName: name, stateDir: env.stateDir).dienstStatuses())?
            .first(where: { $0.name == name }), let heartbeat = status.heartbeat {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "de_DE")
            formatter.dateFormat = "dd.MM. HH:mm"
            beat = " (letztes Lebenszeichen \(formatter.string(from: heartbeat)))"
        }
        return here ? "Läuft auf diesem Server\(beat)." : "Läuft gerade nicht auf diesem Server\(beat)."
    }

    // MARK: start

    /// Starts the web page of the running dienst (RF-61); nil when it can't start – the dienst builds on without it.
    static func startWeb(config: DienstConfig, configURL: URL, daemon: DienstDaemon, io: DienstIO) -> HTTPServer? {
        let listen: DienstWebSetup.Listen
        switch DienstWebSetup.listen(config) {
        case .success(let value): listen = value
        case .failure(let problem):
            io.warn(problem.sentence)
            return nil
        }
        for entry in IPNetwork.parseList(config.allowedNetworks).invalid {
            io.warn(DienstWebSetup.invalidNetworkSentence(entry))
        }
        if let problem = DienstWebSetup.addressProblem(config) { io.warn(problem) }
        if IPNetwork.parseList(config.allowedNetworks).networks.isEmpty {
            io.warn("In ERLAUBTE_NETZE steht kein Netz – die Web-Seite weist jeden ab.")
        }
        let settings = DienstWebSetup.settings(config: config, configURL: configURL, data: daemon.data, name: daemon.name,
                                               listen: listen)
        let accessLog = AccessLogFile(data: daemon.data)
        let web = DienstWeb(settings: settings, site: DienstSite.of(daemon), log: { io.warn($0) },
                            accessLog: { accessLog.append($0) })
        do {
            let server = try HTTPServer.start(host: listen.host, port: listen.port,
                                              admit: { peer in web.admit(peer, now: Date()) }) { parsed, peer in
                web.respond(parsed, from: peer, now: Date())
            }
            web.setListenPort(server.port)
            let shown = DienstWebSetup.Listen(host: listen.host, port: server.port).display
            io.info("Web-Seite: http://\(shown)" + (config.address.map { " (aufgerufen als \(TerminalText.line($0)))" } ?? ""))
            return server
        } catch let problem as HTTPServer.StartError {
            io.warn("Die Web-Seite startet nicht: \(problem.sentence)")
            return nil
        } catch {
            io.warn("Die Web-Seite startet nicht: \(error.localizedDescription)")
            return nil
        }
    }

    static func start(url: URL, env: DienstEnvironment) -> Int32 {
        guard let config = loadConfig(url, env: env) else { return 1 }
        let io = env.io
        switch DienstDaemon.prepare(configURL: url, config: config, programs: env.programs, stateDir: env.stateDir, now: env.now(),
                                    environment: env.environment) {
        case .failure(let problem):
            io.error(problem.message)
            return 1
        case .success(let daemon):
            defer { daemon.stop() }
            // SIGTERM (service manager, docker stop) and Ctrl-C: stop the AI, keep the intermediate state, end with 0
            env.onTermination? { daemon.terminate() }
            io.ok("Relaybox-Dienst „\(daemon.name)“ läuft " + (daemon.withoutPool ? "ohne Pool (gemeinsame Backlogs in den Repos)"
                : "(Pool \(config.pool ?? ""))") + ". Beenden: Strg-C")
            let web = startWeb(config: config, configURL: url, daemon: daemon, io: io)
            defer { web?.stop() }
            daemon.run(now: env.now, sleep: env.sleep, shouldStop: env.shouldStop, log: { io.warn($0) })
            if daemon.isTerminating { io.ok("Relaybox-Dienst „\(daemon.name)“ beendet.") }
            return 0
        }
    }
}
