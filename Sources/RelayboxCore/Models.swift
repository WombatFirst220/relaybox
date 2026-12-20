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
    /// `model`: the reviewer's model when Relaybox handed it one (the note's suffix, `ItemNote.model`); `summary` is
    /// then the text after the suffix.
    case passed(reviewer: String, summary: String, model: String? = nil)
    case rejected(reviewer: String, summary: String, model: String? = nil)
    case unreviewed
    case none

    /// The reviewer in everyday words, with its model when known: „ChatGPT (Codex), Modell gpt-x“. For the app's
    /// banners and pills (the history uses `ItemNote.displayText`).
    public static func reviewerWords(_ reviewer: String, model: String?) -> String {
        ItemNote.withModel(DriveKind.displayName(reviewer), model)
    }
}

/// A session that built on an item: the AI, and the model Relaybox handed it (`ItemNote.model`; nil when none was –
/// the AI then ran with its own default). The model only matters for Copilot, whose vendor depends on it
/// (`DriveRules.families(ofSession:)`).
public struct DeveloperSession: Equatable, Hashable, Sendable {
    public var drive: DriveKind
    public var model: String?

    public init(drive: DriveKind, model: String? = nil) {
        self.drive = drive
        self.model = model
    }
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

    private enum CodingKeys: String, CodingKey, CaseIterable { case id, text, checked }
    /// The keys this version writes (a shared backlog keeps every other key of the file, `TaskPool.overlay`).
    static var codingKeyNames: [String] { CodingKeys.allCases.map(\.stringValue) }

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
    /// Who wrote the note (`git config user.name`, else the machine's name) – only set when it is written into a shared
    /// backlog (`TaskPool.saveItem`); private items stay without it, byte for byte. Automatic notes (merging,
    /// renumbering) have none. Never an e-mail address.
    public var author: String?

    public init(id: String = UUID().uuidString, date: Date = Date(), machine: String, text: String, author: String? = nil) {
        self.id = id
        self.date = date
        self.machine = machine
        self.text = text
        self.author = author
    }

    private enum CodingKeys: String, CodingKey, CaseIterable { case id, date, machine, text, author }
    /// The keys this version writes (a shared backlog keeps every other key of the file, `TaskPool.overlay`).
    static var codingKeyNames: [String] { CodingKeys.allCases.map(\.stringValue) }

    /// Tolerant (see `WorkItem.init(from:)`): every field has a default.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: c.lenient(String.self, .id) ?? UUID().uuidString,
            date: c.lenient(Date.self, .date) ?? decoder.fallbackDate,
            machine: c.lenient(String.self, .machine) ?? "",
            text: c.lenient(String.self, .text) ?? "",
            author: c.lenient(String.self, .author)
        )
    }

    /// Who and where, for showing a note: „Anna (buero-mac)“, without an author (or when it is just the machine's
    /// name) „buero-mac“; an author without a machine alone. Names come from the pool or the repository: callers that
    /// print them filter control characters as for any other text of an item.
    public var byline: String {
        let who = (author ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let place = machine.trimmingCharacters(in: .whitespacesAndNewlines)
        if who.isEmpty || who == place { return place }
        return place.isEmpty ? who : "\(who) (\(place))"
    }

    /// One line of an item's history for `rb show`: „16.12. 10:02 · Anna (buero-mac): <Text>“ (`byline`; without
    /// one only the date). The time is the local one of this machine.
    public var historyLine: String {
        "\(headLine): \(displayText)"
    }

    /// When and who of the note: „16.12. 10:02 · Anna (buero-mac)“ (without a byline only the date).
    public var headLine: String {
        let df = DateFormatter()
        df.locale = Locale(identifier: "de_DE")
        df.dateFormat = "dd.MM. HH:mm"
        return byline.isEmpty ? df.string(from: date) : "\(df.string(from: date)) · \(byline)"
    }
}

/// What a note in an item's history is: free text, or one of the markers `rb` writes. The markers stay as they are in
/// the pool (other machines and older versions read them); only the display translates them.
public enum NoteKind: Equatable, Sendable {
    /// Free text – also every marker this version doesn't know (e.g. from a newer version).
    case plain
    /// `[entwickelt-mit:<KI>] …` – a build session started (nil: an AI this version doesn't know).
    case sessionStarted(DriveKind?)
    /// `[ungeprueft] …` – built, the second AI hasn't reviewed it yet.
    case unreviewed
    /// `[pruefung:ok:<KI>] …` – the review passed (`reviewer` as written, e.g. `codex`).
    case reviewPassed(reviewer: String)
    /// `[pruefung:zurueck:<KI>] …` – the review sent it back.
    case reviewRejected(reviewer: String)
    /// `[dienst:<Ereignis>:<Dienst>] …` – a step of the Relaybox-Dienst or a person's word to it (`DienstEvent`); the
    /// state it adds up to is `DienstState.of`.
    case dienst(DienstEvent, dienst: String)
    /// `[doku:ok:<KI>] <Pfad>` – Relaybox wrote the documentation of the item (`by` as written, e.g. `claude`).
    case documented(by: String)
    /// `[doku:fehler:<KI>] <Satz>` – a documentation run didn't give one; the item's state doesn't change by it.
    case documentationFailed(by: String)
    /// `[uebergabe] <Text>` – the state handed to the next session (done, open, next steps; `rb uebergabe`). The
    /// newest one is the item's handover (`WorkItem.handover`); the review state doesn't change by it.
    case handover
}

/// The markers of the documentation (`[doku:ok:…]`, `[doku:fehler:…]`) – written by `rb` and the dienst. A version
/// without them shows them as ordinary text; notes survive saving and merging.
public enum DocMarker {
    /// `[doku:ok:<KI>] <Pfad>`, with `(Modell: …)` at the end when Relaybox handed the AI a model.
    public static func written(drive: DriveKind, model: ModelName?, path: String) -> String {
        let suffix = ItemNote.suffix(ItemNote.modelPairs(model))
        return "[doku:ok:\(drive.cliSlug)] \(TerminalText.line(path))" + (suffix.isEmpty ? "" : " \(suffix)")
    }

    /// `[doku:fehler:<KI>] <ein Satz>` (on one line).
    public static func failed(drive: DriveKind, sentence: String) -> String {
        "[doku:fehler:\(drive.cliSlug)] " + TerminalText.line(sentence).trimmingCharacters(in: .whitespaces)
    }
}

public extension ItemNote {
    /// The marker of this note and the text after it (trimmed) – the one place where markers are parsed.
    var marker: (kind: NoteKind, rest: String) {
        /// `prefix` ending in „:“ takes a value up to the next „]“; ending in „]“, none.
        func tagged(_ prefix: String) -> (value: String, rest: String)? {
            guard text.hasPrefix(prefix) else { return nil }
            let start = text.index(text.startIndex, offsetBy: prefix.count)
            if prefix.hasSuffix("]") {
                return ("", String(text[start...]).trimmingCharacters(in: .whitespacesAndNewlines))
            }
            guard let end = text[start...].firstIndex(of: "]") else { return nil }
            return (String(text[start..<end]), String(text[text.index(after: end)...]).trimmingCharacters(in: .whitespacesAndNewlines))
        }
        if let t = tagged("[entwickelt-mit:") { return (.sessionStarted(DriveKind.fromCLI(t.value)), t.rest) }
        if let t = tagged("[pruefung:ok:") { return (.reviewPassed(reviewer: t.value), t.rest) }
        if let t = tagged("[pruefung:zurueck:") { return (.reviewRejected(reviewer: t.value), t.rest) }
        if let t = tagged("[ungeprueft]") { return (.unreviewed, t.rest) }
        if let t = tagged("[uebergabe]") { return (.handover, t.rest) }
        if let t = tagged("[doku:ok:") { return (.documented(by: t.value), t.rest) }
        if let t = tagged("[doku:fehler:") { return (.documentationFailed(by: t.value), t.rest) }
        if let t = tagged("[dienst:"), let parsed = DienstMarker.parse(t.value) {
            return (.dienst(parsed.event, dienst: parsed.dienst), t.rest)
        }
        return (.plain, text)
    }

