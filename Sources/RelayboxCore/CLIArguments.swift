import Foundation

/// A wrong call of `rb`: the message (without the leading „✗“) says what is missing or wrong. Shown on stderr,
/// exit code 2 – nothing is started or created.
public struct UsageError: Error, Equatable, Sendable {
    public let message: String
    public init(_ message: String) { self.message = message }
}

/// Pure parsing helpers for the arguments of `rb` – no I/O, so they can be tested directly.
public enum CLIArguments {
    /// The AIs a `--mit`/`--entwickelt-mit` may name, as listed in error messages.
    public static let driveNames = DriveKind.allCases.map(\.cliSlug).joined(separator: ", ")

    /// The AI named after `flag` (e.g. `--mit codex`).
    /// - Flag not given: `nil`.
    /// - Flag last, or followed by another option (`-…`): „Nach --mit fehlt die KI.“
    /// - Unknown name: „Unbekannte KI „quatsch“ bei --mit.“
    /// Aliases (`gpt`, `gemini`, …) are accepted as in `DriveKind.fromCLI`.
    public static func driveFlag(_ flag: String, in args: [String]) -> Result<DriveKind?, UsageError> {
        // after `--` everything is text (`rb bild -- "--mit Farbe"`)
        let options = args.prefix { $0 != endOfOptions }
        guard let idx = options.firstIndex(of: flag) else { return .success(nil) }
        guard idx + 1 < options.endIndex, !options[idx + 1].hasPrefix("-") else {
            return .failure(UsageError("Nach \(flag) fehlt die KI. Erlaubt: \(driveNames)."))
        }
        let raw = options[idx + 1]
        guard let kind = DriveKind.fromCLI(raw) else {
            return .failure(UsageError("Unbekannte KI „\(raw)“ bei \(flag). Erlaubt: \(driveNames)."))
        }
        return .success(kind)
    }

    /// The model named after `flag` (`rb start V-1 --modell opus`), for this one call.
    /// - Flag not given: `nil`.
    /// - Flag last, or followed by another option: „Nach --modell fehlt der Modellname.“
    /// - A name of the wrong form: the sentence of `ModelName.problem`.
    public static func modelFlag(_ flag: String, in args: [String]) -> Result<ModelName?, UsageError> {
        let options = args.prefix { $0 != endOfOptions }
        guard let idx = options.firstIndex(of: flag) else { return .success(nil) }
        guard idx + 1 < options.endIndex, !looksLikeOption(options[idx + 1]) else {
            return .failure(UsageError("Nach \(flag) fehlt der Modellname."))
        }
        let raw = options[idx + 1]
        guard let model = ModelName(raw) else { return .failure(UsageError(ModelName.problem(raw) ?? "")) }
        return .success(model)
    }

    /// The design AIs a `--mit` of `rb design`/`rb bild` may name, as listed in error messages.
    public static let designDriveNames = DesignDrive.allCases.map(\.cliSlug).joined(separator: ", ")

    /// The design AI named after `flag` (`rb design V-3 --mit claude-design`).
    /// - Flag not given: `nil`.
    /// - Flag last, or followed by another option: „Nach --mit fehlt die Design-KI.“
    /// - Claude Code itself or Copilot: the design rule says they are locked.
    /// - Unknown name: „Unbekannte Design-KI „x“.“
    public static func designFlag(_ flag: String, in args: [String]) -> Result<DesignDrive?, UsageError> {
        let options = args.prefix { $0 != endOfOptions }
        guard let idx = options.firstIndex(of: flag) else { return .success(nil) }
        guard idx + 1 < options.endIndex, !options[idx + 1].hasPrefix("-") else {
            return .failure(UsageError("Nach \(flag) fehlt die Design-KI. Erlaubt: \(designDriveNames)."))
        }
        let raw = options[idx + 1]
        if let design = DesignDrive.fromCLI(raw) { return .success(design) }
        if let kind = DriveKind.fromCLI(raw) { return .failure(UsageError(designRule(kind))) }
        return .failure(UsageError(unknownDesignDrive(raw)))
    }

    /// The design rule for an AI that may not design (Claude Code itself, Copilot).
    public static func designRule(_ kind: DriveKind) -> String {
        "Design-Regel: \(kind.label) ist für Design und Bilder gesperrt. Erlaubt: codex (GPT), agy (Gemini) oder claude-design (Claude Design)."
    }

    public static func unknownDesignDrive(_ raw: String) -> String {
        "Unbekannte Design-KI „\(raw)“. Erlaubt: \(designDriveNames)."
    }

    /// The value after `flag` (e.g. `--projekte ~/code`), before a `--`. Flag not given: `nil`. Flag last, or
    /// followed by another option: „Nach --projekte fehlt <what>.“
    public static func optionValue(_ flag: String, in args: [String], what: String) -> Result<String?, UsageError> {
        let options = args.prefix { $0 != endOfOptions }
        guard let idx = options.firstIndex(of: flag) else { return .success(nil) }
        guard idx + 1 < options.endIndex, !looksLikeOption(options[idx + 1]) else {
            return .failure(UsageError("Nach \(flag) fehlt \(what)."))
        }
        return .success(options[idx + 1])
    }

