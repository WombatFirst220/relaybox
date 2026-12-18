import Foundation
import XCTest
@testable import RelayboxCore

/// The overview of `rb doku`, the head line with the documenting AI of the project and the sentences around writing
/// (RF-92, RF-93).
final class DocOverviewTests: XCTestCase {
    private var tmp: URL!
    private var projectDir: URL!
    private let start = Date(timeIntervalSince1970: 1_800_000_000)
    private let utc = TimeZone(identifier: "UTC")!

    override func setUpWithError() throws {
        tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("relaybox-dokuliste-\(UUID().uuidString)")
        projectDir = tmp.appendingPathComponent("wetterstation")
        try FileManager.default.createDirectory(at: projectDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tmp)
    }

    private func note(_ text: String, minutes: Double) -> ItemNote {
        ItemNote(date: start.addingTimeInterval(minutes * 60), machine: "buero-mac", text: text)
    }

    private func item(_ number: Int, _ title: String, stage: Stage = .ideas, notes: [ItemNote] = [], feature: String? = nil,
                      bug: Bool = false) -> WorkItem {
        WorkItem(id: "id-\(bug ? "b" : "v")\(number)", number: number, project: "wetterstation", title: title, stage: stage,
                 isBug: bug, featureID: feature, notes: notes, updated: start)
    }

    /// Writes a documentation file as Relaybox does (first line with the ID).
    @discardableResult
    private func writeDoc(kind: DocKind, id: String, name: String, folder: String = "docs", stand: Date? = nil) throws -> URL {
        let dir = projectDir.appendingPathComponent(folder).appendingPathComponent(kind.subfolder)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = dir.appendingPathComponent(name)
        try Data(DocPaths.compose(kind: kind, id: id, stand: stand ?? start, body: "# Doku\n").utf8).write(to: file)
        return file
    }

    private let passed = "[pruefung:ok:codex] Gut"

    // MARK: Which items, which state

    func testOnlyDoneOrReviewedItemsCount() {
        XCTAssertTrue(DocOverview.isDocumentable(item(1, "a", stage: .done)))
        XCTAssertTrue(DocOverview.isDocumentable(item(2, "b", stage: .build, notes: [note(passed, minutes: 1)])))
        XCTAssertFalse(DocOverview.isDocumentable(item(3, "c", stage: .build)))
        XCTAssertFalse(DocOverview.isDocumentable(item(4, "d", stage: .build, notes: [note("[pruefung:zurueck:codex] Nein", minutes: 1)])))
        // built again after the passed review: no longer reviewed
        XCTAssertFalse(DocOverview.isDocumentable(item(5, "e", stage: .build, notes: [
            note(passed, minutes: 1), note("[entwickelt-mit:claude] Sitzung gestartet", minutes: 2),
        ])))
        var discarded = item(6, "f", stage: .done)
        discarded.isDiscarded = true
        XCTAssertFalse(DocOverview.isDocumentable(discarded))
    }

    func testStateFromFileAndNotes() throws {
        let settings = DocSettings()
        let written = note(DocMarker.written(drive: .claude, model: nil, path: "docs/vorhaben/V-1-alt.md"), minutes: 5)
        let a = item(1, "Messwerte", stage: .done, notes: [written])
        // the note alone: written elsewhere, not here
        XCTAssertEqual(DocOverview.state(of: a, projectDir: projectDir, settings: settings),
                       .notHere(path: "docs/vorhaben/V-1-alt.md", date: written.date))
        XCTAssertEqual(DocOverview.state(of: a, projectDir: nil, settings: settings),
                       .notHere(path: "docs/vorhaben/V-1-alt.md", date: written.date))
        // the file is found by its ID (also under another name); the date is its stand
        let stand = start.addingTimeInterval(3600)
        try writeDoc(kind: .vorhaben, id: a.id, name: "V-1-messwerte.md", stand: stand)
        XCTAssertEqual(DocOverview.state(of: a, projectDir: projectDir, settings: settings),
                       .written(path: "docs/vorhaben/V-1-messwerte.md", date: stand))
        // built on after it
        var later = a
        later.notes.append(note("[entwickelt-mit:claude] Sitzung gestartet", minutes: 10))
        XCTAssertEqual(DocOverview.state(of: later, projectDir: projectDir, settings: settings),
                       .outdated(path: "docs/vorhaben/V-1-messwerte.md", date: stand))
        // a file without a note (an older run, a note that didn't travel) counts as written
        let b = item(2, "Export", stage: .done)
        try writeDoc(kind: .vorhaben, id: b.id, name: "V-2-export.md")
        XCTAssertEqual(DocOverview.state(of: b, projectDir: projectDir, settings: settings),
                       .written(path: "docs/vorhaben/V-2-export.md", date: start))
        // nothing
        XCTAssertEqual(DocOverview.state(of: item(3, "Zeitzone", stage: .done), projectDir: projectDir, settings: settings), .missing)
        // another folder: the files under docs/ aren't found there
        XCTAssertEqual(DocOverview.state(of: b, projectDir: projectDir, settings: DocSettings(folder: "doku")), .missing)
    }

