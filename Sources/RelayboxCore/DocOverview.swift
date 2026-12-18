import Foundation

// MARK: - What `rb doku` shows and says (RF-92, RF-93)

/// Whether an item has documentation in the project and whether it still fits – from the file in the project folder
/// (found by its first line) and the item's history (`WorkItem.docState`).
public enum DocItemState: Equatable, Sendable {
    /// No documentation file and no `[doku:ok:…]` note.
    case missing
    /// The file is there; `path` relative to the project folder, `date` the `stand` of its first line (else the note's).
    case written(path: String, date: Date)
    /// There, but a build session or a review came after it was written.
    case outdated(path: String, date: Date)
    /// A note says it was written (`path`, `date`), but the file isn't in the project folder on this machine – written
    /// on another machine and not fetched yet, or removed.
    case notHere(path: String, date: Date)

    /// No documentation here (missing, or only noted).
    public var isMissing: Bool {
        switch self {
        case .missing, .notHere: true
        case .written, .outdated: false
        }
    }

    /// The line under the review badge in `rb show` and in the cockpit's details (RF-95): where the documentation lies
    /// and from when, that it is outdated, that it lies only on another machine so far, or – for an item that is done
    /// or reviewed (`documentable`) – that it is missing; nil otherwise (no line). `projectHere` false: the project
    /// folder itself isn't on this machine – then a noted documentation says so instead of „Stand holen“.
    public func line(tag: String, documentable: Bool, projectHere: Bool = true, timeZone: TimeZone = .current) -> String? {
        switch self {
        case .written(let path, let date):
            return "Doku: \(path) (\(ItemDoc.day(date, timeZone: timeZone)))"
        case .outdated(_, let date):
            return "Doku: veraltet – seit dem \(ItemDoc.day(date, timeZone: timeZone)) wurde weitergebaut (rb doku \(tag))"
        case .notHere(let path, _):
            return projectHere ? "Doku: \(path) – auf diesem Rechner noch nicht da (Stand holen)"
                : "Doku: \(path) – der Projektordner ist nicht auf diesem Rechner"
        case .missing:
            return documentable ? "Doku: fehlt (rb doku \(tag))" : nil
        }
    }

    /// The documentation file is in the project folder on this machine (written or outdated) – it can be shown.
    public var canShow: Bool {
        switch self {
        case .written, .outdated: true
        case .missing, .notHere: false
        }
    }
}

/// The documentation files of one kind in a project, by the ID in their first line (`DocPaths.existing` for many at
/// once: each file's first line is read only once).
public struct DocIndex: Sendable {
    /// ID → the file (the first by name when several name the same ID).
    public var files: [String: URL]
    /// ID → the first line of that file.
    public var headers: [String: DocHeader]

    public init(files: [String: URL] = [:], headers: [String: DocHeader] = [:]) {
        self.files = files
        self.headers = headers
    }

    /// The `*.md` in `<ordner>/vorhaben` (or `features`) of `projectDir` whose first line is a header of `kind`. Links are
    /// passed over; a folder that resolves outside the project gives an empty index, like `DocPaths.existing`.
    public static func read(kind: DocKind, projectDir: URL, settings: DocSettings) -> DocIndex {
        guard DocPaths.folderProblem(settings.folder) == nil else { return DocIndex() }
        let dir = projectDir.appendingPathComponent(DocPaths.folder(kind, settings: settings), isDirectory: true)
        guard DocPaths.isInsideAfterResolving(dir.path, projectDir: projectDir.path),
              let names = try? FileManager.default.contentsOfDirectory(atPath: dir.path) else { return DocIndex() }
        var index = DocIndex()
        for name in names.sorted() where name.lowercased().hasSuffix(".md") {
            let file = dir.appendingPathComponent(name)
            guard let header = DocPaths.header(of: file), header.kind == kind, index.files[header.id] == nil else { continue }
            index.files[header.id] = file
            index.headers[header.id] = header
        }
        return index
    }