    var kind: NoteKind { marker.kind }

    // MARK: Suffix (model and later facts at a note)

    /// The key of the model in a note's suffix: `(Modell: opus)`.
    static let modelKey = "Modell"
    /// The key of the project's state when a session started: `(Modell: opus · ab: 1a2b3c4d5e6f)` (RF-89).
    static let startCommitKey = "ab"

    /// The keys this version reads from a suffix, each with the check its value must pass (nil: skipped). Pairs with
    /// other keys are kept as written in `suffixValues` but say nothing to this version.
    static let knownSuffixKeys: [String: @Sendable (String) -> String?] = [
        modelKey: { ModelName($0)?.value },
        startCommitKey: { ItemNote.isStartCommit($0) ? $0 : nil },
        sessionKey: { SessionResume.isSessionID($0) ? $0 : nil },
    ]

    /// True for a commit as it may stand after `ab:` – 7 to 40 hex digits.
    static func isStartCommit(_ value: String) -> Bool {
        (7...40).contains(value.count) && value.allSatisfy { $0.isASCII && $0.isHexDigit }
    }

    /// The suffix Relaybox puts at a note to say what it knows about a run: a round bracket with `Schlüssel: Wert`
    /// pairs separated by ` · ` – `(Modell: opus)`, later also `(Modell: opus · ab: 1a2b3c4d)`. Empty without pairs
    /// (the note's text is then the same as before there was a suffix). A session note carries it at the end, a review
    /// note at the start of the text after the marker (`sessionNoteText`, `reviewNoteText`).
    static func suffix(_ pairs: [(key: String, value: String)]) -> String {
        guard !pairs.isEmpty else { return "" }
        return "(" + pairs.map { "\($0.key): \($0.value)" }.joined(separator: " · ") + ")"
    }

    /// The pairs of a suffix for a model handed to the AI; none when Relaybox handed it none („Standard der KI“ is never
    /// written as a name – Relaybox doesn't know which model is behind it).
    static func modelPairs(_ model: ModelName?) -> [(key: String, value: String)] {
        model.map { [(key: modelKey, value: $0.value)] } ?? []
    }

    /// The text of a session note: `[entwickelt-mit:<KI>] <text>` plus the suffix at the end, when there is one – the
    /// model and the state of the project when the session started (`ab:`; only a valid one, `isStartCommit`).
    static func sessionNoteText(drive: DriveKind, text: String, model: ModelName?, startCommit: String? = nil,
                                sessionID: String? = nil) -> String {
        let start = startCommit.flatMap { isStartCommit($0) ? [(key: startCommitKey, value: $0)] : nil } ?? []
        let session = sessionID.flatMap { SessionResume.isSessionID($0) ? [(key: sessionKey, value: $0)] : nil } ?? []
        let suffix = suffix(modelPairs(model) + start + session)
        return "[entwickelt-mit:\(drive.cliSlug)] \(text)" + (suffix.isEmpty ? "" : " \(suffix)")
    }

    /// The text of a review note: `[pruefung:ok:<KI>]` (or `zurueck`), the suffix when there is one, then the summary.
    static func reviewNoteText(passed: Bool, reviewer: DriveKind, summary: String, model: ModelName?) -> String {
        let marker = passed ? "[pruefung:ok:\(reviewer.cliSlug)]" : "[pruefung:zurueck:\(reviewer.cliSlug)]"
        let suffix = suffix(modelPairs(model))
        return ([marker] + (suffix.isEmpty ? [] : [suffix]) + [summary]).joined(separator: " ")
    }

    /// Where the suffix may stand in this note: the text after the marker, the bracket's content, and the text without
    /// the bracket. Session notes: a bracket at the end; review notes: at the start. Other notes have none.
    private var suffixParts: (content: String, remainder: String)? {
        let (kind, rest) = marker
        switch kind {
        case .sessionStarted, .documented:
            guard rest.hasSuffix(")"), let open = rest.lastIndex(of: "(") else { return nil }
            let content = String(rest[rest.index(after: open)..<rest.index(before: rest.endIndex)])
            return (content, String(rest[..<open]).trimmingCharacters(in: .whitespaces))
        case .reviewPassed, .reviewRejected:
            guard rest.hasPrefix("("), let close = rest.firstIndex(of: ")") else { return nil }
            let content = String(rest[rest.index(after: rest.startIndex)..<close])
            return (content, String(rest[rest.index(after: close)...]).trimmingCharacters(in: .whitespacesAndNewlines))
        default:
            return nil
        }
    }

    /// The pairs of the suffix, by key. A pair without `: ` is skipped, so is one whose key this version knows but whose
    /// value fails that key's check (`Modell` → `ModelName`); the other pairs count, in any order. Pairs with keys
    /// unknown here (a newer version) are kept as written. Empty without a suffix.
    var suffixValues: [String: String] {
        guard let parts = suffixParts else { return [:] }
        var values: [String: String] = [:]
        for pair in parts.content.components(separatedBy: " · ") {
            guard let sep = pair.range(of: ": ") else { continue }
            let key = pair[..<sep.lowerBound].trimmingCharacters(in: .whitespaces)
            let raw = pair[sep.upperBound...].trimmingCharacters(in: .whitespaces)
            guard !key.isEmpty, !raw.isEmpty else { continue }
            if let check = Self.knownSuffixKeys[key] {
                guard let value = check(raw) else { continue }
                values[key] = value
            } else {
                values[key] = raw
            }
        }
        return values
    }

    /// The model Relaybox handed the AI of this session or review (`(Modell: opus)`); nil without one.
    var model: String? { suffixValues[Self.modelKey] }

    /// The state of the project when this session started (`ab: 1a2b3c4d5e6f`, 7 – 40 hex digits); nil without one.
    public var startCommit: String? { suffixValues[Self.startCommitKey] }

    /// The text after the marker without the suffix – only when the bracket holds something this version reads (a valid
    /// model); otherwise the bracket is ordinary text (a summary may start with one) and stays.
    var restWithoutSuffix: String {
        let rest = marker.rest
        guard let parts = suffixParts,
              !Set(suffixValues.keys).isDisjoint(with: Self.knownSuffixKeys.keys) else { return rest }
        return parts.remainder
    }

    /// `head` with the model in everyday words: „Claude Code, Modell opus“.
    static func withModel(_ head: String, _ model: String?) -> String {
        model.map { "\(head), Modell \($0)" } ?? head
    }