    /// Title and description of `rb neu "Titel" [-d "Text"] [--bug]`: the words that aren't `-d`/`--details` and its
    /// value (or `--bug`) form the title. `-d`/`--details` as the last word (no text after it) is an error.
    /// After `--` every word belongs to the title (`rb neu -- "-x"`).
    public static func titleAndDetails(_ args: [String]) -> Result<(title: String, details: String), UsageError> {
        var details = ""
        var titleParts: [String] = []
        var i = 0
        while i < args.count {
            if args[i] == endOfOptions {
                titleParts += args[(i + 1)...]
                break
            }
            if args[i] == "--bug" {
                i += 1
            } else if args[i] == "-d" || args[i] == "--details" {
                guard i + 1 < args.count else {
                    return .failure(UsageError("Nach \(args[i]) fehlt der Beschreibungstext, z. B.: rb neu \"Titel\" -d \"Text\""))
                }
                details = args[i + 1]
                i += 2
            } else {
                titleParts.append(args[i])
                i += 1
            }
        }
        return .success((titleParts.joined(separator: " "), details))
    }

    /// `-p`/`--projekt` without a name after it (last argument).
    public static func missingProjectName(after flag: String) -> UsageError {
        UsageError("Nach \(flag) fehlt der Projektname, z. B.: rb -p <Projekt> ideen")
    }

    // MARK: - Options

    /// Ends the options of a command: everything after it is text, even `--help` or `-x`.
    public static let endOfOptions = "--"

    /// Whether a word is meant as an option: `-x` or `--wort` – a dash followed by a letter. A lone „-“ or „–“,
    /// numbers like „-10“ and a quoted text of several words („-Fehler beim Login“) are text.
    public static func looksLikeOption(_ word: String) -> Bool {
        guard !word.contains(where: \.isWhitespace) else { return false }
        let chars = Array(word)
        if chars.count >= 3, chars[0] == "-", chars[1] == "-" { return chars[2].isLetter }
        return chars.count >= 2 && chars[0] == "-" && chars[1].isLetter
    }

    /// What a command call asks for once its options are checked.
    public enum OptionCheck: Equatable, Sendable {
        /// `--help`/`-h` somewhere before `--`: show the command's usage, nothing else.
        case help
        /// Only options the command knows: go on.
        case proceed
    }

    /// Checks the words after a command (`typed`, as the user wrote it) against the options `command` knows.
    /// The value after a value option (`-d "Text"`, `--mit codex`) is never checked; `--` ends the options.
    public static func checkOptions(_ args: [String], for command: CLICommand, typed: String) -> Result<OptionCheck, UsageError> {
        var unknown: String?
        var i = 0
        while i < args.count {
            let word = args[i]
            if word == endOfOptions { break }
            if word == "--help" || word == "-h" { return .success(.help) }
            if command.valueOptions.contains(word) {
                i += 2
                continue
            }
            if looksLikeOption(word), !command.options.contains(word), unknown == nil { unknown = word }
            i += 1
        }
        if let unknown {
            return .failure(UsageError("Unbekannte Option „\(TerminalText.line(unknown))“ für rb \(typed). Hilfe: rb \(typed) --help"))
        }
        return .success(.proceed)
    }

    /// The words that aren't options: value options take their value with them, everything after `--` counts.
    /// Words with a dash that aren't options („-10“, „-“) stay.
    public static func positionals(_ args: [String], valueOptions: Set<String> = []) -> [String] {
        var out: [String] = []
        var i = 0
        while i < args.count {
            let word = args[i]
            if word == endOfOptions {
                out += args[(i + 1)...]
                break
            }
            if valueOptions.contains(word) { i += 2; continue }
            if !looksLikeOption(word) { out.append(word) }
            i += 1
        }
        return out
    }

    /// Whether `option` is given before a `--`.
    public static func has(_ option: String, in args: [String]) -> Bool {
        has(anyOf: [option], in: args)
    }

    /// Whether one of `options` is given before a `--`.
    public static func has(anyOf options: Set<String>, in args: [String]) -> Bool {
        args.prefix { $0 != endOfOptions }.contains { options.contains($0) }
    }

    /// Which projects `rb sync`/`rb park` work on (`args`: the words after the command).
    /// - `--alle`/`-a`: all, also inside a project folder and before a `-p` the cockpit put in front.
    /// - a project name: that one; together with `--alle` that's an error.
    /// - nothing: the project of `-p` or of the current folder (`scopedByFolder` when it's the folder's), else all.
    /// `project` nil means all projects.
    public static func syncScope(_ args: [String], explicitProject: String?, folderProject: String?)
        -> Result<(project: String?, scopedByFolder: Bool), UsageError> {
        let all = has(anyOf: ["--alle", "-a"], in: args)
        let named = positionals(args).first
        if all {
            guard named == nil else { return .failure(UsageError("Entweder ein Projekt nennen oder --alle.")) }
            return .success((nil, false))
        }
        if let named { return .success((named, false)) }
        if let explicitProject { return .success((explicitProject, false)) }
        return .success((folderProject, folderProject != nil))
    }

    /// `rb WETTER ideen`: the first word names a project and more words follow – the call that was meant
    /// (`rb -p <Projekt> …`), ready to copy. `typed` is everything after `rb`, as typed.
    public static func projectFirstHint(typed: [String], project: String) -> String {
        let line = (["rb"] + typed).joined(separator: " ")
        let meant = (["rb", "-p", ItemAmbiguity.word(project)] + typed.dropFirst().map(ItemAmbiguity.word))
        return "„\(line)“ gibt es so nicht. Meintest du: \(meant.joined(separator: " "))"
    }

    // MARK: - Which calls carry the shared backlogs afterwards (RF-23b)