    /// The path of `id`'s file relative to the project folder (`docs/vorhaben/V-12-….md`), nil without one.
    public func relativePath(of id: String, kind: DocKind, settings: DocSettings) -> String? {
        files[id].map { DocPaths.folder(kind, settings: settings) + "/" + $0.lastPathComponent }
    }
}

/// The overview of `rb doku` and the sentences around writing – one place for `rb`, and later the cockpit and the app.
public enum DocOverview {
    /// One line of the overview.
    public struct Row: Equatable, Sendable {
        public enum Kind: Equatable, Sendable {
            case item
            /// A feature: how many of its items have documentation, of how many.
            case feature(documented: Int, total: Int)
        }

        public var kind: Kind
        public var tag: String
        public var title: String
        public var state: DocItemState

        public init(kind: Kind, tag: String, title: String, state: DocItemState) {
            self.kind = kind
            self.tag = tag
            self.title = title
            self.state = state
        }
    }

    /// Said when nothing is to be documented yet.
    public static let nothingYet = "Noch nichts zu dokumentieren – die Doku entsteht, wenn ein Vorhaben geprüft oder fertig ist."

    /// The line under the overview.
    public static let writeHint = "Schreiben lassen: rb doku <V-Nr|F-Nr>"

    /// The line under the overview when a feature documentation is outdated (the overview itself writes nothing).
    public static let refreshHint = "Auffrischen (ohne KI): rb doku auffrischen"

    /// Whether `rows` hold an outdated feature documentation.
    public static func hasOutdatedFeature(_ rows: [Row]) -> Bool {
        rows.contains { row in
            guard case .feature = row.kind, case .outdated = row.state else { return false }
            return true
        }
    }

    /// Said in grey after a documentation was written.
    public static let travelsWithProject = "Sie gehört zum Projekt und reist mit dem nächsten „Stand sichern“."

    /// Whether `item` belongs into the overview: done, or its newest review passed – and not discarded.
    public static func isDocumentable(_ item: WorkItem) -> Bool {
        guard !item.isDiscarded else { return false }
        if item.stage == .done { return true }
        if case .passed = item.reviewBadge { return true }
        return false
    }

    /// The state of `item`'s documentation: the file in the project folder (`index`, nil when the folder isn't here) and
    /// the item's notes. A file whose item was built on or reviewed after its `[doku:ok:…]` note is outdated; a file
    /// without a note (written by an older run, or by someone whose note didn't travel) counts as written.
    public static func state(of item: WorkItem, index: DocIndex?, settings: DocSettings) -> DocItemState {
        let noted = item.docState
        if let index, let path = index.relativePath(of: item.id, kind: .vorhaben, settings: settings) {
            switch noted {
            case .outdated(_, let date):
                return .outdated(path: path, date: index.headers[item.id]?.stand ?? date)
            case .written(_, let date):
                return .written(path: path, date: index.headers[item.id]?.stand ?? date)
            case .none:
                return .written(path: path, date: index.headers[item.id]?.stand ?? item.updated)
            }
        }
        switch noted {
        case .none: return .missing
        case .written(let path, let date), .outdated(let path, let date): return .notHere(path: path, date: date)
        }
    }

    /// The state of `item`'s documentation in `projectDir` (nil: the folder isn't on this machine).
    public static func state(of item: WorkItem, projectDir: URL?, settings: DocSettings) -> DocItemState {
        state(of: item, index: projectDir.map { DocIndex.read(kind: .vorhaben, projectDir: $0, settings: settings) },
              settings: settings)
    }