    func testRowsListItemsThenFeaturesWithCounts() throws {
        let settings = DocSettings()
        let feature = Feature(id: "feat-3", number: 3, project: "wetterstation", title: "Auswertung", created: start)
        let other = Feature(id: "feat-1", number: 1, project: "wetterstation", title: "Anzeige", created: start)
        var gone = Feature(id: "feat-9", number: 9, project: "wetterstation", title: "Weg", created: start)
        gone.isDiscarded = true
        let v12 = item(12, "Messwerte als Diagramm", stage: .done, feature: feature.id)
        let v9 = item(9, "Export als CSV", stage: .done, notes: [
            note(DocMarker.written(drive: .claude, model: nil, path: "docs/vorhaben/V-9-export-als-csv.md"), minutes: 1),
            note("[entwickelt-mit:claude] Sitzung gestartet", minutes: 2),
        ], feature: feature.id)
        let v13 = item(13, "Noch offen", stage: .build, feature: feature.id)
        let b4 = item(4, "Zeitzone falsch", stage: .done, bug: true)
        try writeDoc(kind: .vorhaben, id: v12.id, name: "V-12-messwerte-als-diagramm.md")
        try writeDoc(kind: .vorhaben, id: v9.id, name: "V-9-export-als-csv.md")
        try writeDoc(kind: .feature, id: feature.id, name: "F-3-auswertung.md")

        let rows = DocOverview.rows(items: [b4, v13, v12, v9], features: [feature, gone, other], projectDir: projectDir,
                                    settings: settings)
        XCTAssertEqual(rows.map(\.tag), ["V-9", "V-12", "B-4", "F-1", "F-3"], "items by number, bugs after, then features")
        XCTAssertEqual(rows[0].state, .outdated(path: "docs/vorhaben/V-9-export-als-csv.md", date: start))
        XCTAssertEqual(rows[1].state, .written(path: "docs/vorhaben/V-12-messwerte-als-diagramm.md", date: start))
        XCTAssertEqual(rows[2].state, .missing)
        XCTAssertEqual(rows[3].kind, .feature(documented: 0, total: 0))
        XCTAssertEqual(rows[3].state, .missing)
        // V-13 is in the feature but not done: it counts to the total, not to the documented
        XCTAssertEqual(rows[4].kind, .feature(documented: 2, total: 3))
        // a feature documentation that doesn't fit its items (here: only „# Doku“) is „nicht aktuell“ (RF-94)
        XCTAssertEqual(rows[4].state, .outdated(path: "docs/features/F-3-auswertung.md", date: start))
        XCTAssertTrue(DocOverview.hasOutdatedFeature(rows))
        XCTAssertFalse(DocOverview.hasOutdatedFeature(Array(rows.prefix(4))))

        XCTAssertEqual(DocOverview.columns(rows[1], timeZone: utc).state, "✓ 15.01.2027")
        XCTAssertEqual(DocOverview.columns(rows[1], timeZone: utc).detail, "docs/vorhaben/V-12-messwerte-als-diagramm.md")
        XCTAssertEqual(DocOverview.columns(rows[0], timeZone: utc).state, "veraltet")
        XCTAssertEqual(DocOverview.columns(rows[0], timeZone: utc).detail, "seit der Doku wurde weitergebaut")
        XCTAssertEqual(DocOverview.columns(rows[2], timeZone: utc).state, "fehlt")
        XCTAssertEqual(DocOverview.columns(rows[2], timeZone: utc).detail, "")
        XCTAssertEqual(DocOverview.columns(rows[4], timeZone: utc).state, "nicht aktuell")
        XCTAssertEqual(DocOverview.columns(rows[4], timeZone: utc).detail,
                       "docs/features/F-3-auswertung.md  (2 von 3 Vorhaben dokumentiert)")
        XCTAssertEqual(DocOverview.columns(rows[3], timeZone: utc).detail, "(0 von 0 Vorhaben dokumentiert)")
        let away = DocOverview.Row(kind: .item, tag: "V-1", title: "x", state: .notHere(path: "docs/vorhaben/V-1.md", date: start))
        XCTAssertEqual(DocOverview.columns(away, timeZone: utc).state, "nicht hier")
        XCTAssertEqual(DocOverview.columns(away, timeZone: utc).detail,
                       "docs/vorhaben/V-1.md vom 15.01.2027 – auf diesem Rechner nicht im Doku-Ordner")

        // nothing done, no features: nothing to show
        XCTAssertTrue(DocOverview.rows(items: [v13], features: [], projectDir: projectDir, settings: settings).isEmpty)
        // without the project folder only the notes tell
        let noFolder = DocOverview.rows(items: [v12, v9], features: [], projectDir: nil, settings: settings)
        XCTAssertEqual(noFolder.map(\.state), [.notHere(path: "docs/vorhaben/V-9-export-als-csv.md", date: start.addingTimeInterval(60)),
                                               .missing])
    }