    /// Whether a call of `rb` (`args`: after `-p <Projekt>` was taken out) only reads: it never goes on the network
    /// for a shared backlog – `ideen`, `show`, `status`, `hilfe`, `version`, `archiv`, showing settings
    /// (`antriebe` without `setzen`/`modell`, `projekt` without a switch, `pool`/`rechner` without a change, `dienst` and
    /// `dienst zeigen`, `doku` and `doku zeigen`),
    /// `kriterium <V-Nr>` without a change, and every `--help`. The cockpit (no words) isn't a reading call.
    public static func isReadOnly(_ args: [String]) -> Bool {
        guard let first = args.first?.lowercased() else { return false }
        if ["hilfe", "help", "-h", "--help", "version", "--version", "-v"].contains(first) { return true }
        guard let command = CLICommands.find(first) else { return false }
        let rest = Array(args.dropFirst())
        if has(anyOf: ["--help", "-h"], in: rest) { return true }
        let words = positionals(rest, valueOptions: command.valueOptions).map { $0.lowercased() }
        switch command.name {
        case "ideen", "show", "status", "archiv", "update", "verbrauch":
            return true
        case "kriterium", "uebergabe":
            return words.count <= 1
        case "antriebe":
            return words.first.map { $0 == "modelle" } ?? true
        case "projekt":
            guard let sub = words.first else { return true }
            if sub == "list" { return true }
            guard sub == "backlog" else { return false }
            return !words.dropFirst().contains { backlogMode($0) != nil } && !has(anyOf: ["--wiederherstellen", "--neu-verbinden"], in: rest)
        case "pool":
            return words.isEmpty
        case "kategorie":
            return words.isEmpty || ["liste", "list", "zeigen", "show"].contains(words[0])
        case "rechner":
            return words.isEmpty
        case "meldungen":
            return words.isEmpty || words[0] == "test"
        case "dienst":
            return words.isEmpty || ["zeigen", "show", "liste", "list"].contains(words[0])
        case "doku":
            // the overview and showing a file only read; writing leaves a note, `ordner` writes beside the project
            return words.isEmpty || ["zeigen", "show"].contains(words[0])
        default:
            return false
        }
    }

    /// Whether `rb` carries what waits in the shared backlogs once the call is done (RF-23b): every command that may
    /// change items – not reading calls (`isReadOnly`), not `sync`/`park`, `rb projekt` and `rb kategorie` (they carry
    /// themselves or change no items), not the settings of this machine (`pool`, `rechner`, `install`, `update`) and not the
    /// cockpit or a word that is no command.
    public static func carriesBacklogAfterwards(_ args: [String]) -> Bool {
        guard let first = args.first, let command = CLICommands.find(first), !isReadOnly(args) else { return false }
        switch command.name {
        case "sync", "park", "projekt", "kategorie", "pool", "rechner", "install", "update", "meldungen": return false
        default: return true
        }
    }

    /// What `rb projekt backlog …` asks for (RF-23a).
    public struct BacklogCall: Equatable, Sendable {
        public enum Mode: Equatable, Sendable {
            /// show where the backlog lies (one project, or all with `project` nil)
            case show
            /// into the project's repository (`gemeinsam`)
            case shared
            /// back into the own pool (`privat`)
            case `private`
        }
        /// The project as typed (or the one of `-p`); nil: all (only for `show`).
        public var project: String?
        public var mode: Mode
        /// `--zweig <Name>` (only with `gemeinsam`).
        public var branch: String?
        /// `--wiederherstellen`: upload the copy as the branch again (it is gone from the server).
        public var restore = false
        /// `--neu-verbinden`: the copy belongs to another repository – fetch the right one.
        public var reconnect = false

        public init(project: String?, mode: Mode, branch: String? = nil, restore: Bool = false, reconnect: Bool = false) {
            self.project = project
            self.mode = mode
            self.branch = branch
            self.restore = restore
            self.reconnect = reconnect
        }
    }

    /// The words of `rb projekt backlog` for its modes.
    static func backlogMode(_ word: String) -> BacklogCall.Mode? {
        switch word.lowercased() {
        case "gemeinsam", "shared": return .shared
        case "privat", "private": return .private
        default: return nil
        }
    }

    /// Reads `rb projekt backlog [Projekt] [gemeinsam|privat] [--zweig <Name>] [--wiederherstellen|--neu-verbinden]`
    /// (`args`: the words after `backlog`). `explicitProject`: the name after `-p`, which may stand for the project
    /// (`rb -p demo projekt backlog gemeinsam`). Switching always needs a project named here or with `-p` – never the
    /// one of the current folder.
    public static func backlogCall(_ args: [String], explicitProject: String?) -> Result<BacklogCall, UsageError> {
        let branch: String?
        switch optionValue("--zweig", in: args, what: "der Name des Zweigs") {
        case .failure(let error): return .failure(error)
        case .success(let value): branch = value
        }
        let restore = has("--wiederherstellen", in: args)
        let reconnect = has("--neu-verbinden", in: args)
        let words = positionals(args, valueOptions: ["--zweig"])
        var call: BacklogCall
        switch words.count {
        case 0:
            call = BacklogCall(project: explicitProject, mode: .show)
        case 1:
            if let mode = backlogMode(words[0]), let explicitProject {
                call = BacklogCall(project: explicitProject, mode: mode)
            } else if let mode = backlogMode(words[0]) {
                let word = mode == .shared ? "gemeinsam" : "privat"
                return .failure(UsageError("Für welches Projekt? rb projekt backlog <Projekt> \(word)"))
            } else {
                call = BacklogCall(project: words[0], mode: .show)
            }
        case 2:
            guard let mode = backlogMode(words[1]) else {
                return .failure(UsageError("„\(TerminalText.line(words[1]))“ kenne ich hier nicht. Möglich: "
                    + "rb projekt backlog <Projekt> gemeinsam · rb projekt backlog <Projekt> privat"))
            }
            call = BacklogCall(project: words[0], mode: mode)
        default:
            return .failure(UsageError("Zu viele Angaben. Nutzung: rb projekt backlog [Projekt] [gemeinsam|privat]"))
        }
        if restore, reconnect {
            return .failure(UsageError("Entweder --wiederherstellen oder --neu-verbinden, nicht beides."))
        }
        if branch != nil || restore || reconnect {
            let flag = branch != nil ? "--zweig" : restore ? "--wiederherstellen" : "--neu-verbinden"
            guard call.mode == .shared else {
                return .failure(UsageError("\(flag) gibt es nur bei rb projekt backlog <Projekt> gemeinsam."))
            }
            if branch != nil, restore || reconnect {
                return .failure(UsageError("--zweig gibt es nur beim Umstellen, nicht zusammen mit \(restore ? "--wiederherstellen" : "--neu-verbinden")."))
            }
        }
        call.branch = branch
        call.restore = restore
        call.reconnect = reconnect
        return .success(call)
    }