    /// The note in everyday words: markers become „Sitzung mit Claude Code gestartet“, „Fertig gebaut – noch nicht
    /// geprüft“, „Prüfung bestanden (ChatGPT (Codex)): …“ and „Prüfung: zurückgegeben (…): …“; free text stays.
    /// With a model at the note (`model`): „Sitzung mit Claude Code gestartet (Modell opus)“ and „Prüfung bestanden
    /// (ChatGPT (Codex), Modell gpt-x): …“.
    var displayText: String {
        let (kind, rest) = marker
        let model = self.model
        let summary = restWithoutSuffix
        func name(_ raw: String) -> String { Self.withModel(DriveKind.displayName(raw), model) }
        func withRest(_ head: String) -> String { summary.isEmpty ? head : "\(head): \(summary)" }
        switch kind {
        case .plain: return text
        case .sessionStarted(let drive):
            // an unknown AI keeps the name the marker gives
            let raw = text.dropFirst("[entwickelt-mit:".count).prefix { $0 != "]" }
            let session = rest.hasPrefix(WorkItem.designSessionText) ? "Design-Sitzung" : "Sitzung"
            return "\(session) mit \(drive?.label ?? String(raw)) gestartet" + (model.map { " (Modell \($0))" } ?? "")
        case .unreviewed: return "Fertig gebaut – noch nicht geprüft"
        case .reviewPassed(let reviewer): return withRest("Prüfung bestanden (\(name(reviewer)))")
        case .reviewRejected(let reviewer): return withRest("Prüfung: zurückgegeben (\(name(reviewer)))")
        case .dienst(let event, let dienst): return Self.dienstText(event, dienst: dienst, rest: rest)
        case .documented(let drive): return withRest("Doku geschrieben (\(name(drive)))")
        case .documentationFailed(let drive):
            return rest.isEmpty ? "Doku nicht geschrieben (\(DriveKind.displayName(drive)))"
                : "Doku nicht geschrieben (\(DriveKind.displayName(drive))): \(rest)"
        case .handover: return rest.isEmpty ? "Übergabe" : "Übergabe: \(rest)"
        }
    }

    /// A `[dienst:…]` note in everyday words (the table of the Relaybox-Dienst in the feature plan): „Zum Bauen
    /// freigegeben für bauserver“, „bauserver baut (Claude Code)“, „Fertig gebaut von bauserver – Zweig … hochgeladen. …“,
    /// „bauserver: <Satz>“ …
    static func dienstText(_ event: DienstEvent, dienst: String, rest: String) -> String {
        func after(_ head: String, _ sep: String) -> String { rest.isEmpty ? head : "\(head)\(sep)\(rest)" }
        switch event {
        case .freigabe: return "Zum Bauen freigegeben für \(dienst)"
        case .zurueck: return "Freigabe zurückgenommen"
        case .stopp: return "Abbruch angefordert"
        case .start:
            // „Bau gestartet (Claude Code)“ → „bauserver baut (Claude Code)“
            var label = rest
            if label.hasPrefix("Bau gestartet") { label = label.dropFirst("Bau gestartet".count).trimmingCharacters(in: .whitespaces) }
            return label.isEmpty ? "\(dienst) baut" : "\(dienst) baut \(label)"
        case .fertig: return after("Fertig gebaut von \(dienst)", " – ")
        case .ausgeliefert: return "Ausgeliefert"
        case .ausliefernFehler: return after("Ausliefern fehlgeschlagen", ": ")
        case .fehler, .pause: return rest.isEmpty ? "\(dienst): Fehler" : "\(dienst): \(rest)"
        case .abgebrochen: return "Bauen abgebrochen"
        }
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
    /// Who put the item into a shared backlog (`git config user.name`, else the machine's name) – set only there
    /// (`TaskPool.saveItem`); private items stay without it. Never an e-mail address.
    public var createdBy: String?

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
        isDiscarded: Bool = false,
        createdBy: String? = nil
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
        self.createdBy = createdBy
    }

    private enum CodingKeys: String, CodingKey, CaseIterable {
        case id, number, project, title, details, stage, isBug, featureID, criteria, notes, attachments, created, updated, isDiscarded
        case createdBy
    }
    /// The keys this version writes (a shared backlog keeps every other key of the file, `TaskPool.overlay`).
    static var codingKeyNames: [String] { CodingKeys.allCases.map(\.stringValue) }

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
            isDiscarded: c.lenient(Bool.self, .isDiscarded) ?? false,
            createdBy: c.lenient(String.self, .createdBy)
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
            switch n.kind {
            case .reviewPassed:
                rounds.append([])
            case .sessionStarted(let kind?):
                rounds[rounds.count - 1].removeAll { $0 == kind }
                rounds[rounds.count - 1].append(kind)
            default:
                continue
            }
        }
        return rounds.last { !$0.isEmpty } ?? []
    }

    public var lastDeveloperDrive: DriveKind? { developerDrives.last }

    /// Like `developerDrives`, with the model of each session (the suffix `(Modell: …)`, RF-79): the same rounds, each
    /// AI-and-model pair once, ordered by its latest session. Two Copilot sessions with different models are two
    /// entries – both count for the cross review.
    public var developerSessions: [DeveloperSession] {
        var rounds: [[DeveloperSession]] = [[]]
        for n in notes {
            switch n.kind {
            case .reviewPassed:
                rounds.append([])
            case .sessionStarted(let kind?):
                let session = DeveloperSession(drive: kind, model: n.model)
                rounds[rounds.count - 1].removeAll { $0 == session }
                rounds[rounds.count - 1].append(session)
            default:
                continue
            }
        }
        return rounds.last { !$0.isEmpty } ?? []
    }

    /// The note a design session (`rb design` on an item) leaves: in it the AI may also build what it designed, so it
    /// counts for the cross review like any build session. It names the program that runs (`drive.cli` – `claude`
    /// for Claude Design), which older versions understand as well.
    /// `model`: the model handed to the AI (the note then carries the suffix `(Modell: …)`), nil when none was.
    /// `startCommit`: the state of the project folder when the session started (`ab:`), nil when there is none.
    public static func designSessionNote(drive: DesignDrive, machine: String, model: ModelName? = nil,
                                         startCommit: String? = nil) -> ItemNote {
        ItemNote(machine: machine, text: ItemNote.sessionNoteText(drive: drive.cli, text: designSessionText, model: model,
                                                                  startCommit: startCommit))
    }

    /// The note a build session leaves (`[entwickelt-mit:<KI>] Sitzung gestartet`, with `(Modell: …)` when Relaybox
    /// handed the AI a model and `ab: <Commit>` for the state of the project when it started – `(Modell: opus · ab:
    /// 1a2b3c4d5e6f)`, without a model `(ab: …)`).
    /// `sessionID`: the AI session's ID when Relaybox set it at the start (`Sitzung: …`, `SessionResume`).
    public static func sessionNote(drive: DriveKind, machine: String, model: ModelName? = nil,
                                   startCommit: String? = nil, sessionID: String? = nil) -> ItemNote {
        ItemNote(machine: machine, text: ItemNote.sessionNoteText(drive: drive, text: sessionText, model: model,
                                                                  startCommit: startCommit, sessionID: sessionID))
    }

    /// The text after the marker of a build session note (`sessionNote`).
    public static let sessionText = "Sitzung gestartet"

    /// The note a review leaves: `[pruefung:ok:<KI>]` or `[pruefung:zurueck:<KI>]`, `(Modell: …)` when Relaybox handed
    /// the reviewer a model, then the summary. The markers stay as before – older versions read them (and show the
    /// suffix as part of the summary).
    public static func reviewNote(passed: Bool, reviewer: DriveKind, summary: String, model: ModelName? = nil,
                                  machine: String) -> ItemNote {
        ItemNote(machine: machine, text: ItemNote.reviewNoteText(passed: passed, reviewer: reviewer, summary: summary,
                                                                 model: model))
    }

    /// The text after the marker of a design session note (`designSessionNote`).
    public static let designSessionText = "Design-Sitzung gestartet"

    /// The newest review state. A build session started after the last verdict (`[entwickelt-mit:` note)
    /// voids it: the code has changed since, so it counts as unreviewed again.
    public var reviewBadge: ReviewBadge {
        var sawNewerSession = false
        for n in notes.reversed() {
            switch n.kind {
            case .sessionStarted:
                sawNewerSession = true
            case .plain, .dienst, .documented, .documentationFailed, .handover:
                continue
            case _ where sawNewerSession:
                // a verdict older than the newest build session
                return .unreviewed
            case .reviewPassed(let reviewer):
                return .passed(reviewer: reviewer, summary: n.restWithoutSuffix, model: n.model)
            case .reviewRejected(let reviewer):
                return .rejected(reviewer: reviewer, summary: n.restWithoutSuffix, model: n.model)
            case .unreviewed:
                return .unreviewed
            }
        }
        return .none
    }

    /// The note the review state (`reviewBadge`) comes from; nil without one, or when a build session came after it
    /// (the state is then „wartet auf Prüfung“ and the old verdict is just history).
    public var reviewBadgeNoteID: String? {
        for n in notes.reversed() {
            switch n.kind {
            case .sessionStarted: return nil
            case .reviewPassed, .reviewRejected, .unreviewed: return n.id
            case .plain, .dienst, .documented, .documentationFailed, .handover: continue
            }
        }
        return nil
    }

    /// The newest handover note (`[uebergabe] …`, `rb uebergabe`); nil without one.
    public var handover: ItemNote? {
        notes.last { $0.kind == .handover }
    }

    /// The text of the newest handover (without the marker); nil without one or when it is empty.
    public var handoverText: String? {
        guard let note = handover else { return nil }
        let text = note.marker.rest
        return text.isEmpty ? nil : text
    }

    /// The note `rb uebergabe <V-Nr> "<Text>"` leaves: `[uebergabe] <Text>` (blanks around it removed; at most
    /// `maxHandoverLength` characters – the rest is cut off with „…“). Nil for an empty text.
    public static func handoverNote(_ text: String, machine: String) -> ItemNote? {
        var body = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty else { return nil }
        if body.count > maxHandoverLength { body = String(body.prefix(maxHandoverLength - 1)) + "…" }
        return ItemNote(machine: machine, text: "[uebergabe] \(body)")
    }

    /// The longest handover text kept.
    public static let maxHandoverLength = 4000
}