    func testIndexPassesOverLinksForeignFilesAndOtherKinds() throws {
        let settings = DocSettings()
        try writeDoc(kind: .vorhaben, id: "id-1", name: "b.md")
        try writeDoc(kind: .vorhaben, id: "id-1", name: "a.md")
        let dir = projectDir.appendingPathComponent("docs/vorhaben")
        try Data("# Von Hand\n".utf8).write(to: dir.appendingPathComponent("notiz.md"))
        try FileManager.default.createSymbolicLink(at: dir.appendingPathComponent("link.md"),
                                                   withDestinationURL: dir.appendingPathComponent("a.md"))
        // a feature header in the items' folder isn't an item's documentation
        let feature = DocPaths.compose(kind: .feature, id: "id-2", stand: start, body: "x")
        try Data(feature.utf8).write(to: dir.appendingPathComponent("f.md"))
        let index = DocIndex.read(kind: .vorhaben, projectDir: projectDir, settings: settings)
        XCTAssertEqual(Set(index.files.keys), ["id-1"])
        XCTAssertEqual(index.files["id-1"]?.lastPathComponent, "a.md", "the first by name")
        XCTAssertEqual(index.relativePath(of: "id-1", kind: .vorhaben, settings: settings), "docs/vorhaben/a.md")
        XCTAssertTrue(DocIndex.read(kind: .feature, projectDir: projectDir, settings: settings).files.isEmpty)
    }

    func testAnyDocBeforeTheFirstQuestion() throws {
        let settings = DocSettings()
        XCTAssertFalse(DocOverview.hasAnyDoc(projectDir: projectDir, settings: settings))
        let dir = projectDir.appendingPathComponent("docs/vorhaben")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data("# Von Hand\n".utf8).write(to: dir.appendingPathComponent("V-1.md"))
        XCTAssertFalse(DocOverview.hasAnyDoc(projectDir: projectDir, settings: settings), "a file without Relaybox's line")
        try writeDoc(kind: .feature, id: "f", name: "F-1.md")
        XCTAssertTrue(DocOverview.hasAnyDoc(projectDir: projectDir, settings: settings))
        XCTAssertFalse(DocOverview.hasAnyDoc(projectDir: projectDir, settings: DocSettings(folder: "doku")))
    }

    // MARK: The head line

    private func drives(_ cli: CLIDriveConfig, project: [DriveRole: String] = [:]) -> (EffectiveDrives, EffectiveDrives) {
        let settings = DriveSettings(perProject: project.isEmpty ? [:] : ["wetterstation": project])
        return (DriveChoice.effective(cli: cli, project: "wetterstation", settings: settings),
                DriveChoice.effective(cli: cli, project: nil, settings: settings))
    }

