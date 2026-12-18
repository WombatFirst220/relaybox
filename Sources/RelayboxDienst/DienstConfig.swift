import Foundation
import RelayboxCore

/// The local configuration of the Relaybox-Dienst – never in the pool: `<Konfigurationsordner>/dienst.conf` (or the
/// file `RELAYBOX_DIENST_CONFIG` names, an absolute path), the same format as `rb`'s `config` (`KEY="value"`), rights
/// 0600, its folder 0700. Next to it the access code of the web page (`zugangscode`, 0600).
///
/// Read once at the start of the dienst; only the daily limit (`LAEUFE_PRO_TAG`) is read again while it runs
/// (`DienstRunLimit`). Written only by `rb-dienst einrichten` (whole keys) and `setRunsPerDay` (that one line) – every
/// other line, comment and the order stay as they are.
public struct DienstConfig: Equatable, Sendable {
    public static let fileName = "dienst.conf"
    public static let accessCodeFileName = "zugangscode"
    public static let variable = "RELAYBOX_DIENST_CONFIG"

    /// The daily limit when the file says nothing (or something that is no such number): 10 (answer of the owner, F-8).
    public static let defaultRunsPerDay = 10
    /// The largest daily limit a user can set (six digits) – no limit of Relaybox's own, only a technical one.
    public static let maxRunsPerDay = 999_999
    public static let defaultListen = "127.0.0.1:8787"
    public static let defaultNetworks = ["127.0.0.0/8", "::1", "100.64.0.0/10", "fd7a:115c:a1e0::/48"]

    /// The values as they stand in the file (the last line of a key wins, as in `rb`'s `config`).
    public var values: [String: String]
    /// `RELAYBOX_POOL` of the environment – it wins over `POOL`, as for `rb`.
    public var poolOverride: String?

    public init(values: [String: String] = [:], poolOverride: String? = nil) {
        self.values = values
        self.poolOverride = poolOverride
    }

    // MARK: Where

    /// `RELAYBOX_DIENST_CONFIG` (an absolute path; `~` is expanded) or `<Konfigurationsordner>/dienst.conf`. A value that
    /// is set but no absolute path never falls back to the real file: nil – nothing is read or written
    /// (`variableProblem`).
    public static func url(environment: [String: String]) -> URL? {
        if let raw = environment[variable] {
            let path = PathRules.expandTilde(raw.trimmingCharacters(in: .whitespaces),
                                             home: RelayboxPaths.home(environment: environment))
            return PathRules.isAbsolute(path) ? URL(fileURLWithPath: path) : nil
        }
        return RelayboxPaths.configDir(environment: environment).appendingPathComponent(fileName)
    }

    /// Why `RELAYBOX_DIENST_CONFIG` can't be used (set, but no absolute path), or nil.
    public static func variableProblem(environment: [String: String]) -> String? {
        guard let raw = environment[variable], url(environment: environment) == nil else { return nil }
        return "\(variable) muss ein absoluter Pfad sein (gesetzt: „\(TerminalText.line(raw))“) – sonst ohne die Variable starten."
    }

    /// The access code of the web page: `zugangscode` next to `dienst.conf`.
    public static func accessCodeURL(next config: URL) -> URL {
        config.deletingLastPathComponent().appendingPathComponent(accessCodeFileName)
    }

    // MARK: Reading

    /// The configuration in `url`; nil when there is no file (or it can't be read as text).
    public static func load(from url: URL, environment: [String: String]) -> DienstConfig? {
        guard let data = try? Data(contentsOf: url), let text = String(data: data, encoding: .utf8) else { return nil }
        return parse(text, environment: environment)
    }

    /// The configuration in `text`, with `RELAYBOX_POOL` of `environment` laid over `POOL`.
    public static func parse(_ text: String, environment: [String: String] = [:]) -> DienstConfig {
        var values: [String: String] = [:]
        for line in ConfigLines(text).lines {
            if let entry = ConfigLines.parse(line) { values[entry.key] = entry.value }
        }
        return DienstConfig(values: values, poolOverride: environment["RELAYBOX_POOL"])
    }

    private func value(_ key: String) -> String? {
        guard let raw = values[key]?.trimmingCharacters(in: .whitespaces), !raw.isEmpty else { return nil }
        return raw
    }

    /// `NAME` as it stands in markers and file names (`DienstMarker.validName`); nil when missing or unusable. Required –
    /// a container's host name is random.
    public var name: String? { value("NAME").flatMap(DienstMarker.validName) }

    /// `NAME` as written (also when it isn't usable).
    public var rawName: String? { value("NAME") }