    /// The rows of the overview: the items that are done or reviewed (by number), then every feature (by number) with
    /// the count of its items that have documentation. `projectDir` nil: the folder isn't on this machine – only the
    /// notes tell.
    public static func rows(items: [WorkItem], features: [Feature], projectDir: URL?, settings: DocSettings) -> [Row] {
        let itemIndex = projectDir.map { DocIndex.read(kind: .vorhaben, projectDir: $0, settings: settings) }
        let featureIndex = projectDir.map { DocIndex.read(kind: .feature, projectDir: $0, settings: settings) }
        let live = items.filter { !$0.isDiscarded }
        var rows: [Row] = []
        for item in live.filter(isDocumentable).sorted(by: byNumber) {
            rows.append(Row(kind: .item, tag: item.tag, title: item.title,
                            state: state(of: item, index: itemIndex, settings: settings)))
        }
        for feature in features.filter({ !$0.isDiscarded }).sorted(by: { ($0.number ?? .max, $0.id) < ($1.number ?? .max, $1.id) }) {
            let own = live.filter { $0.featureID == feature.id }
            let documented = own.filter { !state(of: $0, index: itemIndex, settings: settings).isMissing }.count
            // read only: an outdated feature documentation is „nicht aktuell“, never refreshed here (RF-94)
            let featureState: DocItemState
            if let projectDir, let index = featureIndex {
                let docs = itemIndex.map { FeatureDoc.itemFiles(for: own, projectDir: projectDir, settings: settings, index: $0) }
                let fallback = feature.updated ?? feature.created
                switch FeatureDoc.status(feature: feature, items: live, projectDir: projectDir, settings: settings, docs: docs,
                                         index: index) {
                case .missing: featureState = .missing
                case .current(let path, let date), .changedByHand(let path, let date):
                    featureState = .written(path: path, date: date ?? fallback)
                case .outdated(let path, let date): featureState = .outdated(path: path, date: date ?? fallback)
                }
            } else {
                featureState = .missing
            }
            rows.append(Row(kind: .feature(documented: documented, total: own.count), tag: feature.tag, title: feature.title,
                            state: featureState))
        }
        return rows
    }

    /// The two columns after tag and title: the state (`✓ 16.12.2026`, `veraltet`, `fehlt`, `nicht hier`) and what
    /// follows it (the path, why, for a feature how many of its items have documentation).
    public static func columns(_ row: Row, timeZone: TimeZone = .current) -> (state: String, detail: String) {
        var state: String
        var detail: String
        switch row.state {
        case .written(let path, let date):
            state = "✓ " + ItemDoc.day(date, timeZone: timeZone)
            detail = path
        case .outdated(let path, _):
            if case .feature = row.kind {
                state = "nicht aktuell"
                detail = path
            } else {
                state = "veraltet"
                detail = "seit der Doku wurde weitergebaut"
            }
        case .missing:
            state = "fehlt"
            detail = ""
        case .notHere(let path, let date):
            state = "nicht hier"
            detail = "\(path) vom \(ItemDoc.day(date, timeZone: timeZone)) – auf diesem Rechner nicht im Doku-Ordner"
        }
        if case .feature(let documented, let total) = row.kind {
            let count = "(\(documented) von \(total) Vorhaben dokumentiert)"
            detail = detail.isEmpty ? count : detail + "  " + count
        }
        return (state, detail)
    }

    private static func byNumber(_ a: WorkItem, _ b: WorkItem) -> Bool {
        (a.isBug ? 1 : 0, a.number ?? .max, a.id) < (b.isBug ? 1 : 0, b.number ?? .max, b.id)
    }

    // MARK: The head line

    /// The word for `when` in the head line and in `rb doku wann`.
    public static func word(_ when: DocSettings.When) -> String { when.rawValue }