    // MARK: - rb doku (RF-92)

    /// What `rb doku …` asks for.
    public enum DocCall: Equatable, Sendable {
        /// `rb doku`: the overview, without an AI.
        case overview
        /// `rb doku <V-Nr|F-Nr> [--mit <KI>] [--modell <Modell>] [--neu]`: let the documenting AI write it (for a
        /// feature: its overview).
        case write(ref: String, drive: DriveKind?, model: ModelName?, fresh: Bool)
        /// `rb doku auffrischen`: put every outdated feature documentation together anew, without an AI (RF-94).
        case refresh
        /// `rb doku zeigen <V-Nr|F-Nr>`: print the file.
        case show(ref: String)
        /// `rb doku ordner <Ordner>`: the project's documentation folder (for everyone working on it).
        case folder(String)
        /// `rb doku wann fragen|immer|nie`: when `rb` writes after a passed review (only for this person).
        case when(DocSettings.When)
    }

    /// The usage of `rb doku`, one form per line.
    public static let docUsage = [
        "rb doku [-p <Projekt>]", "rb doku <V-Nr|F-Nr> [--mit <KI>] [--modell <Modell>] [--neu]", "rb doku zeigen <V-Nr|F-Nr>",
        "rb doku auffrischen", "rb doku ordner <Ordner>", "rb doku wann fragen|immer|nie",
    ]

    /// Reads `rb doku …` (`args`: the words after `doku`). `--mit`, `--modell` and `--neu` only go with writing.
    public static func docCall(_ args: [String]) -> Result<DocCall, UsageError> {
        let drive: DriveKind?
        switch driveFlag("--mit", in: args) {
        case .failure(let error): return .failure(error)
        case .success(let value): drive = value
        }
        let model: ModelName?
        switch modelFlag("--modell", in: args) {
        case .failure(let error): return .failure(error)
        case .success(let value): model = value
        }
        let fresh = has("--neu", in: args)
        let words = positionals(args, valueOptions: ["--mit", "--modell"])
        let sub = words.first?.lowercased()
        let writing = sub.map { !["zeigen", "show", "ordner", "folder", "wann", "when", "auffrischen"].contains($0) } ?? false
        if !writing, let flag = ["--mit", "--modell", "--neu"].first(where: { has($0, in: args) }) {
            return .failure(UsageError("\(flag) gibt es nur beim Schreiben: rb doku <V-Nr|F-Nr> [--mit <KI>] [--modell <Modell>] [--neu]"))
        }
        func usage(_ form: String) -> Result<DocCall, UsageError> { .failure(UsageError("Nutzung: \(form)")) }
        switch sub {
        case nil:
            return .success(.overview)
        case "zeigen", "show":
            guard words.count == 2 else { return usage("rb doku zeigen <V-Nr|F-Nr>") }
            return .success(.show(ref: words[1]))
        case "ordner", "folder":
            guard words.count == 2 else { return usage("rb doku ordner <Ordner>") }
            if let problem = DocPaths.folderProblem(words[1]) { return .failure(UsageError(problem)) }
            return .success(.folder(words[1]))
        case "auffrischen":
            guard words.count == 1 else { return usage("rb doku auffrischen") }
            return .success(.refresh)
        case "wann", "when":
            guard words.count == 2 else { return usage("rb doku wann fragen|immer|nie") }
            guard let when = DocSettings.When(rawValue: words[1].lowercased()) else {
                return .failure(UsageError("„\(TerminalText.line(words[1]))“ gibt es bei rb doku wann nicht. Möglich: fragen, immer, nie."))
            }
            return .success(.when(when))
        default:
            guard words.count == 1 else { return usage("rb doku <V-Nr|F-Nr> [--mit <KI>] [--modell <Modell>] [--neu]") }
            return .success(.write(ref: words[0], drive: drive, model: model, fresh: fresh))
        }
    }

    // MARK: - rb dienst / rb freigeben (RF-63)