    func testDriveWordsNameTheProjectsAIAndModel() {
        let cli = CLIDriveConfig(develop: .claude, review: .codex)
        var (here, all) = drives(cli)
        XCTAssertEqual(DocOverview.driveWords(project: "wetterstation", drives: here, all: all, models: ModelSettings()),
                       "KI: Claude Code", "the builder documents")
        let models = ModelSettings(global: [.doku: ["claude": "sonnet"]])
        XCTAssertEqual(DocOverview.driveWords(project: "wetterstation", drives: here, all: all, models: models),
                       "KI: Claude Code, Modell sonnet")
        let projectModel = ModelSettings(perProject: ["wetterstation": [.doku: ["claude": "haiku"]]])
        XCTAssertEqual(DocOverview.driveWords(project: "wetterstation", drives: here, all: all, models: projectModel),
                       "KI: Claude Code, Modell haiku, nur hier")
        let broken = ModelSettings(global: [.doku: ["claude": "a b"]])
        XCTAssertEqual(DocOverview.driveWords(project: "wetterstation", drives: here, all: all, models: broken),
                       "KI: Claude Code, Modell ungültig eingetragen")

        (here, all) = drives(cli, project: [.doku: "agy"])
        XCTAssertEqual(DocOverview.driveWords(project: "wetterstation", drives: here, all: all, models: ModelSettings()),
                       "KI: Antigravity (Gemini), nur hier")
        // bau-ki with the project's builder Codex
        (here, all) = drives(CLIDriveConfig(develop: .claude, review: .codex, document: .agy), project: [.bauen: "codex", .doku: "bau-ki"])
        XCTAssertEqual(DocOverview.driveWords(project: "wetterstation", drives: here, all: all, models: ModelSettings()),
                       "KI: ChatGPT (Codex), nur hier")
        // the same AI as for all projects, entered for the project: not „nur hier“
        (here, all) = drives(CLIDriveConfig(develop: .claude, review: .codex, document: .agy), project: [.doku: "agy"])
        XCTAssertEqual(DocOverview.driveWords(project: "wetterstation", drives: here, all: all, models: ModelSettings()),
                       "KI: Antigravity (Gemini)")
    }

    func testDriveWordsSayWhenNoAICanDocument() {
        // Copilot inherited from the builder
        var (here, all) = drives(CLIDriveConfig(develop: .copilot, review: .codex))
        XCTAssertEqual(DocOverview.driveWords(project: "wetterstation", drives: here, all: all, models: ModelSettings()),
                       "KI: nicht möglich mit GitHub Copilot – rb antriebe setzen doku <KI>")
        // Copilot from the project's builder
        (here, all) = drives(CLIDriveConfig(develop: .claude, review: .codex), project: [.bauen: "copilot"])
        XCTAssertEqual(DocOverview.driveWords(project: "wetterstation", drives: here, all: all, models: ModelSettings()),
                       "KI: nicht möglich mit GitHub Copilot – rb antriebe setzen doku <KI>")
        // an invalid entry for the project
        (here, all) = drives(CLIDriveConfig(), project: [.doku: "copilot"])
        XCTAssertEqual(DocOverview.driveWords(project: "wetterstation", drives: here, all: all, models: ModelSettings()),
                       "KI: ungültig eingetragen – rb antriebe setzen doku <KI> -p wetterstation")
    }

    func testHead() {
        let head = DocOverview.head(project: "wetterstation", settings: DocSettings(folder: "doku", when: .immer),
                                    driveWords: "KI: Claude Code, Modell sonnet")
        XCTAssertEqual(head.title, "Doku · wetterstation")
        XCTAssertEqual(head.details, "(Ordner: doku · nach bestandener Prüfung: immer · KI: Claude Code, Modell sonnet)")
    }

    // MARK: Sentences