    /// „KI: Claude Code, Modell sonnet“ – the AI that documents in this project and its model; „, nur hier“ when the
    /// project differs from all projects in either. An invalid entry for the project, an AI that can't document
    /// (Copilot, also inherited from the builder) or an invalid stored model say so with the command that mends it.
    /// `drives`: `TaskPool.drives(project:)`, `all`: the same without a project.
    public static func driveWords(project: String, drives: EffectiveDrives, all: EffectiveDrives, models: ModelSettings) -> String {
        if drives.problem(.doku) != nil {
            return "KI: ungültig eingetragen – rb antriebe setzen doku <KI> -p \(DriveMessages.name(project))"
        }
        let drive = drives.config.effectiveDocument
        if drives.documentProblem != nil {
            return "KI: nicht möglich mit \(drive.label) – rb antriebe setzen doku <KI>"
        }
        let resolved = ModelChoice.resolve(role: .doku, drive: drive.cliSlug, project: project, explicit: nil, settings: models)
        var text = "KI: \(drive.label)"
        switch resolved.source {
        case .invalid:
            text += ", Modell ungültig eingetragen"
        default:
            if let model = resolved.model, AIRunner.takesModel(drive) { text += ", Modell \(model.value)" }
        }
        let modelHere: Bool
        if case .project = resolved.source { modelHere = true } else { modelHere = false }
        if drive != all.config.effectiveDocument || modelHere { text += ", nur hier" }
        return text
    }

    /// The head line: „Doku · wetterstation“ and in brackets folder, when to write and the AI.
    public static func head(project: String, settings: DocSettings, driveWords: String) -> (title: String, details: String) {
        ("Doku · \(project)", "(Ordner: \(settings.folder) · nach bestandener Prüfung: \(word(settings.when)) · \(driveWords))")
    }

    // MARK: Sentences around writing

    /// „Claude Code (Modell sonnet)“ – the model only when the AI takes one.
    public static func driveLabel(_ drive: DriveKind, model: ModelName?) -> String {
        guard let model, AIRunner.takesModel(drive) else { return drive.label }
        return "\(drive.label) (Modell \(model.value))"
    }

    /// The line before a run.
    public static func startLine(tag: String, drive: DriveKind, model: ModelName?) -> String {
        "Doku zu \(tag) mit \(driveLabel(drive, model: model)) …"
    }

    /// Asked before documenting an item that is neither done nor reviewed (end of input = no).
    public static func stillInWorkQuestion(tag: String) -> String {
        "\(tag) ist noch in Arbeit. Trotzdem dokumentieren?"
    }

    /// Asked before writing over a documentation changed by hand (end of input = no).
    public static func manualEditQuestion(tag: String, path: String, overwrites: Bool = true) -> String {
        overwrites
            ? "Die Doku zu \(tag) wurde von Hand geändert (\(path)). Neu schreiben lassen? Die Änderungen gehen dabei verloren."
            : "Die Doku zu \(tag) wurde von Hand geändert (\(path)). Neu schreiben lassen? Die neue Doku übernimmt die "
                + "Änderungen nicht – die bisherige Datei bleibt liegen."
    }

    /// Asked once per project, before its first documentation (end of input = no).
    public static func firstDocQuestion(project: String, folder: String) -> String {
        "Die Doku wird Teil des Projekts „\(project)“ (Ordner \(folder)/) und ist für alle sichtbar, die das Repo lesen "
            + "können. Die Doku-KI bekommt dafür Beschreibung, Kriterien und Verlauf des Vorhabens. Fortfahren?"
    }

    /// After a passed review with `fragen` (Enter = yes, end of input = no).
    public static func afterReviewQuestion(tag: String, drive: DriveKind, model: ModelName?) -> String {
        "Doku zu \(tag) jetzt von \(driveLabel(drive, model: model)) schreiben lassen?"
    }

    /// The grey line instead of the question (`nie`, or the answer no).
    public static func laterLine(tag: String) -> String {
        "Doku: rb doku \(tag)"
    }

    /// The grey line when the documentation can't be written now (AI not installed, locked, invalid entry …).
    public static func skippedLine(reason: String, tag: String) -> String {
        "Doku übersprungen: \(withoutFinalStop(reason)). Später: rb doku \(tag)"
    }

    /// The grey line after `rb fertig` when the documentation is missing, older than the last state or so far only on
    /// another machine (`projectHere` false: the project folder isn't here at all – nothing to say then); nil otherwise.
    public static func doneHint(state: DocItemState, tag: String, projectHere: Bool = true) -> String? {
        switch state {
        case .missing: "Doku fehlt noch: rb doku \(tag)"
        case .notHere: projectHere ? "Doku liegt bisher nur auf einem anderen Rechner – erst Stand holen: rb sync" : nil
        case .outdated: "Doku ist älter als der letzte Stand: rb doku \(tag)"
        case .written: nil
        }
    }

