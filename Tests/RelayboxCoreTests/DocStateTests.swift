import Foundation
import XCTest
@testable import RelayboxCore

/// The markers of the documentation (`[doku:ok:…]`, `[doku:fehler:…]`), the documentation state of an item and the
/// state of the project a session started from (`ab:` at the session note) – RF-89.
final class DocStateTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    private func note(_ text: String, minutes: Double = 0) -> ItemNote {
        ItemNote(date: start.addingTimeInterval(minutes * 60), machine: "buero-mac", text: text)
    }

    private func item(_ notes: [ItemNote]) -> WorkItem {
        var item = WorkItem(number: 12, project: "wetterstation", title: "Messwerte als Diagramm")
        item.notes = notes
        return item
    }

    // MARK: Markers

    func testMarkersKindsAndEverydayWords() {
        let written = DocMarker.written(drive: .claude, model: ModelName("sonnet"),
                                        path: "docs/vorhaben/V-12-messwerte-als-diagramm.md")
        XCTAssertEqual(written, "[doku:ok:claude] docs/vorhaben/V-12-messwerte-als-diagramm.md (Modell: sonnet)")
        XCTAssertEqual(note(written).kind, .documented(by: "claude"))
        XCTAssertEqual(note(written).model, "sonnet")
        XCTAssertEqual(note(written).displayText,
                       "Doku geschrieben (Claude Code, Modell sonnet): docs/vorhaben/V-12-messwerte-als-diagramm.md")

        let withoutModel = DocMarker.written(drive: .codex, model: nil, path: "docs/vorhaben/V-1.md")
        XCTAssertEqual(withoutModel, "[doku:ok:codex] docs/vorhaben/V-1.md")
        XCTAssertEqual(note(withoutModel).displayText, "Doku geschrieben (ChatGPT (Codex)): docs/vorhaben/V-1.md")

        let failed = DocMarker.failed(drive: .agy, sentence: "Die KI hat Dateien verändert:\nREADME.md")
        XCTAssertEqual(failed, "[doku:fehler:agy] Die KI hat Dateien verändert: README.md", "one line")
        XCTAssertEqual(note(failed).kind, .documentationFailed(by: "agy"))
        XCTAssertEqual(note(failed).displayText, "Doku nicht geschrieben (Antigravity (Gemini)): Die KI hat Dateien verändert: README.md")

        // a sentence that ends in a bracket stays whole
        let bracket = note("[doku:fehler:claude] Zeitgrenze erreicht (15 Minuten)")
        XCTAssertEqual(bracket.displayText, "Doku nicht geschrieben (Claude Code): Zeitgrenze erreicht (15 Minuten)")
        // an AI this version doesn't know keeps its name
        XCTAssertEqual(note("[doku:ok:neue-ki] docs/vorhaben/V-1.md").displayText, "Doku geschrieben (neue-ki): docs/vorhaben/V-1.md")
    }

    func testDriveNamesInDisplayMatchTheOtherMarkers() {
        // the same label as review notes use
        XCTAssertEqual(note("[doku:ok:agy] x.md").displayText, "Doku geschrieben (\(DriveKind.displayName("agy"))): x.md")
    }

    // MARK: docState

    func testDocState() {
        let session = note("[entwickelt-mit:claude] Sitzung gestartet (Modell: opus · ab: 1a2b3c4d5e6f)")
        let passed = note("[pruefung:ok:codex] Gut", minutes: 10)
        let doc = note(DocMarker.written(drive: .claude, model: ModelName("sonnet"), path: "docs/vorhaben/V-12-x.md"), minutes: 20)

        XCTAssertEqual(item([]).docState, .none)
        XCTAssertEqual(item([session, passed]).docState, .none, "no documentation")
        XCTAssertEqual(item([session, passed, doc]).docState, .written(path: "docs/vorhaben/V-12-x.md", date: doc.date))

        let laterSession = note("[entwickelt-mit:codex] Sitzung gestartet", minutes: 30)
        XCTAssertEqual(item([session, passed, doc, laterSession]).docState,
                       .outdated(path: "docs/vorhaben/V-12-x.md", date: doc.date), "built again after it")
        let laterReview = note("[pruefung:zurueck:codex] Test fehlt", minutes: 30)
        XCTAssertEqual(item([session, passed, doc, laterReview]).docState,
                       .outdated(path: "docs/vorhaben/V-12-x.md", date: doc.date), "reviewed again after it")

        let failure = note(DocMarker.failed(drive: .claude, sentence: "Zeitgrenze erreicht."), minutes: 40)
        XCTAssertEqual(item([session, passed, doc, failure]).docState,
                       .written(path: "docs/vorhaben/V-12-x.md", date: doc.date), "a failure changes nothing")
        XCTAssertEqual(item([session, passed, failure]).docState, .none)

        // the newest documentation counts
        let newer = note(DocMarker.written(drive: .claude, model: nil, path: "docs/vorhaben/V-12-neu.md"), minutes: 50)
        XCTAssertEqual(item([session, passed, doc, laterSession, newer]).docState,
                       .written(path: "docs/vorhaben/V-12-neu.md", date: newer.date))
        // free notes and the dienst's notes don't make it outdated
        XCTAssertEqual(item([doc, note("Kommentar", minutes: 60), note("[dienst:fertig:bauserver] x", minutes: 61)]).docState,
                       .written(path: "docs/vorhaben/V-12-x.md", date: doc.date))
    }

    func testDocNotesChangeNeitherBadgeNorBuilders() {
        let base = [note("[entwickelt-mit:claude] Sitzung gestartet (Modell: opus)"), note("[pruefung:ok:codex] Gut", minutes: 1)]
        let withDocs = base + [note(DocMarker.written(drive: .claude, model: nil, path: "docs/vorhaben/V-12.md"), minutes: 2),
                               note(DocMarker.failed(drive: .agy, sentence: "Keine Antwort."), minutes: 3)]
        XCTAssertEqual(item(withDocs).reviewBadge, item(base).reviewBadge)
        XCTAssertEqual(item(withDocs).reviewBadge, .passed(reviewer: "codex", summary: "Gut"))
        XCTAssertEqual(item(withDocs).reviewBadgeNoteID, item(base).reviewBadgeNoteID)
        XCTAssertEqual(item(withDocs).developerDrives, [.claude])
        XCTAssertEqual(item(withDocs).developerSessions, item(base).developerSessions)
    }

    // MARK: ab: at the session note

    func testSessionNoteCarriesTheStartCommit() {
        XCTAssertEqual(WorkItem.sessionNote(drive: .claude, machine: "m", model: ModelName("opus"),
                                            startCommit: "1a2b3c4d5e6f").text,
                       "[entwickelt-mit:claude] Sitzung gestartet (Modell: opus · ab: 1a2b3c4d5e6f)")
        XCTAssertEqual(WorkItem.sessionNote(drive: .codex, machine: "m", startCommit: "1a2b3c4d5e6f").text,
                       "[entwickelt-mit:codex] Sitzung gestartet (ab: 1a2b3c4d5e6f)")
        XCTAssertEqual(WorkItem.sessionNote(drive: .codex, machine: "m", startCommit: nil).text,
                       "[entwickelt-mit:codex] Sitzung gestartet", "no state: nothing")
        XCTAssertEqual(WorkItem.sessionNote(drive: .codex, machine: "m", startCommit: "kein-hash").text,
                       "[entwickelt-mit:codex] Sitzung gestartet", "never anything but hex digits")
        XCTAssertEqual(WorkItem.designSessionNote(drive: .claudeDesign, machine: "m", startCommit: "abcdef1").text,
                       "[entwickelt-mit:claude] Design-Sitzung gestartet (ab: abcdef1)")
        // the display stays as before
        let note = WorkItem.sessionNote(drive: .claude, machine: "m", model: ModelName("opus"), startCommit: "1a2b3c4d5e6f")
        XCTAssertEqual(note.displayText, "Sitzung mit Claude Code gestartet (Modell opus)")
        XCTAssertEqual(WorkItem.sessionNote(drive: .claude, machine: "m", startCommit: "1a2b3c4d5e6f").displayText,
                       "Sitzung mit Claude Code gestartet")
        XCTAssertEqual(WorkItem.designSessionNote(drive: .codex, machine: "m", startCommit: "abcdef1").displayText,
                       "Design-Sitzung mit ChatGPT (Codex) gestartet")
    }

    func testStartCommitIsRead() {
        XCTAssertEqual(note("[entwickelt-mit:claude] Sitzung gestartet (Modell: opus · ab: 1a2b3c4d)").startCommit, "1a2b3c4d")
        XCTAssertEqual(note("[entwickelt-mit:claude] Sitzung gestartet (ab: 1a2b3c4d)").startCommit, "1a2b3c4d")
        XCTAssertEqual(note("[entwickelt-mit:claude] Sitzung gestartet (ab: 1a2b3c4d · Modell: opus)").model, "opus")
        XCTAssertNil(note("[entwickelt-mit:claude] Sitzung gestartet (Modell: opus)").startCommit)
        XCTAssertNil(note("[entwickelt-mit:claude] Sitzung gestartet").startCommit)
        for nonsense in ["xyz1234", "1a2b3c", String(repeating: "a", count: 41), "1a2b 3c4d", "１２３４５６７"] {
            XCTAssertNil(note("[entwickelt-mit:claude] Sitzung gestartet (ab: \(nonsense))").startCommit, nonsense)
        }
        XCTAssertEqual(note("[entwickelt-mit:claude] Sitzung gestartet (ab: \(String(repeating: "f", count: 40)))").startCommit,
                       String(repeating: "f", count: 40))
    }

    func testFirstStartCommitIsTheOldest() {
        let a = note("[entwickelt-mit:claude] Sitzung gestartet (Modell: opus)")
        let b = note("[entwickelt-mit:codex] Sitzung gestartet (ab: bbbbbbbbbbbb)", minutes: 10)
        let c = note("[entwickelt-mit:claude] Sitzung gestartet (Modell: opus · ab: cccccccccccc)", minutes: 20)
        XCTAssertEqual(item([a, b, c]).firstStartCommit, "bbbbbbbbbbbb")
        // by date, also when the list isn't in order (merged notes)
        XCTAssertEqual(item([c, a, b]).firstStartCommit, "bbbbbbbbbbbb")
        XCTAssertNil(item([a]).firstStartCommit, "without any ab: nothing")
        XCTAssertNil(item([]).firstStartCommit)
        // only session notes count
        let review = note("[pruefung:ok:codex] (ab: aaaaaaaaaaaa) Gut", minutes: -10)
        XCTAssertEqual(item([review, b]).firstStartCommit, "bbbbbbbbbbbb")
    }

    // MARK: Older versions

    /// A copy of the note in Relaybox 1.0.1: only `id`, `date`, `machine`, `text`.
    private struct OldNote: Codable {
        var id: String
        var date: Date
        var machine: String
        var text: String
    }

    private struct OldItem: Codable {
        var id: String
        var title: String
        var notes: [OldNote]
    }

    func testOlderVersionReadsTheNewNotes() throws {
        let original = item([
            WorkItem.sessionNote(drive: .claude, machine: "buero-mac", model: ModelName("opus"), startCommit: "1a2b3c4d5e6f"),
            WorkItem.reviewNote(passed: true, reviewer: .codex, summary: "Gut", machine: "buero-mac"),
            ItemNote(machine: "buero-mac", text: DocMarker.written(drive: .claude, model: ModelName("sonnet"), path: "docs/vorhaben/V-12.md")),
            ItemNote(machine: "buero-mac", text: DocMarker.failed(drive: .agy, sentence: "Keine Antwort.")),
        ])
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(original)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let old = try decoder.decode(OldItem.self, from: data)
        XCTAssertEqual(old.notes.map(\.text), original.notes.map(\.text), "the notes survive as they are")
        // this version reads them back: builders and badge as without the new notes, model still read
        let back = try decoder.decode(WorkItem.self, from: data)
        XCTAssertEqual(back.developerDrives, [.claude])
        XCTAssertEqual(back.developerSessions, [DeveloperSession(drive: .claude, model: "opus")])
        XCTAssertEqual(back.reviewBadge, .passed(reviewer: "codex", summary: "Gut"))
        XCTAssertEqual(back.firstStartCommit, "1a2b3c4d5e6f")
        XCTAssertEqual(back.docState, .written(path: "docs/vorhaben/V-12.md", date: back.notes[2].date))
    }

    // MARK: git

    func testStartCommitFromGit() throws {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("relaybox-ab-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        XCTAssertNil(GitSync.startCommit(in: dir.path), "no repository")
        _ = GitSync.runGit(["init", "-q"], cwd: dir.path)
        XCTAssertNil(GitSync.startCommit(in: dir.path), "no commit yet")
        try "x\n".write(to: dir.appendingPathComponent("a.txt"), atomically: true, encoding: .utf8)
        _ = GitSync.runGit(["add", "a.txt"], cwd: dir.path)
        _ = GitSync.runGit(["-c", "user.name=Test", "-c", "user.email=test@example.invalid", "commit", "-q", "-m", "a"], cwd: dir.path)
        let head = GitSync.runGit(["rev-parse", "HEAD"], cwd: dir.path).stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        let short = try XCTUnwrap(GitSync.startCommit(in: dir.path))
        XCTAssertGreaterThanOrEqual(short.count, 12)
        XCTAssertTrue(head.hasPrefix(short))
    }
}