    func testSentences() {
        XCTAssertEqual(DocOverview.startLine(tag: "V-12", drive: .claude, model: ModelName("sonnet")),
                       "Doku zu V-12 mit Claude Code (Modell sonnet) …")
        XCTAssertEqual(DocOverview.startLine(tag: "V-12", drive: .codex, model: nil), "Doku zu V-12 mit ChatGPT (Codex) …")
        XCTAssertEqual(DocOverview.afterReviewQuestion(tag: "V-12", drive: .claude, model: ModelName("sonnet")),
                       "Doku zu V-12 jetzt von Claude Code (Modell sonnet) schreiben lassen?")
        XCTAssertEqual(DocOverview.stillInWorkQuestion(tag: "V-12"), "V-12 ist noch in Arbeit. Trotzdem dokumentieren?")
        XCTAssertEqual(DocOverview.manualEditQuestion(tag: "V-12", path: "docs/vorhaben/V-12-x.md"),
                       "Die Doku zu V-12 wurde von Hand geändert (docs/vorhaben/V-12-x.md). Neu schreiben lassen? Die Änderungen gehen dabei verloren.")
        XCTAssertEqual(DocOverview.firstDocQuestion(project: "wetterstation", folder: "docs"),
                       "Die Doku wird Teil des Projekts „wetterstation“ (Ordner docs/) und ist für alle sichtbar, die das Repo lesen "
                           + "können. Die Doku-KI bekommt dafür Beschreibung, Kriterien und Verlauf des Vorhabens. Fortfahren?")
        XCTAssertEqual(DocOverview.laterLine(tag: "V-12"), "Doku: rb doku V-12")
        XCTAssertEqual(DocOverview.skippedLine(reason: "Claude Code ist auf diesem Rechner nicht installiert.", tag: "V-12"),
                       "Doku übersprungen: Claude Code ist auf diesem Rechner nicht installiert. Später: rb doku V-12")
        XCTAssertEqual(DocOverview.doneHint(state: .missing, tag: "V-12"), "Doku fehlt noch: rb doku V-12")
        XCTAssertEqual(DocOverview.doneHint(state: .notHere(path: "x", date: start), tag: "V-12"),
                       "Doku liegt bisher nur auf einem anderen Rechner – erst Stand holen: rb sync")
        XCTAssertNil(DocOverview.doneHint(state: .notHere(path: "x", date: start), tag: "V-12", projectHere: false),
                     "the project folder isn't here: written elsewhere, nothing to do here")
        XCTAssertEqual(DocOverview.doneHint(state: .outdated(path: "x", date: start), tag: "V-12"),
                       "Doku ist älter als der letzte Stand: rb doku V-12")
        XCTAssertNil(DocOverview.doneHint(state: .written(path: "x", date: start), tag: "V-12"))
        XCTAssertEqual(DocOverview.noDocYet(tag: "V-12"), "Zu V-12 gibt es noch keine Doku – schreiben lassen: rb doku V-12")
        XCTAssertEqual(DocOverview.noDocYet(tag: "F-3"), "Zu F-3 gibt es noch keine Doku – schreiben lassen: rb doku F-3")
        XCTAssertEqual(DocOverview.savedFolder(project: "wetterstation", folder: "doku"),
                       "Gespeichert: Die Doku von wetterstation liegt unter doku/.")
        XCTAssertEqual(DocOverview.oldFolderKept("docs"),
                       "Die vorhandenen Dokus bleiben unter docs/ – verschiebe sie bei Bedarf selbst; Relaybox findet sie dort nicht mehr.")
        XCTAssertEqual(DocOverview.savedWhen(.immer), "Gespeichert: Nach bestandener Prüfung schreibt rb die Doku ohne Rückfrage.")
        XCTAssertEqual(DocOverview.savedWhen(.fragen), "Gespeichert: Nach bestandener Prüfung fragt rb, ob die Doku geschrieben werden soll.")
        XCTAssertEqual(DocOverview.savedWhen(.nie),
                       "Gespeichert: Nach bestandener Prüfung schreibt rb keine Doku von selbst – nur mit rb doku.")
        XCTAssertEqual(DocOverview.blockedSentence(DriveRules.documentProblem(.copilot) ?? ""),
                       "GitHub Copilot kann Relaybox nicht auf „nur lesen“ stellen – bitte für Dokumentieren eine andere KI wählen: "
                           + "rb antriebe setzen doku <KI>")
    }

    // MARK: The line in rb show and in the cockpit (RF-95)

    func testTheDocumentationLineForEveryState() {
        let path = "docs/vorhaben/V-12-messwerte-als-diagramm.md"
        XCTAssertEqual(DocItemState.written(path: path, date: start).line(tag: "V-12", documentable: true, timeZone: utc),
                       "Doku: docs/vorhaben/V-12-messwerte-als-diagramm.md (15.01.2027)")
        XCTAssertEqual(DocItemState.outdated(path: path, date: start).line(tag: "V-12", documentable: true, timeZone: utc),
                       "Doku: veraltet – seit dem 15.01.2027 wurde weitergebaut (rb doku V-12)")
        XCTAssertEqual(DocItemState.missing.line(tag: "V-12", documentable: true, timeZone: utc), "Doku: fehlt (rb doku V-12)")
        XCTAssertEqual(DocItemState.notHere(path: path, date: start).line(tag: "V-12", documentable: true, timeZone: utc),
                       "Doku: docs/vorhaben/V-12-messwerte-als-diagramm.md – auf diesem Rechner noch nicht da (Stand holen)")
        XCTAssertEqual(DocItemState.notHere(path: path, date: start).line(tag: "V-12", documentable: true, projectHere: false,
                                                                          timeZone: utc),
                       "Doku: docs/vorhaben/V-12-messwerte-als-diagramm.md – der Projektordner ist nicht auf diesem Rechner")
        // an item still being built without documentation: no line
        XCTAssertNil(DocItemState.missing.line(tag: "V-12", documentable: false, timeZone: utc))
        // but a documentation written while it was still being built is named
        XCTAssertNotNil(DocItemState.written(path: path, date: start).line(tag: "V-12", documentable: false, timeZone: utc))
        XCTAssertTrue(DocItemState.written(path: path, date: start).canShow)
        XCTAssertTrue(DocItemState.outdated(path: path, date: start).canShow)
        XCTAssertFalse(DocItemState.notHere(path: path, date: start).canShow)
        XCTAssertFalse(DocItemState.missing.canShow)
    }