    /// Said when there is no documentation to show.
    public static func noDocYet(tag: String) -> String {
        "Zu \(tag) gibt es noch keine Doku – schreiben lassen: rb doku \(tag)"
    }

    /// The answer to `rb doku ordner`.
    public static func savedFolder(project: String, folder: String) -> String {
        "Gespeichert: Die Doku von \(project) liegt unter \(folder)/."
    }

    /// Added when documentation lies in the folder used before.
    public static func oldFolderKept(_ folder: String) -> String {
        "Die vorhandenen Dokus bleiben unter \(folder)/ – verschiebe sie bei Bedarf selbst; Relaybox findet sie dort nicht mehr."
    }

    /// Added to `rb doku ordner` in a shared backlog.
    public static let forEveryone = "Das gilt für alle im Projekt."

    /// The answer to `rb doku wann`.
    public static func savedWhen(_ when: DocSettings.When) -> String {
        switch when {
        case .immer: "Gespeichert: Nach bestandener Prüfung schreibt rb die Doku ohne Rückfrage."
        case .fragen: "Gespeichert: Nach bestandener Prüfung fragt rb, ob die Doku geschrieben werden soll."
        case .nie: "Gespeichert: Nach bestandener Prüfung schreibt rb keine Doku von selbst – nur mit rb doku."
        }
    }

    /// Added to `rb doku wann` in a shared backlog.
    public static let onlyForYou = "Das gilt nur für dich."

    /// Whether `projectDir` holds any documentation file of Relaybox (a first line it wrote) under the folder of
    /// `settings` – before the first one `rb` says once that it becomes part of the project.
    public static func hasAnyDoc(projectDir: URL, settings: DocSettings) -> Bool {
        DocKind.allCases.contains { !DocIndex.read(kind: $0, projectDir: projectDir, settings: settings).files.isEmpty }
    }

    /// A reason as part of a longer sentence: without its final full stop.
    static func withoutFinalStop(_ text: String) -> String {
        text.hasSuffix(".") ? String(text.dropLast()) : text
    }

    /// The sentence when `drive` can't document, with the command that mends it (`rb`): „…: rb antriebe setzen doku <KI>“.
    public static func blockedSentence(_ problem: String) -> String {
        withoutFinalStop(problem) + ": rb antriebe setzen doku <KI>"
    }
}

// MARK: - Words of the Mac app (RF-96)

/// What the Mac app says about the documentation – in the inspector of an item, in the sheet „Doku …“ of a project and
/// at the item's feature. The app has no tests of its own: its words live here. No `rb` commands in them – the app
/// starts `rb doku` itself (visibly in the Terminal) and has its own buttons.
public enum DocAppText {
    /// The state beside „Doku“ in the inspector. `projectHere` false: the project folder isn't on this Mac.
    public static func state(_ state: DocItemState, projectHere: Bool = true, timeZone: TimeZone = .current) -> String {
        switch state {
        case .written(_, let date): "Geschrieben am \(ItemDoc.day(date, timeZone: timeZone))"
        case .outdated: "Veraltet – seitdem wurde weitergebaut"
        case .missing: "Noch keine"
        case .notHere(_, let date):
            projectHere
                ? "Am \(ItemDoc.day(date, timeZone: timeZone)) auf einem anderen Rechner geschrieben – hier noch nicht da (erst „Stand holen“)"
                : "Am \(ItemDoc.day(date, timeZone: timeZone)) geschrieben – das Projekt liegt nicht auf diesem Mac"
        }
    }

    /// „Schreiben lassen“, or with a documentation in the project folder „Neu schreiben lassen“.
    public static func writeButton(_ state: DocItemState) -> String {
        state.canShow ? "Neu schreiben lassen" : "Schreiben lassen"
    }