    /// What `rb dienst …` asks for. Every form only writes the permission (`dienst.json`) or a marker, or shows the
    /// state – none starts a build.
    public enum DienstCall: Equatable, Sendable {
        /// `rb dienst`: the dienste in the pool (`status.json`).
        case list
        /// `rb dienst zeigen`: what applies to the project.
        case show
        /// `rb dienst erlauben <Dienst>`.
        case allow(String)
        /// `rb dienst sperren <Dienst>`.
        case forbid(String)
        /// `rb dienst ausliefern an|aus <Dienst>`.
        case deploy(on: Bool, dienst: String)
        /// `rb dienst ki bauen|pruefen|doku <KI|standard>`.
        case drive(role: DriveRole, value: String)
        /// `rb dienst modell <Projekt> bauen|pruefen|doku <Modell|standard> [--ki <KI>]`.
        case model(project: String, role: DriveRole, value: String, drive: String?)
        /// `rb dienst ziel vorschlag|zweig`.
        case target(DienstPermission.Target)
        /// `rb dienst abbrechen <V-Nr>`.
        case stop(ref: String)
        /// `rb dienst doku an|aus` (RF-97): whether the dienst documents after a passed review.
        case document(on: Bool)
    }

    /// The usage of `rb dienst`, one form per line.
    public static let dienstUsage = [
        "rb dienst", "rb dienst zeigen [-p <Projekt>]", "rb dienst erlauben <Dienst> [-p <Projekt>]",
        "rb dienst sperren <Dienst> [-p <Projekt>]", "rb dienst ausliefern an|aus <Dienst> [-p <Projekt>]",
        "rb dienst ki bauen|pruefen|doku <KI|standard> [-p <Projekt>]",
        "rb dienst modell <Projekt> bauen|pruefen|doku <Modell|standard> [--ki <KI>]",
        "rb dienst doku an|aus [-p <Projekt>]",
        "rb dienst ziel vorschlag|zweig [-p <Projekt>]", "rb dienst abbrechen <V-Nr>",
    ]

    /// The role of `rb dienst ki`/`modell`: only `bauen`, `pruefen` and `doku`.
    static func dienstRole(_ word: String) -> Result<DriveRole, UsageError> {
        guard let role = DriveRole.fromCLI(word), DienstChoice.settableRoles.contains(role) else {
            return .failure(UsageError("Für den Dienst gibt es nur die Rollen bauen, pruefen und doku (nicht „\(TerminalText.line(word))“)."))
        }
        return .success(role)
    }

    /// Reads `rb dienst …` (`args`: the words after `dienst`).
    public static func dienstCall(_ args: [String]) -> Result<DienstCall, UsageError> {
        let kiFlag: String?
        switch optionValue("--ki", in: args, what: "die KI") {
        case .failure(let error): return .failure(error)
        case .success(let value): kiFlag = value
        }
        let words = positionals(args, valueOptions: ["--ki"])
        let sub = words.first?.lowercased()
        if kiFlag != nil, sub != "modell", sub != "model" {
            return .failure(UsageError("--ki gibt es nur bei rb dienst modell."))
        }
        func usage(_ form: String) -> Result<DienstCall, UsageError> { .failure(UsageError("Nutzung: \(form)")) }
        switch sub {
        case nil, "liste", "list":
            guard words.count <= 1 else { return usage("rb dienst") }
            return .success(.list)
        case "zeigen", "show":
            guard words.count == 1 else { return usage("rb dienst zeigen [-p <Projekt>]") }
            return .success(.show)
        case "erlauben", "allow":
            guard words.count == 2 else { return usage("rb dienst erlauben <Dienst> [-p <Projekt>]") }
            return .success(.allow(words[1]))
        case "sperren", "verbieten":
            guard words.count == 2 else { return usage("rb dienst sperren <Dienst> [-p <Projekt>]") }
            return .success(.forbid(words[1]))
        case "ausliefern":
            guard words.count == 3 else { return usage("rb dienst ausliefern an|aus <Dienst> [-p <Projekt>]") }
            switch words[1].lowercased() {
            case "an", "ein", "on": return .success(.deploy(on: true, dienst: words[2]))
            case "aus", "off": return .success(.deploy(on: false, dienst: words[2]))
            default: return .failure(UsageError("Bei rb dienst ausliefern bitte „an“ oder „aus“ angeben, z. B.: rb dienst ausliefern an \(TerminalText.line(words[2]))"))
            }
        case "ki":
            guard words.count == 3 else { return usage("rb dienst ki bauen|pruefen|doku <KI|standard> [-p <Projekt>]") }
            return dienstRole(words[1]).map { .drive(role: $0, value: words[2]) }
        case "modell", "model":
            guard words.count == 4 else { return usage("rb dienst modell <Projekt> bauen|pruefen|doku <Modell|standard> [--ki <KI>]") }
            return dienstRole(words[2]).map { .model(project: words[1], role: $0, value: words[3], drive: kiFlag) }
        case "doku", "dokumentieren":
            guard words.count == 2 else { return usage("rb dienst doku an|aus [-p <Projekt>]") }
            switch words[1].lowercased() {
            case "an", "ein", "on": return .success(.document(on: true))
            case "aus", "off": return .success(.document(on: false))
            default: return .failure(UsageError("Bei rb dienst doku bitte „an“ oder „aus“ angeben."))
            }
        case "ziel":
            guard words.count == 2 else { return usage("rb dienst ziel vorschlag|zweig [-p <Projekt>]") }
            switch words[1].lowercased() {
            case "vorschlag": return .success(.target(.vorschlag))
            case "zweig": return .success(.target(.zweig))
            default: return .failure(UsageError("Bei rb dienst ziel bitte „vorschlag“ oder „zweig“ angeben."))
            }
        case "abbrechen", "stopp":
            guard words.count == 2 else { return usage("rb dienst abbrechen <V-Nr>") }
            return .success(.stop(ref: words[1]))
        default:
            return .failure(UsageError("Unbekannt: „rb dienst \(TerminalText.line(words.joined(separator: " ")))“. Möglich: "
                + dienstUsage.joined(separator: " · ")))
        }
    }