    // MARK: The words of the Mac app (RF-96)

    func testAppWordsForEachState() {
        let day = Date(timeIntervalSince1970: 1_797_408_000) // 16.12.2026, 08:00 UTC
        let path = "docs/vorhaben/V-12-messwerte-als-diagramm.md"
        XCTAssertEqual(DocAppText.state(.written(path: path, date: day), timeZone: utc), "Geschrieben am 16.12.2026")
        XCTAssertEqual(DocAppText.state(.outdated(path: path, date: day), timeZone: utc), "Veraltet – seitdem wurde weitergebaut")
        XCTAssertEqual(DocAppText.state(.missing, timeZone: utc), "Noch keine")
        XCTAssertEqual(DocAppText.state(.notHere(path: path, date: day), timeZone: utc),
                       "Am 16.12.2026 auf einem anderen Rechner geschrieben – hier noch nicht da (erst „Stand holen“)")
        XCTAssertEqual(DocAppText.state(.notHere(path: path, date: day), projectHere: false, timeZone: utc),
                       "Am 16.12.2026 geschrieben – das Projekt liegt nicht auf diesem Mac")
        XCTAssertEqual(DocAppText.writeButton(.written(path: path, date: day)), "Neu schreiben lassen")
        XCTAssertEqual(DocAppText.writeButton(.outdated(path: path, date: day)), "Neu schreiben lassen")
        XCTAssertEqual(DocAppText.writeButton(.missing), "Schreiben lassen")
        XCTAssertEqual(DocAppText.writeButton(.notHere(path: path, date: day)), "Schreiben lassen")
        // stands out only for an item that is done or reviewed and lacks a current documentation
        XCTAssertTrue(DocAppText.writeStandsOut(.missing, documentable: true))
        XCTAssertTrue(DocAppText.writeStandsOut(.outdated(path: path, date: day), documentable: true))
        XCTAssertFalse(DocAppText.writeStandsOut(.written(path: path, date: day), documentable: true))
        XCTAssertFalse(DocAppText.writeStandsOut(.missing, documentable: false))
        XCTAssertEqual(DocSettings.When.allCases.map(DocAppText.whenChoice), ["Fragen", "Immer schreiben", "Nicht von selbst"])
        XCTAssertEqual(DocAppText.sheetTitle(project: "wetterstation"), "Doku von „wetterstation“")
        XCTAssertEqual(DocAppText.savedFolder(folder: "doku", oldFolderWithDocs: nil), "Gespeichert: Die Doku liegt unter doku/.")
        XCTAssertEqual(DocAppText.savedFolder(folder: "doku", oldFolderWithDocs: "docs"),
                       "Gespeichert: Die Doku liegt unter doku/. Die vorhandenen Dokus bleiben unter docs/ – verschiebe sie bei Bedarf selbst; Relaybox findet sie dort nicht mehr.")
        // the app's words never name an `rb` command
        let texts = [DocAppText.sheetNote, DocAppText.storedFolderInvalid, DocAppText.storedFolderInvalidHere, DocAppText.cannotOpen, DocAppText.overviewHelp,
                     DocAppText.noFeatureDoc(tag: "F-3"), DocAppText.writeHelp(tag: "V-12", documentable: true),
                     DocAppText.writeHelp(tag: "V-12", documentable: false), DocAppText.settingsUnreadable("kein gültiges JSON.")]
        for text in texts { XCTAssertFalse(text.contains("rb "), text) }
        XCTAssertEqual(DocAppText.settingsUnreadable("kein gültiges JSON."),
                       "Die Doku-Einstellung des Projekts ist gerade nicht lesbar (kein gültiges JSON) – es wird nichts gespeichert.")
    }
}