// MARK: - Documentation and the state a session started from (RF-89)

/// Whether an item has documentation and whether it still fits (`WorkItem.docState`).
public enum DocState: Equatable, Sendable {
    /// No `[doku:ok:…]` note.
    case none
    /// The newest `[doku:ok:…]` note: the path it names and when.
    case written(path: String, date: Date)
    /// Written, but a build session or a review came after it – the documentation may describe an older state.
    case outdated(path: String, date: Date)
}

public extension WorkItem {
    /// From the newest `[doku:ok:…]` note: `.written`, or `.outdated` when a build session (`[entwickelt-mit:…]`) or a
    /// review result (`[pruefung:…]`) came after it. A `[doku:fehler:…]` changes nothing.
    var docState: DocState {
        guard let index = notes.lastIndex(where: { if case .documented = $0.kind { true } else { false } }) else {
            return .none
        }
        let note = notes[index]
        let path = note.restWithoutSuffix
        let later = notes[notes.index(after: index)...].contains { n in
            switch n.kind {
            case .sessionStarted, .reviewPassed, .reviewRejected: return true
            default: return false
            }
        }
        return later ? .outdated(path: path, date: note.date) : .written(path: path, date: note.date)
    }

    /// The state of the project when work on this item began: the `ab:` value of the oldest session note that carries
    /// one (by date; on equal dates the earlier in the list) – over all notes. Nil when none does (sessions of older
    /// versions): then which files belong to the item can't be said for sure.
    var firstStartCommit: String? {
        var best: (date: Date, commit: String)?
        for n in notes {
            guard case .sessionStarted = n.kind, let commit = n.startCommit else { continue }
            if best == nil || n.date < best!.date { best = (n.date, commit) }
        }
        return best?.commit
    }
}

// MARK: - „in Arbeit bei <Name>“ (RF-29)

public extension WorkItem {
    /// The newest build session on this item (`[entwickelt-mit:…]`) while it is in „Bauen“ – only when that note names
    /// a person (`author`, set in shared backlogs). Nil otherwise: no session, the newest one without a name (an older
    /// version, a private item), or the item isn't being built (any more).
    var workingNote: ItemNote? {
        guard stage == .build, !isDiscarded else { return nil }
        let sessions = notes.filter { if case .sessionStarted = $0.kind { return true } else { return false } }
        guard let newest = sessions.max(by: { $0.date < $1.date }),
              let name = newest.author?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else { return nil }
        return newest
    }

    /// Who last started building on this item and when (see `workingNote`).
    var workingAuthor: (name: String, since: Date)? {
        guard let note = workingNote, let name = note.author?.trimmingCharacters(in: .whitespacesAndNewlines) else { return nil }
        return (name, note.date)
    }