    /// The pool: `RELAYBOX_POOL`, else `POOL` (`~` expanded); nil when neither is set.
    public var pool: String? {
        if let poolOverride, !poolOverride.trimmingCharacters(in: .whitespaces).isEmpty {
            return RelayboxConfig.expandTilde(poolOverride.trimmingCharacters(in: .whitespaces))
        }
        return value("POOL").map(RelayboxConfig.expandTilde)
    }

    /// `DATEN` – working copies, logs, the journal (`~` expanded); nil when not set.
    public var dataDir: String? { value("DATEN").map(RelayboxConfig.expandTilde) }

    /// `PROJEKTE` – only these projects does the dienst build (the server's half of the permission). Empty entries go.
    public var projects: [String] {
        (value("PROJEKTE") ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    public var listen: String { value("LAUSCHT") ?? Self.defaultListen }
    public var listenEverywhere: Bool { Self.yes(value("LAUSCHT_UEBERALL")) }
    public var address: String? { value("ADRESSE") }
    /// `ERLAUBTE_NETZE`; without the line the default networks. A line left empty on purpose means no network (the web
    /// page turns everyone away – `rb-dienst pruefen` says so), never the defaults.
    public var allowedNetworks: [String] {
        guard let raw = values["ERLAUBTE_NETZE"] else { return Self.defaultNetworks }
        return raw.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    public var buildMinutes: Int { positive("ZEIT_BAUEN_MIN", 60) }
    public var reviewMinutes: Int { positive("ZEIT_PRUEFEN_MIN", 20) }
    public var deployMinutes: Int { positive("ZEIT_AUSLIEFERN_MIN", 15) }
    /// The time limit of the documenting AI after a passed review (RF-97).
    public var docMinutes: Int { positive("ZEIT_DOKU_MIN", 15) }
    public var settleSeconds: Int { nonNegative("SETZZEIT_SEK", 30) }
    public var reworkRounds: Int { nonNegative("NACHBESSERN", 1) }

    /// `KOSTEN_MAX_USD` – only `claude` takes it (`--max-budget-usd`); nil when not set or no positive number.
    public var maxCostUSD: Double? {
        guard let raw = value("KOSTEN_MAX_USD"), let number = Double(raw), number > 0, number.isFinite else { return nil }
        return number
    }

    public var gitName: String? { value("GIT_NAME") }
    public var gitEmail: String? { value("GIT_EMAIL") }
    /// `UNBELEGTE_KI="ja"` – AIs whose unattended build call isn't confirmed in a real run may build anyway.
    public var allowUnverifiedAI: Bool { Self.yes(value("UNBELEGTE_KI")) }

    /// `MODELLE_ERLAUBT` – the models the dienst may hand an AI (comma list, exact names); empty: any. The server's half
    /// for the models: `dienst.json` can be written by anyone who may write the project's backlog.
    public var allowedModels: [String] {
        (value("MODELLE_ERLAUBT") ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    /// Whether `model` may run here: always without a list, and always without a model (the AI's own default – the
    /// server's sign-in decides that one); else only a name in the list.
    public func allowsModel(_ model: ModelName?) -> Bool {
        let allowed = allowedModels
        guard let model, !allowed.isEmpty else { return true }
        return allowed.contains(model.value)
    }

    /// `PROJEKT.<Name>.AUSLIEFERN` – the deploy command of a project; only ever here, never in the pool.
    public func deployCommand(project: String) -> String? { value("PROJEKT.\(project).AUSLIEFERN") }

    /// True when `POOL` is empty (and `RELAYBOX_POOL` isn't set): the dienst runs without a pool, only at the shared
    /// backlogs in the projects' repositories (RF-66, `DienstWithoutPool`).
    public var withoutPool: Bool { pool == nil }

    /// `PROJEKT.<Name>.REPO` – without a pool the address of the project's repository (its shared backlog lies there).
    public func repository(project: String) -> String? { value("PROJEKT.\(project).REPO") }

    /// `PROJEKT.<Name>.ZWEIG` – without a pool the branch of the shared backlog (default `relaybox/backlog`).
    public func backlogBranch(project: String) -> String {
        value("PROJEKT.\(project).ZWEIG") ?? BacklogSetting.defaultBranch
    }

    /// The daily limit in force: `LAEUFE_PRO_TAG` when it is a whole number from 0 to 999 999 (0 = none), otherwise 10
    /// – missing, empty or anything else (changed by hand) is never „no limit“.
    public var runsPerDay: Int { Self.runsPerDay(fromLine: values["LAEUFE_PRO_TAG"]) }

    /// The value of `LAEUFE_PRO_TAG` when it is set but no such number (then 10 applies), else nil.
    public var runsPerDayProblem: String? {
        guard let raw = values["LAEUFE_PRO_TAG"], !raw.trimmingCharacters(in: .whitespaces).isEmpty,
              Self.parseNumber(raw) == nil else { return nil }
        return raw
    }

    /// The limit for the raw value of the line (nil: no line).
    static func runsPerDay(fromLine raw: String?) -> Int {
        guard let raw, let number = parseNumber(raw) else { return defaultRunsPerDay }
        return number
    }

    private func positive(_ key: String, _ fallback: Int) -> Int {
        guard let raw = value(key), let number = Int(raw), number > 0 else { return fallback }
        return number
    }

    private func nonNegative(_ key: String, _ fallback: Int) -> Int {
        guard let raw = value(key), let number = Int(raw), number >= 0 else { return fallback }
        return number
    }

    static func yes(_ raw: String?) -> Bool {
        ["ja", "yes", "true", "1", "an"].contains((raw ?? "").lowercased())
    }

    // MARK: The daily limit

    /// What a user typed for the daily limit (`rb-dienst laeufe`, the web page, `einrichten`): only digits, at most six,
    /// blanks around it don't matter; `keine` → 0, `standard` → 10. nil for anything else (`-1`, `1.5`, `zehn`,
    /// `1000000`, empty).
    public static func parseRunsPerDay(_ input: String) -> Int? {
        let word = input.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if word == "keine" { return 0 }
        if word == "standard" { return defaultRunsPerDay }
        return parseNumber(word)
    }

    /// Only digits, one to six of them.
    static func parseNumber(_ raw: String) -> Int? {
        let digits = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...6).contains(digits.count), digits.unicodeScalars.allSatisfy({ ("0"..."9").contains($0) }) else { return nil }
        return Int(digits)
    }

    /// The daily limit for a sentence: „höchstens 10“ or „keine Grenze“.
    public static func runsPerDayWords(_ limit: Int) -> String {
        limit == 0 ? "keine Grenze" : "höchstens \(limit)"
    }

    /// Writes `LAEUFE_PRO_TAG="<limit>"` into the file at `url` – only this one line: every other line, comment and the
    /// order stay byte for byte; a comment after the value on the same line stays; without the line it is appended.
    /// Written atomically; the rights of the file stay as they were (0600). Throws when the file can't be read or
    /// written – a missing file is not created here.
    public static func setRunsPerDay(_ limit: Int, in url: URL) throws {
        guard (0...maxRunsPerDay).contains(limit) else { throw DienstFileError.invalidValue }
        let data = try Data(contentsOf: url)
        guard let text = String(data: data, encoding: .utf8) else { throw DienstFileError.notText(url.path) }
        let changed = ConfigLines.setting("LAEUFE_PRO_TAG", to: String(limit), in: text)
        try PrivateFiles.replace(url, with: Data(changed.utf8))
    }

    // MARK: Writing (einrichten)

    /// The text of a new `dienst.conf` with the values from `einrichten` and every other key at its default, each with a
    /// comment line above it.
    static func newFileText(_ answers: [(String, String)]) -> String {
        let given = Dictionary(answers, uniquingKeysWith: { _, new in new })
        var lines = ["# Relaybox-Dienst – lokale Konfiguration dieses Servers (nie im Pool oder Repo).",
                     "# Ändern: diese Datei bearbeiten (Rechte 600) oder rb-dienst einrichten / rb-dienst laeufe.", ""]
        for entry in template {
            if !entry.comment.isEmpty, lines.last != "" { lines.append("") }
            lines.append(contentsOf: entry.comment.map { "# \($0)" })
            lines.append(ConfigLines.line(entry.key, given[entry.key] ?? entry.value))
        }
        // answers beyond the template (`PROJEKT.<Name>.REPO` without a pool), in the order given
        let known = Set(template.map(\.key))
        let extra = answers.filter { !known.contains($0.0) }
        if !extra.isEmpty {
            lines.append("")
            lines.append("# Repo je Projekt (Betrieb ohne Pool – dort liegt das gemeinsame Backlog).")
            lines.append(contentsOf: extra.map { ConfigLines.line($0.0, $0.1) })
        }
        lines.append("")
        lines.append("# Auslieferungs-Befehl je Projekt (nur hier, nie im Pool), z. B.:")
        lines.append("# PROJEKT.wetterstation.AUSLIEFERN=\"./deploy.sh staging\"")
        lines.append("")
        lines.append("# Ohne Pool (POOL leer): Repo je Projekt, dort liegt sein gemeinsames Backlog, z. B.:")
        lines.append("# PROJEKT.wetterstation.REPO=\"https://github.com/beispiel/wetterstation.git\"")
        lines.append("# PROJEKT.wetterstation.ZWEIG=\"relaybox/backlog\"")
        return lines.joined(separator: "\n") + "\n"
    }

    /// Every key of `dienst.conf` with its default and the comment above it.
    static let template: [(key: String, value: String, comment: [String])] = [
        ("NAME", "", ["Name des Dienstes in Markern und im Pool (Pflicht)."]),
        ("POOL", "", ["Pool-Ordner (wie bei rb; RELAYBOX_POOL überschreibt ihn). Leer: Betrieb ohne Pool, nur mit",
                       "gemeinsamen Backlogs in den Repos der Projekte (PROJEKT.<Name>.REPO, siehe unten)."]),
        ("DATEN", "", ["Arbeitskopien, Protokolle und Lauf-Tagebuch."]),
        ("PROJEKTE", "", ["Nur diese Projekte baut der Dienst (Komma-Liste). Das Projekt muss es zusätzlich erlauben."]),
        ("LAUSCHT", defaultListen, ["Adresse und Port der Web-Seite."]),
        ("LAUSCHT_UEBERALL", "nein", ["\"ja\" erlaubt 0.0.0.0 (Docker; den Port dann nur auf der VPN-Adresse veröffentlichen)."]),
        ("ADRESSE", "", ["Adresse, unter der die Web-Seite aufgerufen wird (z. B. https://bauserver.example.ts.net)."]),
        ("ERLAUBTE_NETZE", defaultNetworks.joined(separator: ","), ["Nur aus diesen Netzen nimmt die Web-Seite Anfragen an."]),
        ("ZEIT_BAUEN_MIN", "60", ["Zeitgrenzen in Minuten."]),
        ("ZEIT_PRUEFEN_MIN", "20", []),
        ("ZEIT_DOKU_MIN", "15", []),
        ("ZEIT_AUSLIEFERN_MIN", "15", []),
        ("SETZZEIT_SEK", "30", ["So lange wartet der Dienst nach dem Belegen, ob jemand anderes schneller war."]),
        ("NACHBESSERN", "1", ["Nachbesser-Runden nach „Zurückgegeben“."]),
        ("LAEUFE_PRO_TAG", String(defaultRunsPerDay),
         ["Höchstens so viele begonnene Läufe je Tag – jede ganze Zahl ab 0, 0 = keine Grenze; fehlt die Zeile: 10.",
          "Auch: rb-dienst laeufe <Zahl> oder die Seite „Dienst“ der Web-Seite – gilt ohne Neustart."]),
        ("KOSTEN_MAX_USD", "", ["Optional, nur claude: Obergrenze der Kosten je Lauf in USD."]),
        ("GIT_NAME", "", ["Name an den Commits des Dienstes (Pflicht)."]),
        ("GIT_EMAIL", "", ["E-Mail an den Commits des Dienstes (Pflicht) – die noreply-Adresse des Kontos, keine private."]),
        ("UNBELEGTE_KI", "nein", ["\"ja\": auch KIs bauen lassen, deren Bau-Aufruf noch nicht im echten Lauf belegt ist."]),
        ("MODELLE_ERLAUBT", "", ["Nur diese Modelle darf der Dienst einer KI mitgeben (Komma-Liste, genaue Namen); leer = jedes.",
                                 "Ohne eingestelltes Modell läuft die KI mit ihrem eigenen Standard."]),
    ]
}

/// Problems with the files of the dienst on this server.
public enum DienstFileError: LocalizedError, Equatable {
    case invalidValue
    case notText(String)
    case unusableLocation(String)

    public var errorDescription: String? {
        switch self {
        case .invalidValue: "Dieser Wert passt nicht in die Konfiguration."
        case .notText(let path): "\(path) ist keine Textdatei."
        case .unusableLocation(let why): why
        }
    }
}

/// The lines of `dienst.conf`, kept exactly as they are (line ends included), so that changing one key leaves every
/// other byte as it was.
struct ConfigLines {
    /// Each line with its own line end (`\n`, `\r\n`, or none at the end of the file).
    var raw: [(text: String, end: String)]

    init(_ text: String) {
        raw = []
        var current = ""
        var scalars = Array(text.unicodeScalars)[...]
        while let scalar = scalars.popFirst() {
            if scalar == "\r", scalars.first == "\n" {
                scalars.removeFirst()
                raw.append((current, "\r\n"))
                current = ""
            } else if scalar == "\n" || scalar == "\r" {
                raw.append((current, String(scalar)))
                current = ""
            } else {
                current.unicodeScalars.append(scalar)
            }
        }
        if !current.isEmpty { raw.append((current, "")) }
    }

    var lines: [String] { raw.map(\.text) }

    var text: String { raw.map { $0.text + $0.end }.joined() }

    /// `KEY="value"` (or `KEY=value`, `KEY='value'`), a comment after the value (`  # …`) allowed – nil for empty lines,
    /// comments and lines without `=`. `rest` is everything after the value (blanks and the comment).
    static func parse(_ line: String) -> (key: String, value: String, valueRange: Range<String.Index>)? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty || trimmed.hasPrefix("#") { return nil }
        guard let eq = line.firstIndex(of: "=") else { return nil }
        let key = line[..<eq].trimmingCharacters(in: .whitespaces)
        guard !key.isEmpty else { return nil }
        var start = line.index(after: eq)
        while start < line.endIndex, line[start] == " " || line[start] == "\t" { start = line.index(after: start) }
        guard start < line.endIndex else { return (key, "", start..<start) }
        let first = line[start]
        if first == "\"" || first == "'" {
            let inner = line.index(after: start)
            if let close = line[inner...].firstIndex(of: first) {
                return (key, String(line[inner..<close]), start..<line.index(after: close))
            }
        }
        // unquoted: up to a comment that follows a blank
        var end = line.endIndex
        var i = start
        while i < line.endIndex {
            if line[i] == "#", i > start, line[line.index(before: i)] == " " || line[line.index(before: i)] == "\t" {
                end = line.index(before: i)
                break
            }
            i = line.index(after: i)
        }
        var valueEnd = end
        while valueEnd > start, line[line.index(before: valueEnd)] == " " || line[line.index(before: valueEnd)] == "\t" {
            valueEnd = line.index(before: valueEnd)
        }
        return (key, String(line[start..<valueEnd]), start..<valueEnd)
    }

    /// `KEY="value"`.
    static func line(_ key: String, _ value: String) -> String { "\(key)=\"\(value)\"" }

    /// `text` with every line of `key` set to `value` (only the value is replaced – what stands before and after it
    /// stays); without such a line, `KEY="value"` is appended (after a line end, if the file doesn't end with one).
    static func setting(_ key: String, to value: String, in text: String) -> String {
        var lines = ConfigLines(text)
        var found = false
        for index in lines.raw.indices {
            let line = lines.raw[index].text
            guard let entry = parse(line), entry.key == key else { continue }
            found = true
            lines.raw[index].text = line.replacingCharacters(in: entry.valueRange, with: "\"\(value)\"")
        }
        if !found {
            if let last = lines.raw.indices.last, lines.raw[last].end.isEmpty { lines.raw[last].end = "\n" }
            lines.raw.append((Self.line(key, value), "\n"))
        }
        return lines.text
    }
}

/// Files of the dienst that others must not read (`dienst.conf`, `zugangscode`) and their folder.
public enum PrivateFiles {
    /// The rights of `url` as three octal digits („600“); nil when it can't be looked at.
    public static func rights(_ url: URL) -> Int? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              let number = attributes[.posixPermissions] as? NSNumber else { return nil }
        return number.intValue & 0o777
    }

    public static func rightsText(_ rights: Int) -> String { String(rights, radix: 8) }

    public static func setRights(_ rights: Int, of url: URL) throws {
        try FileManager.default.setAttributes([.posixPermissions: NSNumber(value: rights)], ofItemAtPath: url.path)
    }

    /// Creates `folder` (with parents) when missing and gives it the rights 0700 when it was created here.
    public static func makeFolder(_ folder: URL) throws {
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: folder.path, isDirectory: &isDir), isDir.boolValue { return }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: NSNumber(value: 0o700)])
        try setRights(0o700, of: folder)
    }

    /// Writes a new private file (rights 0600), atomically.
    public static func create(_ url: URL, with data: Data) throws {
        try PoolFile.writeAtomically(data, to: url)
        try setRights(0o600, of: url)
    }

    /// Replaces the content of `url` atomically and keeps its rights (0600 when they can't be read).
    public static func replace(_ url: URL, with data: Data) throws {
        let before = rights(url) ?? 0o600
        try PoolFile.writeAtomically(data, to: url)
        try setRights(before, of: url)
    }
}