    /// What `rb freigeben <V-Nr> [--dienst <Name>] [--zurueck]` asks for.
    public struct ReleaseCall: Equatable, Sendable {
        public var ref: String
        public var dienst: String?
        public var withdraw: Bool
    }

    /// Reads `rb freigeben …` (`args`: the words after `freigeben`).
    public static func releaseCall(_ args: [String]) -> Result<ReleaseCall, UsageError> {
        let dienst: String?
        switch optionValue("--dienst", in: args, what: "der Name des Dienstes") {
        case .failure(let error): return .failure(error)
        case .success(let value): dienst = value
        }
        let withdraw = has(anyOf: ["--zurueck", "--zurück"], in: args)
        let words = positionals(args, valueOptions: ["--dienst"])
        guard words.count == 1 else {
            return .failure(UsageError("Nutzung: rb freigeben <V-Nr> [--dienst <Name>] · rb freigeben <V-Nr> --zurueck"))
        }
        if withdraw, dienst != nil {
            return .failure(UsageError("--dienst gibt es nur beim Freigeben, nicht mit --zurueck."))
        }
        return .success(ReleaseCall(ref: words[0], dienst: dienst, withdraw: withdraw))
    }

    /// Takes `-p <Projekt>`/`--projekt <Projekt>` out of a call (only before `--`). A flag without a name after it
    /// is an error.
    public static func splitProjectOption(_ args: [String]) -> Result<(project: String?, rest: [String]), UsageError> {
        var project: String?
        var rest: [String] = []
        var i = 0
        while i < args.count {
            if args[i] == endOfOptions {
                rest += args[i...]
                break
            }
            if args[i] == "--projekt" || args[i] == "-p" {
                guard i + 1 < args.count else { return .failure(missingProjectName(after: args[i])) }
                project = args[i + 1]
                i += 2
            } else {
                rest.append(args[i])
                i += 1
            }
        }
        return .success((project, rest))
    }
}

/// One command of `rb`: the words that call it, the options it understands and its short help.
public struct CLICommand: Sendable {
    /// The main word, e.g. `neu`.
    public let name: String
    /// Every word that calls it, the main word first.
    public let words: [String]
    /// Options without a value, e.g. `--bug`.
    public let options: Set<String>
    /// Options followed by a value, e.g. `-d "Text"`.
    public let valueOptions: Set<String>
    /// How to call it, one form per line, each starting with `rb`.
    public let usage: [String]
    /// What it does, one sentence.
    public let summary: String

    init(_ words: [String], options: Set<String> = [], valueOptions: Set<String> = [], usage: [String], summary: String) {
        self.name = words[0]
        self.words = words
        self.options = options
        self.valueOptions = valueOptions
        self.usage = usage
        self.summary = summary
    }
}