    /// The button „Schreiben lassen“ stands out: the item is done or reviewed and its documentation is missing or
    /// outdated. For an item still in work it is there, but plain.
    public static func writeStandsOut(_ state: DocItemState, documentable: Bool) -> Bool {
        guard documentable else { return false }
        switch state {
        case .missing, .notHere, .outdated: return true
        case .written: return false
        }
    }

    /// The tooltip of „Schreiben lassen“ / „Neu schreiben lassen“.
    public static func writeHelp(tag: String, documentable: Bool) -> String {
        documentable
            ? "Die Doku-KI liest das Projekt und beschreibt \(tag) – läuft sichtbar im Terminal, dort stehen auch die Rückfragen"
            : "\(tag) ist noch in Arbeit – das Terminal fragt, ob trotzdem dokumentiert werden soll"
    }

    /// The line about the item's feature: „Feature F-3 · Auswertung“.
    public static func featureLine(tag: String, title: String) -> String {
        "Feature \(tag) · \(title)"
    }

    /// The tooltip of „Feature-Doku öffnen“ while there is none.
    public static func noFeatureDoc(tag: String) -> String {
        "Zu \(tag) gibt es noch keine Feature-Doku – sie entsteht mit der ersten Vorhaben-Doku des Features"
    }

    /// The tooltip of „Überblick schreiben lassen“.
    public static let overviewHelp =
        "Die Doku-KI fasst die Vorhaben-Dokus des Features zu einem Überblick zusammen – läuft sichtbar im Terminal"

    /// The title of the sheet „Doku …“ of a project.
    public static func sheetTitle(project: String) -> String {
        "Doku von „\(project)“"
    }

    /// The choices of „Nach bestandener Prüfung“.
    public static func whenChoice(_ when: DocSettings.When) -> String {
        switch when {
        case .fragen: "Fragen"
        case .immer: "Immer schreiben"
        case .nie: "Nicht von selbst"
        }
    }

    /// Grey under „Nach bestandener Prüfung“.
    public static let whenOnlyForYou = "Gilt nur für dich."

    /// Grey under the folder when the backlog of the project is shared.
    public static let folderForEveryone = "Der Ordner gilt für alle, die am Projekt arbeiten."

    /// The note at the bottom of the sheet.
    public static let sheetNote = "Die Doku liegt im Projekt und reist mit „Stand sichern“. Wer sie schreibt, steht in den "
        + "Einstellungen unter „Dokumentieren“ – oder, wenn dieses Projekt abweicht, unter „KI und Modelle für dieses Projekt …“."

    /// Shown when the stored folder can't be used (the field then shows the default).
    public static let storedFolderInvalid = "Der eingetragene Doku-Ordner geht nicht – bitte hier einen neuen eintragen."

    /// In the inspector when the stored folder can't be used.
    public static let storedFolderInvalidHere = "Der eingetragene Doku-Ordner geht nicht – neu setzen unter „Doku …“ im Menü des Projekts."

    /// Said when the documentation file isn't there any more, or no program opens Markdown files.
    public static let cannotOpen = "Die Doku ließ sich nicht öffnen – „Im Finder zeigen“ hilft weiter."

    /// Shown when `doku.json` couldn't be read (lies only online, no answer, no JSON): nothing can be saved then.
    public static func settingsUnreadable(_ reason: String) -> String {
        "Die Doku-Einstellung des Projekts ist gerade nicht lesbar (\(DocOverview.withoutFinalStop(reason))) – "
            + "es wird nichts gespeichert."
    }

    /// Said after the folder was saved; with the old folder still holding documentation, that it stays there.
    public static func savedFolder(folder: String, oldFolderWithDocs: String?) -> String {
        var text = "Gespeichert: Die Doku liegt unter \(folder)/."
        if let old = oldFolderWithDocs { text += " " + DocOverview.oldFolderKept(old) }
        return text
    }
}