    /// Someone other than `me` (the name this person writes with, `TaskPool.author(of:)`) last built on it.
    func workedOnByOther(me: String) -> Bool {
        guard let who = workingAuthor?.name else { return false }
        return who != me.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The badge „bei Anna“ – the same in `rb ideen`, the cockpit and the app; nil without a name or for one's own.
    /// A name longer than 14 characters is cut to 13 and „…“.
    func workingBadge(me: String) -> String? {
        guard workedOnByOther(me: me), let who = workingAuthor?.name else { return nil }
        return "bei \(Self.shortWorkingName(who))"
    }

    /// „In Arbeit bei Anna (buero-mac) seit 15.12.“ – the line of the cockpit's details and the app's inspector.
    func workingLine(me: String, timeZone: TimeZone = .current) -> String? {
        guard workedOnByOther(me: me), let note = workingNote else { return nil }
        return "In Arbeit bei \(note.byline) seit \(Self.workingDay(note.date, timeZone: timeZone))"
    }

    /// „In Arbeit bei Anna seit 15.12.“ – the help of the app's badge.
    func workingHelp(me: String, timeZone: TimeZone = .current) -> String? {
        guard workedOnByOther(me: me), let who = workingAuthor else { return nil }
        return "In Arbeit bei \(who.name) seit \(Self.workingDay(who.since, timeZone: timeZone))"
    }

    /// „in Arbeit bei Anna“ – what VoiceOver says for the app's badge.
    func workingAccessibilityLabel(me: String) -> String? {
        guard workedOnByOther(me: me), let who = workingAuthor?.name else { return nil }
        return "in Arbeit bei \(who)"
    }

    /// „V-12 ist bei Anna in Arbeit (seit 15.12.). Trotzdem starten?“ – asked by `rb start`/`rb <KI>` and the cockpit
    /// before an AI starts on an item someone else last built on (`[j/N]` is added by the asker).
    func startAnywayQuestion(me: String, timeZone: TimeZone = .current) -> String? {
        guard workedOnByOther(me: me), let who = workingAuthor else { return nil }
        return "\(tag) ist bei \(who.name) in Arbeit (seit \(Self.workingDay(who.since, timeZone: timeZone))). Trotzdem starten?"
    }

    /// The app's confirmation before an AI starts: title „V-12 ist bei Anna in Arbeit“, text „Anna hat am 15.12. daran
    /// gebaut. Trotzdem starten?“.
    func startAnywayAppText(me: String, timeZone: TimeZone = .current) -> (title: String, message: String)? {
        guard workedOnByOther(me: me), let who = workingAuthor else { return nil }
        return ("\(tag) ist bei \(who.name) in Arbeit",
                "\(who.name) hat am \(Self.workingDay(who.since, timeZone: timeZone)) daran gebaut. Trotzdem starten?")
    }

    /// A name for the badge: at most 14 characters, else 13 and „…“.
    static func shortWorkingName(_ name: String) -> String {
        name.count > 14 ? String(name.prefix(13)) + "…" : name
    }

    /// „15.12.“ in the time zone of this machine.
    static func workingDay(_ date: Date, timeZone: TimeZone = .current) -> String {
        let df = DateFormatter()
        df.locale = Locale(identifier: "de_DE")
        df.timeZone = timeZone
        df.dateFormat = "dd.MM."
        return df.string(from: date)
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
    /// When the feature was last saved (`TaskPool.saveFeature` sets it) – nil in files of older versions. Carrying a
    /// shared backlog keeps the newer of two changed versions by it (without a date: the server's).
    public var updated: Date?

    public init(
        id: String = UUID().uuidString,
        number: Int? = nil,
        project: String,
        title: String,
        details: String = "",
        created: Date = Date(),
        isDiscarded: Bool = false,
        updated: Date? = nil
    ) {
        self.id = id
        self.number = number
        self.project = project
        self.title = title
        self.details = details
        self.created = created
        self.isDiscarded = isDiscarded
        self.updated = updated
    }

    private enum CodingKeys: String, CodingKey, CaseIterable { case id, number, project, title, details, created, isDiscarded, updated }
    /// The keys this version writes (a shared backlog keeps every other key of the file, `TaskPool.overlay`).
    static var codingKeyNames: [String] { CodingKeys.allCases.map(\.stringValue) }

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
            isDiscarded: c.lenient(Bool.self, .isDiscarded) ?? false,
            updated: c.lenient(Date.self, .updated)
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

/// Any JSON value, read without failing: objects and texts as `[String: Any]` and `String`, everything else (numbers,
/// lists, null) as `NSNull` – the reader of the value passes over what it doesn't understand.
struct LooseJSON: Decodable {
    let value: Any

    private struct Key: CodingKey {
        var stringValue: String
        var intValue: Int? { nil }
        init(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }

    init(from decoder: Decoder) throws {
        if let object = try? decoder.container(keyedBy: Key.self) {
            var out: [String: Any] = [:]
            for key in object.allKeys {
                if let child = try? object.decode(LooseJSON.self, forKey: key) { out[key.stringValue] = child.value }
            }
            value = out
        } else if let text = try? decoder.singleValueContainer().decode(String.self) {
            value = text
        } else {
            value = NSNull()
        }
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

/// Where a project's backlog lies (`organize.json › backlogs › <Projekt>`): privately in the pool (no entry) or shared
/// in the project's repository on a branch of its own (`{"art": "gemeinsam", "zweig": "relaybox/backlog"}`). A setting
/// per person in the pool, never part of the shared backlog itself.
public struct BacklogSetting: Codable, Sendable, Equatable {
    public var isShared: Bool
    /// The branch the shared backlog lies on (only meaningful when `isShared`).
    public var branch: String

    public static let defaultBranch = "relaybox/backlog"
    /// The words under `art`.
    public static let sharedWord = "gemeinsam"
    public static let privateWord = "privat"

    public static let `private` = BacklogSetting(isShared: false)

    public init(isShared: Bool, branch: String = BacklogSetting.defaultBranch) {
        self.isShared = isShared
        self.branch = branch
    }

    private enum CodingKeys: String, CodingKey {
        case isShared = "art"
        case branch = "zweig"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let art = try c.decode(String.self, forKey: .isShared)
        switch art {
        case Self.sharedWord: isShared = true
        case Self.privateWord: isShared = false
        default:
            throw DecodingError.dataCorruptedError(forKey: .isShared, in: c, debugDescription: "unbekannte Art „\(art)“")
        }
        let branch = try c.decodeIfPresent(String.self, forKey: .branch) ?? Self.defaultBranch
        guard Self.isValidBranch(branch) else {
            throw DecodingError.dataCorruptedError(forKey: .branch, in: c, debugDescription: "ungültiger Zweig")
        }
        self.branch = branch
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(isShared ? Self.sharedWord : Self.privateWord, forKey: .isShared)
        try c.encode(branch, forKey: .branch)
    }

    /// Read tolerantly from the raw value of one entry under `backlogs` (it comes from the pool, written by other
    /// machines and versions): nil – „private“ – when it isn't an object, `art` isn't a known word or `zweig` isn't a
    /// usable branch name. A missing `zweig` is the default branch; unknown keys are passed over (they stay in the file).
    public init?(raw: Any?) {
        guard let object = raw as? [String: Any], let art = object["art"] as? String else { return nil }
        switch art {
        case Self.sharedWord: isShared = true
        case Self.privateWord: isShared = false
        default: return nil
        }
        if let value = object["zweig"] {
            guard let text = value as? String, Self.isValidBranch(text) else { return nil }
            branch = text
        } else {
            branch = Self.defaultBranch
        }
    }

    /// A branch name Relaybox hands to git: the rules of `git check-ref-format --branch` (no `..`, no `@{`, no control
    /// characters, spaces or `~^:?*[\`, no part beginning with `.` or ending in `.lock`, no `/` at either end or twice,
    /// not `@`) and – because the name comes from the shared pool and goes into git command lines – never beginning with
    /// `-`; at most 200 characters.
    public static func isValidBranch(_ name: String) -> Bool {
        guard !name.isEmpty, name.count <= 200, name != "@", !name.hasPrefix("-"), !name.hasPrefix("/"),
              !name.hasSuffix("/"), !name.hasSuffix("."), !name.contains(".."), !name.contains("//"),
              !name.contains("@{") else { return false }
        for scalar in name.unicodeScalars {
            if scalar.value < 0x20 || scalar.value == 0x7F { return false }
            if " ~^:?*[\\".unicodeScalars.contains(scalar) { return false }
        }
        for part in name.split(separator: "/") where part.hasPrefix(".") || part.hasSuffix(".lock") {
            return false
        }
        return true
    }
}

public struct Organization: Codable, Equatable, Sendable {
    public var categories: [ProjectCategory]
    /// The AI of each role for all projects. To learn which AI a role uses, ask `TaskPool.drives(project:)` – only
    /// showing and setting the value for all projects reads this directly.
    public var cli: CLIDriveConfig
    /// The models per role and AI (`modelle`, `modelleJeProjekt`) – read only; written by `TaskPool.setModel`.
    public var models: ModelSettings
    /// The AIs per project (`kiJeProjekt`) – read only; written by `TaskPool.setProjectDrive`.
    public var drives: DriveSettings
    /// Where each project's backlog lies (`backlogs`; only usable entries – a project without one is private) – read
    /// only; written by `TaskPool.setBacklogSetting`.
    public var backlogs: [String: BacklogSetting]
    /// When `rb` writes the documentation after a passed review, per project (`dokuWann`; only `immer` and `nie` – a
    /// missing or unknown entry is `fragen`) – this person's own choice, never the team's. Read only; written by
    /// `TaskPool.setDocWhen`.
    public var docWhen: [String: DocSettings.When]
    /// How much the AI of a role may do on its own (`rechte`, `rechteJeProjekt`) – read only; written by
    /// `TaskPool.setRights`.
    public var rights: RightsSettings

    public init(categories: [ProjectCategory] = [], cli: CLIDriveConfig = CLIDriveConfig(),
                models: ModelSettings = ModelSettings(), drives: DriveSettings = DriveSettings(),
                backlogs: [String: BacklogSetting] = [:], docWhen: [String: DocSettings.When] = [:],
                rights: RightsSettings = RightsSettings()) {
        self.categories = categories
        self.cli = cli
        self.models = models
        self.drives = drives
        self.backlogs = backlogs
        self.docWhen = docWhen
        self.rights = rights
    }

    /// Only these two are written by `saveOrganization`/`updateOrganization`: the keys for models and AIs per project,
    /// for the backlogs and for `dokuWann` are written entry by entry over the raw file, so what this version doesn't know in them
    /// stays.
    private enum CodingKeys: String, CodingKey { case categories, cli }

    private struct AnyKey: CodingKey {
        var stringValue: String
        var intValue: Int? { nil }
        init(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }

    /// Tolerant: an `organize.json` without `cli` (or written by an older tool) still yields its categories; models and
    /// AIs per project skip what they don't understand.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        categories = (try? c.decodeIfPresent([ProjectCategory].self, forKey: .categories)) ?? []
        cli = ((try? c.decodeIfPresent(CLIDriveConfig.self, forKey: .cli)) ?? nil) ?? CLIDriveConfig()
        let all = try decoder.container(keyedBy: AnyKey.self)
        func loose(_ key: String) -> Any? {
            ((try? all.decodeIfPresent(LooseJSON.self, forKey: AnyKey(stringValue: key))) ?? nil)?.value
        }
        models = ModelSettings(rawGlobal: loose("modelle"), rawPerProject: loose("modelleJeProjekt"))
        drives = DriveSettings(raw: loose("kiJeProjekt"))
        backlogs = Self.backlogs(raw: loose("backlogs"))
        docWhen = Self.docWhen(raw: loose(TaskPool.docWhenKey))
        rights = RightsSettings(rawGlobal: loose(TaskPool.rightsKey), rawPerProject: loose(TaskPool.rightsPerProjectKey))
    }

    /// The usable entries of the raw `dokuWann` value: project → `immer`/`nie` (`fragen` and unknown words are left
    /// out – they mean asking).
    static func docWhen(raw: Any?) -> [String: DocSettings.When] {
        var out: [String: DocSettings.When] = [:]
        for (project, value) in (raw as? [String: Any]) ?? [:] {
            if let word = value as? String, let when = DocSettings.When(rawValue: word), when != .fragen { out[project] = when }
        }
        return out
    }

    /// The usable entries of the raw `backlogs` value (see `BacklogSetting.init(raw:)`); private ones are left out.
    static func backlogs(raw: Any?) -> [String: BacklogSetting] {
        var out: [String: BacklogSetting] = [:]
        for (project, value) in (raw as? [String: Any]) ?? [:] {
            if let setting = BacklogSetting(raw: value), setting.isShared { out[project] = setting }
        }
        return out
    }

    /// Where `project`'s backlog lies – private when there is no usable entry.
    public func backlogSetting(of project: String) -> BacklogSetting {
        backlogs[project] ?? .private
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(categories, forKey: .categories)
        try c.encode(cli, forKey: .cli)
    }

    public func category(of project: String) -> String? {
        categories.first { $0.projects.contains(project) }?.name
    }
}

public struct ProjectEntry: Codable, Equatable, Identifiable, Sendable {
    public var name: String
    public var remote: String
    /// The project folder as the pool stores it (shared by all machines): a path relative to the projects folder with
    /// `/` as separator, `~/…`, or the absolute path of the machine that wrote it (`/Users/anna/p`, `C:\Projekte\p`).
    /// nil when the folder is simply `<projectsDir>/<name>`. A path in the style of another system is never used here
    /// (`isForeignPath`).
    public var relativePath: String?

    public var id: String { name }

    public init(name: String, remote: String = "", relativePath: String? = nil) {
        self.name = name
        self.remote = remote
        self.relativePath = relativePath
    }

    /// How a project folder is stored in the shared pool: relative to the projects folder (or `~/…`) whenever
    /// possible, so the same entry works on every machine even with different user names or home folders. In the pool
    /// the separator is always `/` (also when a Windows machine writes it). Returns nil when the folder is simply
    /// `<projectsDir>/<name>`.
    public static func portablePath(for absolutePath: String, name: String, projectsDir: String,
                                    home: String = RelayboxPaths.home, style: PathStyle = .current) -> String? {
        switch style {
        case .posix:
            // Not `standardizedFileURL`: it drops `/private` (macOS: `/tmp`, `/var` are links into `/private`) only for
            // paths that exist – an existing projects or home folder and a project folder still to be created would
            // never match. Compared as written first, then with the existing part of each path resolved
            // (`physicalComponents`, only for this system's style), so `/tmp/x` and `/private/tmp/x` are the same.
            // Relative paths are taken from the current folder, as before.
            let full = { (p: String) in URL(fileURLWithPath: p).path }
            let abs = Self.lexicalComponents(full(absolutePath), style: .posix)
            let base = Self.lexicalComponents(full(projectsDir), style: .posix)
            let homeParts = Self.lexicalComponents(full(home), style: .posix)
            let resolve = style == .current
            let physical: (String) -> [String] = { Self.physicalComponents(full($0)) }
            let absResolved = resolve ? physical(absolutePath) : abs
            func below(_ folder: [String], _ folderResolved: [String]) -> [String]? {
                if PathRules.isInside(abs, folder: folder, style: .posix) { return Array(abs.dropFirst(folder.count)) }
                if resolve, PathRules.isInside(absResolved, folder: folderResolved, style: .posix) {
                    return Array(absResolved.dropFirst(folderResolved.count))
                }
                return nil
            }
            if let parts = below(base, resolve ? physical(projectsDir) : base) {
                let rel = PathRules.poolForm(parts)
                return rel == name ? nil : rel
            }
            if !homeParts.isEmpty, let parts = below(homeParts, resolve ? physical(home) : homeParts) {
                return "~/" + PathRules.poolForm(parts)
            }
            return "/" + abs.joined(separator: "/")
        case .windows:
            let abs = PathRules.components(absolutePath, style: style)
            let base = PathRules.components(projectsDir, style: style)
            if PathRules.isInside(abs, folder: base, style: style) {
                let rel = PathRules.poolForm(Array(abs.dropFirst(base.count)))
                return rel == name ? nil : rel
            }
            let homeParts = PathRules.components(home, style: style)
            if !homeParts.isEmpty, PathRules.isInside(abs, folder: homeParts, style: style) {
                return "~/" + PathRules.poolForm(Array(abs.dropFirst(homeParts.count)))
            }
            // Foundation may hand over `/D:/Projekte/x` or `D:/Projekte/x`: in the pool it must read as an absolute
            // Windows path (`D:\Projekte\x`), or this machine would take its own entry for one of another system.
            return PathRules.windowsNativePath(absolutePath)
        }
    }

    /// The folder of the project on this machine. A path in the style of another system (`isForeignPath`) is given
    /// back as it is – never joined to the projects folder; `hasUnsafePath` keeps every caller from using it.
    public func localPath(projectsDir: String) -> String {
        localPath(projectsDir: projectsDir, home: RelayboxPaths.home, style: .current)
    }

    /// `localPath(projectsDir:)` for a given home folder and path style (tests run both worlds).
    public func localPath(projectsDir: String, home: String, style: PathStyle) -> String {
        if let rel = relativePath, !rel.isEmpty {
            if PathRules.isAbsolute(rel, style: style) || PathRules.isForeignAbsolute(rel, style: style) { return rel }
            if style == .windows, rel.count > 2, PathRules.isTildePath(rel, style: style) {
                return PathRules.join(home, String(rel.dropFirst(2)), style: style)
            }
            if rel.hasPrefix("~/") { return home + String(rel.dropFirst()) }
            return PathRules.join(projectsDir, rel, style: style)
        }
        return PathRules.join(projectsDir, name, style: style)
    }

    /// The folder from the pool is a path in the style of another system (`C:\Projekte\p` on a Mac, `/Users/anna/p`
    /// under Windows): it belongs to another machine and doesn't exist here.
    public var isForeignPath: Bool { pathIsForeign(style: .current) }

    /// `isForeignPath` for a given path style.
    public func pathIsForeign(style: PathStyle) -> Bool {
        guard let rel = relativePath else { return false }
        return PathRules.isForeignAbsolute(rel, style: style)
    }

    /// The folder from the pool can't be used here: it has a `..` element (split at `/` and `\`), or it is a path of
    /// another system (`isForeignPath`). Relaybox doesn't use it at all (the pool is shared, and such a path could
    /// point anywhere on this machine – or, joined to the projects folder, to a wrong place).
    public var hasUnsafePath: Bool { pathIsUnsafe(style: .current) }

    /// `hasUnsafePath` for a given path style.
    public func pathIsUnsafe(style: PathStyle) -> Bool {
        guard let rel = relativePath else { return false }
        return rel.split(whereSeparator: { $0 == "/" || $0 == "\\" }).contains("..") || pathIsForeign(style: style)
    }

    /// The local folder lies inside the projects folder – the only place Relaybox creates (clones) folders by itself.
    /// Compared as written (`.` and `//` removed) and once more with the symlinks of the existing part resolved
    /// (`/tmp` → `/private/tmp`). Foundation's `standardizedFileURL` isn't used: it drops `/private` only for paths that
    /// exist, so a folder still to be cloned and its existing projects folder would never match. Part by part
    /// (`PathRules.isInside`; under Windows without regard to case); a path of another system is never inside.
    public func isInsideProjectsDir(_ projectsDir: String) -> Bool {
        isInsideProjectsDir(projectsDir, home: RelayboxPaths.home, style: .current)
    }

    /// `isInsideProjectsDir(_:)` for a given home folder and path style. Symlinks are only resolved for the style of
    /// this system.
    public func isInsideProjectsDir(_ projectsDir: String, home: String, style: PathStyle) -> Bool {
        guard !pathIsForeign(style: style) else { return false }
        let path = localPath(projectsDir: projectsDir, home: home, style: style)
        if PathRules.isInside(Self.lexicalComponents(path, style: style), folder: Self.lexicalComponents(projectsDir, style: style), style: style) {
            return true
        }
        guard style == .current else { return false }
        return PathRules.isInside(Self.physicalComponents(path), folder: Self.physicalComponents(projectsDir), style: style)
    }

    /// The elements of an absolute path without `.` and empty ones; `..` removes the element before it
    /// (`PathRules.components`).
    static func lexicalComponents(_ path: String, style: PathStyle = .current) -> [String] {
        PathRules.components(path, style: style)
    }

    /// Like `lexicalComponents`, with the deepest existing folder of the path resolved by `realpath` (POSIX; under
    /// Windows the written parts).
    static func physicalComponents(_ path: String) -> [String] {
        #if os(Windows)
        return lexicalComponents(path)
        #else
        var existing = lexicalComponents(path)
        var rest: [String] = []
        while true {
            let candidate = "/" + existing.joined(separator: "/")
            if let resolved = realpath(candidate, nil) {
                defer { free(resolved) }
                return lexicalComponents(String(cString: resolved)) + rest
            }
            guard let last = existing.popLast() else { return rest }
            rest.insert(last, at: 0)
        }
        #endif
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
    /// Asked on the pool's reader thread (`PoolFile.folderExists`): a pool that doesn't answer in time is not „missing“
    /// – it counts as there, and the run is `stalled` (every further access says that the pool doesn't answer).
    public var poolFolderExists: Bool {
        (try? PoolFile.folderExists(URL(fileURLWithPath: Self.expandTilde(poolPath)))) ?? true
    }

    /// `~/.config/relaybox/config` – or the file named by `RELAYBOX_CONFIG` (an absolute path), so tests and scripts
    /// can read and write a configuration of their own without touching the real one. A value that is set but no
    /// absolute path (empty, relative – a typo in a script) never falls back to the real file: it gives nil – nothing is
    /// read (`loadFile` is empty) and nothing written (`ConfigError.unusableLocation`); `rb` stops before with
    /// `configVariableProblem`.
    public static var configURL: URL? {
        configURL(environment: ProcessInfo.processInfo.environment)
    }

    /// `configURL` for a given environment.
    public static func configURL(environment: [String: String]) -> URL? {
        if let raw = environment["RELAYBOX_CONFIG"] {
            let path = PathRules.expandTilde(raw.trimmingCharacters(in: .whitespaces), home: RelayboxPaths.home(environment: environment))
            return PathRules.isAbsolute(path) ? URL(fileURLWithPath: path) : nil
        }
        return RelayboxPaths.configDir(environment: environment).appendingPathComponent("config")
    }

    /// Why `RELAYBOX_CONFIG` can't be used (set, but no absolute path), or nil.
    public static var configVariableProblem: String? {
        configVariableProblem(environment: ProcessInfo.processInfo.environment)
    }

    /// `configVariableProblem` for a given environment.
    public static func configVariableProblem(environment: [String: String]) -> String? {
        guard let raw = environment["RELAYBOX_CONFIG"], configURL(environment: environment) == nil else { return nil }
        return "RELAYBOX_CONFIG muss ein absoluter Pfad sein (gesetzt: „\(raw)“) – sonst ohne die Variable starten."
    }

    /// The machine's own host name (as `hostname` prints it), made fit for refs (`HostInfo.machineName`). Unlike
    /// `ProcessInfo.hostName`, which may answer with a reverse-DNS name that changes with the network, this stays the
    /// same – parked refs keep their name.
    public static func defaultMachineName() -> String {
        HostInfo.machineName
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

    public enum ConfigError: LocalizedError, Equatable, Sendable {
        /// A value that can't stand between `"…"` in the file (a quote or a line break) – nothing was written.
        case invalidPath(String)
        /// `RELAYBOX_CONFIG` is set, but no absolute path (`configURL` is nil) – nothing was written.
        case unusableLocation

        public var errorDescription: String? {
            switch self {
            case .invalidPath:
                "Der Pfad enthält ein Anführungszeichen oder einen Zeilenumbruch – bitte einen anderen Ordner wählen."
            case .unusableLocation:
                RelayboxConfig.configVariableProblem
                    ?? "Die Konfigurationsdatei dieses Rechners lässt sich nicht finden – es wurde nichts geschrieben."
            }
        }
    }

    /// The values exactly as they stand in the file (`POOL`, `PROJECTS`, `MACHINE` …): no `~` resolved, no
    /// environment variables laid over them. Empty when there is no file.
    public static func loadFile(from url: URL? = configURL) -> [String: String] {
        var map: [String: String] = [:]
        guard let url, let raw = try? String(contentsOf: url, encoding: .utf8) else { return map }
        for line in TextLines.split(raw) {
            guard let (key, value) = parseLine(line) else { continue }
            map[key] = value
        }
        return map
    }

    /// `KEY="value"` (or `KEY=value`, `KEY='value'`) – nil for empty lines and comments. A `\r` (a line end written
    /// under Windows) doesn't belong to the value.
    private static func parseLine(_ line: String) -> (String, String)? {
        let t = line.trimmingCharacters(in: TextLines.blanks)
        if t.isEmpty || t.hasPrefix("#") { return nil }
        guard let eq = t.firstIndex(of: "=") else { return nil }
        let k = String(t[..<eq]).trimmingCharacters(in: .whitespaces)
        var v = String(t[t.index(after: eq)...]).trimmingCharacters(in: .whitespaces)
        if v.count >= 2, (v.hasPrefix("\"") && v.hasSuffix("\"")) || (v.hasPrefix("'") && v.hasSuffix("'")) {
            v = String(v.dropFirst().dropLast())
        }
        return (k, v)
    }

    /// The configuration as Relaybox uses it: the file's values with `~` resolved, `RELAYBOX_POOL` and
    /// `RELAYBOX_PROJECTS` laid over them. nil without a pool.
    public static func load(from url: URL? = configURL) -> RelayboxConfig? {
        let envPool = ProcessInfo.processInfo.environment["RELAYBOX_POOL"]
        let envProjects = ProcessInfo.processInfo.environment["RELAYBOX_PROJECTS"]
        let map = loadFile(from: url).mapValues(expandTilde)
        let pool = envPool.map(expandTilde) ?? map["POOL"] ?? ""
        guard !pool.isEmpty else { return nil }
        let projects = envProjects.map(expandTilde) ?? map["PROJECTS"] ?? URL(fileURLWithPath: RelayboxPaths.home).appendingPathComponent("Developer").path
        let machine = map["MACHINE"].map(sanitizedMachineName).flatMap { $0.isEmpty ? nil : $0 } ?? defaultMachineName()
        return RelayboxConfig(poolPath: pool, projectsDir: projects, machineName: machine)
    }

    /// Writes `POOL`, `PROJECTS` and `MACHINE` – each only when a value is given – into the file. Every other line of it
    /// (comments, settings of newer versions) stays as it is. Refuses values with a quote or a line break
    /// (`ConfigError.invalidPath`) and a configuration file that can't be found (`ConfigError.unusableLocation`)
    /// without writing anything.
    public static func saveFile(pool: String?, projects: String?, machine: String?, to url: URL? = configURL) throws {
        guard let url else { throw ConfigError.unusableLocation }
        let values: [(String, String)] = [("POOL", pool), ("PROJECTS", projects), ("MACHINE", machine)].compactMap { key, value in
            value.map { (key, $0) }
        }
        for (_, value) in values where value.contains("\"") || value.contains(where: \.isNewline) {
            throw ConfigError.invalidPath(value)
        }
        var lines: [String] = []
        if let raw = try? String(contentsOf: url, encoding: .utf8) {
            // line ends written under Windows (`\r\n`) are read along; the file is always written with `\n`
            lines = TextLines.split(raw)
            while lines.last?.isEmpty == true { lines.removeLast() }
        }
        if lines.isEmpty { lines = ["# Relaybox local configuration (per machine)"] }
        for (key, value) in values {
            let line = "\(key)=\"\(value)\""
            if let idx = lines.firstIndex(where: { parseLine($0)?.0 == key }) {
                lines[idx] = line
                // a key written twice by hand: the first one now holds the value, the others would win on reading
                lines = lines.enumerated().filter { $0.offset <= idx || parseLine($0.element)?.0 != key }.map(\.element)
            } else {
                lines.append(line)
            }
        }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try PoolFile.writeAtomically(Data((lines.joined(separator: "\n") + "\n").utf8), to: url)
    }

    public func save(to url: URL? = RelayboxConfig.configURL) throws {
        try Self.saveFile(pool: poolPath, projects: projectsDir, machine: machineName, to: url)
    }

    /// Writes `key="value"` into the file of this machine (nil removes the key); every other line stays. Refuses a value
    /// with a quote or a line break (`ConfigError.invalidPath`) and a file that can't be found.
    public static func setFileValue(_ key: String, _ value: String?, to url: URL? = configURL) throws {
        guard let url else { throw ConfigError.unusableLocation }
        if let value, value.contains("\"") || value.contains(where: \.isNewline) { throw ConfigError.invalidPath(value) }
        var lines: [String] = []
        if let raw = try? String(contentsOf: url, encoding: .utf8) {
            lines = TextLines.split(raw)
            while lines.last?.isEmpty == true { lines.removeLast() }
        }
        lines.removeAll { parseLine($0)?.0 == key }
        if let value { lines.append("\(key)=\"\(value)\"") }
        if lines.isEmpty { lines = ["# Relaybox local configuration (per machine)"] }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try PoolFile.writeAtomically(Data((lines.joined(separator: "\n") + "\n").utf8), to: url)
    }

    /// `~` and `~/…` (under Windows also `~\…`) with the home folder in front (`PathRules.expandTilde`).
    public static func expandTilde(_ path: String) -> String {
        PathRules.expandTilde(path, home: RelayboxPaths.home)
    }
}

/// Lines of a small text file Relaybox reads (configuration, `projects.conf`, `.git/info/exclude`): line ends may be
/// `\n`, `\r\n` (written under Windows) or a lone `\r`. Relaybox itself always writes `\n`.
enum TextLines {
    /// The lines of `text`, split at every line end (`\n`, `\r\n`, `\r`) – without the line ends. Text ending with a
    /// line end gives an empty last element, like `components(separatedBy: "\n")`.
    static func split(_ text: String) -> [String] {
        // „\r\n“ is one Character in Swift: unify the line ends on the scalars before splitting
        let unified = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        return unified.components(separatedBy: "\n")
    }

    /// True when `text` ends with a line end (`\n`, `\r\n` or `\r`) – or is empty.
    static func endsWithLineEnd(_ text: String) -> Bool {
        guard let last = text.unicodeScalars.last else { return true }
        return last == "\n" || last == "\r"
    }

    /// Spaces, tabs and `\r` – what is trimmed around a line's content.
    static var blanks: CharacterSet { CharacterSet.whitespaces.union(CharacterSet(charactersIn: "\r")) }
}