/// All commands of `rb` with their options and short help (`rb <Befehl> --help`).
public enum CLICommands {
    public static let all: [CLICommand] = [
        CLICommand(["sync", "pull", "holen"], options: ["--alle", "-a"],
                   usage: ["rb sync [Projekt|--alle]"],
                   summary: "Neuesten Stand holen – im Projektordner nur dieses Projekt, sonst alle (--alle: immer alle)."),
        CLICommand(["park", "sichern"], options: ["--alle", "-a"],
                   usage: ["rb park [Projekt|--alle]"],
                   summary: "Offene Arbeit für die anderen Rechner sichern – im Projektordner nur dieses Projekt, sonst alle (--alle: immer alle)."),
        CLICommand(["status", "st"],
                   usage: ["rb status"],
                   summary: "Alle Projekte: Branch, geänderte Dateien, Stand (voraus/zurück seit dem letzten Holen) und offene Vorhaben."),
        CLICommand(["projekt", "project"], options: ["--wiederherstellen", "--neu-verbinden"], valueOptions: ["--zweig"],
                   usage: ["rb projekt add [Pfad]", "rb projekt entfernen <Projekt>", "rb projekt backlog [Projekt]",
                           "rb projekt backlog <Projekt> gemeinsam [--zweig <Name>]",
                           "rb projekt backlog <Projekt> gemeinsam --wiederherstellen|--neu-verbinden",
                           "rb projekt backlog <Projekt> privat"],
                   summary: "Git-Projekt in Relaybox aufnehmen oder aus Relaybox nehmen (Ordner und Backlog bleiben); "
                       + "zeigen und umstellen, wo sein Backlog liegt (privat im Pool | gemeinsam im Projekt-Repo)."),
        CLICommand(["kategorie", "kategorien", "category"],
                   usage: CategoryEdit.usage,
                   summary: "Kategorien der Seitenleiste zeigen, anlegen und entfernen; ein Projekt hineinlegen oder herausnehmen "
                       + "(für alle Rechner, wie in der Mac-App)."),
        CLICommand(["ideen", "backlog", "ls", "liste"], options: ["--alle", "-a"],
                   usage: ["rb ideen [--alle]"],
                   summary: "Offene Vorhaben des Projekts zeigen (--alle: alle Projekte und Eingang)."),
        CLICommand(["neu", "new", "idee", "bug"], options: ["--bug"], valueOptions: ["-d", "--details"],
                   usage: ["rb neu \"Titel\" [-d \"Text\"] [--bug]", "rb neu -- \"-Titel\""],
                   summary: "Neue Idee anlegen (im Projektordner oder mit -p <Projekt>; sonst im Eingang)."),
        CLICommand(["show", "zeigen", "info"],
                   usage: ["rb show <V-Nr>"],
                   summary: "Beschreibung, Kriterien, Anhänge und Prüfergebnis eines Vorhabens zeigen."),
        CLICommand(["kriterium", "kriterien"],
                   usage: ["rb kriterium <V-Nr> [neu \"Text\" | ab <Nr> | entfernen <Nr>]"],
                   summary: "Abnahmekriterien eines Vorhabens zeigen, anlegen (neu), abhaken oder wieder öffnen (ab), entfernen."),
        CLICommand(["uebergabe", "übergabe", "handover"],
                   usage: ["rb uebergabe <V-Nr> [\"Text\"]"],
                   summary: "Übergabe-Notiz eines Vorhabens zeigen oder festhalten (Stand, offen, nächste Schritte) – die "
                       + "nächste KI-Sitzung und die Prüfung bekommen sie mit."),
        CLICommand(["fertig", "done"],
                   usage: ["rb fertig <V-Nr> [<V-Nr> …]"],
                   summary: "Vorhaben als Fertig markieren – auch mehrere auf einmal."),
        CLICommand(["zuordnen", "assign"],
                   usage: ["rb zuordnen <V-Nr> <Projekt>"],
                   summary: "Idee aus dem Eingang einem Projekt geben."),
        CLICommand(["start"], options: ["--trotzdem"], valueOptions: ["--modell"],
                   usage: ["rb start [V-Nr|\"Auftrag\"] [--modell <Modell>] [--trotzdem]"],
                   summary: "KI auswählen und im Projektordner starten (danach zurück in rb). Baut jemand anderes oder der Relaybox-Dienst gerade am Vorhaben, fragt rb vorher (außer mit --trotzdem)."),
        CLICommand(["weiter", "fortsetzen", "resume"], valueOptions: ["--modell"],
                   usage: ["rb weiter <V-Nr> [--modell <Modell>]"],
                   summary: "Die letzte KI-Sitzung eines Vorhabens auf diesem Rechner fortsetzen (claude, codex, agy) – statt neu "
                       + "anzufangen. rb start fragt das bei derselben KI auch von selbst."),
        CLICommand(["claude", "codex", "agy", "antigravity", "copilot"], options: ["--trotzdem"], valueOptions: ["--modell"],
                   usage: ["rb claude|codex|agy|copilot [V-Nr|\"Auftrag\"] [--modell <Modell>] [--trotzdem]"],
                   summary: "Diese KI direkt im Projektordner starten (danach zurück in rb). Baut jemand anderes oder der Relaybox-Dienst gerade am Vorhaben, fragt rb vorher (außer mit --trotzdem)."),
        CLICommand(["verbrauch", "usage", "kontingent"],
                   usage: ["rb verbrauch"],
                   summary: "Was von den KI-Abos noch übrig ist – so, wie es die KIs auf diesem Rechner melden (agy, codex; "
                       + "Claude Code nur in der Sitzung mit /usage)."),
        CLICommand(["meldungen", "notices"],
                   usage: ["rb meldungen", "rb meldungen an <Adresse>", "rb meldungen aus", "rb meldungen test"],
                   summary: "Meldung aufs Handy, wenn eine KI-Sitzung (Claude Code, Codex) länger gearbeitet hat und wartet – "
                       + "an eine Adresse nach Wahl (z. B. ein ntfy-Thema), nur auf diesem Rechner."),
        CLICommand(["vorschlagen", "propose"], valueOptions: ["--mit", "--modell"],
                   usage: ["rb vorschlagen [--mit <KI>] [--modell <Modell>]"],
                   summary: "KI schlägt Ideen fürs Backlog vor."),
        CLICommand(["ausarbeiten", "plan", "refine"], valueOptions: ["--mit", "--modell"],
                   usage: ["rb ausarbeiten <V-Nr> [--mit <KI>] [--modell <Modell>]"],
                   summary: "Idee ausarbeiten, bei Bedarf in Feature und Vorhaben teilen."),
        CLICommand(["pruefen", "prüfen", "review"], options: ["--auto"], valueOptions: ["--mit", "--entwickelt-mit", "--modell"],
                   usage: ["rb pruefen [V-Nr] [--auto] [--mit <KI>] [--entwickelt-mit <KI>] [--modell <Modell>]"],
                   summary: "Zweit-KI eines anderen Herstellers prüft die Änderungen (--auto: bei bestandener Prüfung gleich als Fertig markieren)."),
        CLICommand(["doku"], options: ["--neu"], valueOptions: ["--mit", "--modell"],
                   usage: CLIArguments.docUsage,
                   summary: "Doku je Vorhaben und Feature im Projekt: Überblick, von der Doku-KI schreiben lassen (nur "
                       + "lesend; die Datei schreibt Relaybox), ansehen; Feature-Dokus ohne KI auffrischen; Doku-Ordner (für "
                       + "alle im Projekt) und wann nach bestandener Prüfung geschrieben wird (nur für dich)."),
        CLICommand(["design", "entwurf"], valueOptions: ["--mit", "--modell"],
                   usage: ["rb design <V-Nr> [--mit codex|agy|claude-design] [--modell <Modell>]"],
                   summary: "UI-Entwurf erstellen (codex, agy oder claude-design)."),
        CLICommand(["bild", "asset"], valueOptions: ["--mit", "--modell"],
                   usage: ["rb bild \"Beschreibung\" [--mit codex|agy|claude-design] [--modell <Modell>]"],
                   summary: "Bild oder Asset erstellen (codex, agy oder claude-design)."),
        CLICommand(["release", "veroeffentlichen", "veröffentlichen"], valueOptions: ["--mit", "--modell"],
                   usage: ["rb release [Version] [--mit <KI>] [--modell <Modell>]"],
                   summary: "Neue Fassung veröffentlichen (die KI übernimmt den Ablauf)."),
        CLICommand(["antriebe", "drives"], valueOptions: ["--ki"],
                   usage: ["rb antriebe [-p <Projekt>]",
                           "rb antriebe setzen bauen|planen|pruefen claude|codex|agy|copilot [-p <Projekt>]",
                           "rb antriebe setzen design codex|agy|claude-design [-p <Projekt>]",
                           "rb antriebe setzen doku claude|codex|agy|bau-ki [-p <Projekt>]",
                           "rb antriebe setzen <Rolle> wie-alle -p <Projekt>",
                           "rb antriebe modell <Rolle> <Modell|standard|wie-alle> [--ki <KI>] [-p <Projekt>]",
                           "rb antriebe modelle [claude|codex|agy|copilot|claude-design]",
                           "rb antriebe rechte bauen|planen|design standard|lesen|aenderungen|voll|wie-alle [-p <Projekt>]",
                           "rb antriebe setzen auto-merge|pruef-befehle an|aus"],
                   summary: "KI, Modell und Rechte-Stufe je Rolle und die Regeln anzeigen oder ändern – für alle Projekte oder "
                       + "(nur mit -p) abweichend für eines."),
        CLICommand(["dienst"], valueOptions: ["--ki"],
                   usage: CLIArguments.dienstUsage,
                   summary: "Relaybox-Dienst (optional): zeigen, was die Dienste im Pool tun; für ein Projekt erlauben, sperren, "
                       + "ausliefern lassen, KI, Modell und Ergebnis einstellen; einen laufenden Bau abbrechen. Startet nie selbst einen Bau."),
        CLICommand(["freigeben"], options: ["--zurueck", "--zurück"], valueOptions: ["--dienst"],
                   usage: ["rb freigeben <V-Nr> [--dienst <Name>]", "rb freigeben <V-Nr> --zurueck"],
                   summary: "Vorhaben für den Relaybox-Dienst zum Bauen freigeben (--zurueck: Freigabe zurücknehmen). "
                       + "Die Stufe bleibt; gebaut wird auf dem Server des Dienstes."),
        CLICommand(["archivieren"], options: ["--ja", "-j", "--yes", "-y"],
                   usage: ["rb archivieren <Projekt> [--ja]"],
                   summary: "Projekt archivieren: auf GitHub privat schalten und archivieren, aus Relaybox nehmen (fragt vorher, außer mit --ja)."),
        CLICommand(["archiv"],
                   usage: ["rb archiv"],
                   summary: "Alle archivierten GitHub-Repos anzeigen (Relaybox-Projekte markiert)."),
        CLICommand(["reaktivieren"],
                   usage: ["rb reaktivieren <Name|owner/repo>"],
                   summary: "Archiviertes Projekt wieder aktivieren (rb archiv zeigt alle archivierten Repos)."),
        CLICommand(["pool"], options: ["--details"], valueOptions: ["--projekte"],
                   usage: ["rb pool [--details]", "rb pool setzen <Pfad> [--projekte <Ordner>]", "rb pool projekte <Ordner>",
                           "rb pool umziehen <Zielpfad>", "rb pool importieren <Pfad>", "rb pool laden"],
                   summary: "Pool-Ordner und Projekte-Ordner anzeigen oder ändern, diesen Rechner verbinden, den Pool umziehen, "
                       + "einen älteren übernehmen oder Dateien laden lassen, die nur online liegen."),
        CLICommand(["rechner", "machine"], valueOptions: ["--von"],
                   usage: ["rb rechner [Name]", "rb rechner <Name> --von <alter Name>"],
                   summary: "Namen dieses Rechners zeigen oder ändern; die gesicherten Stände ziehen mit um "
                       + "(--von: Stände eines alten Namens nachträglich übertragen)."),
        CLICommand(["update", "aktualisieren"],
                   usage: ["rb update"],
                   summary: "Bei GitHub nachsehen, ob es eine neuere Fassung gibt (nur auf diesen Befehl hin; lädt nichts)."),
        CLICommand(["install"],
                   usage: ["rb install"],
                   summary: "Befehl rb in den Suchpfad bringen (macOS: Verknüpfung nach ~/.local/bin, Linux: Kopie dorthin, Windows: PATH-Eintrag)."),
    ]

    /// Every word that calls a command; such a word is never taken as a project name.
    public static let words: Set<String> = Set(all.flatMap(\.words))

    /// The command a word calls (any case), or nil.
    public static func find(_ word: String) -> CLICommand? {
        let low = word.lowercased()
        return all.first { $0.words.contains(low) }
    }

    /// Words `rb` answers besides the commands: help and version.
    public static let helpAndVersionWords: Set<String> = ["hilfe", "help", "version"]

    /// Whether the cockpit's command line (`:`) hands a line starting with `word` to `rb`: a command, help, version or
    /// an option (`-p demo status`, `--version`). Anything else is a typo that stays in the cockpit.
    public static func runsFromCockpit(_ word: String) -> Bool {
        let low = word.lowercased()
        return words.contains(low) || helpAndVersionWords.contains(low) || low.hasPrefix("-")
    }
}
