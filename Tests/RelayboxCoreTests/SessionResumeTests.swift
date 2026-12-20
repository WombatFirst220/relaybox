import XCTest
@testable import RelayboxCore

/// V-2: continuing an item's last AI session.
final class SessionResumeTests: XCTestCase {
    private let id = "0f2c9a4e-1b2c-4d5e-8f90-123456789abc"

    func testSessionIDShape() {
        XCTAssertTrue(SessionResume.isSessionID(id))
        XCTAssertTrue(SessionResume.isSessionID("abcdef12"))
        XCTAssertFalse(SessionResume.isSessionID("kurz"))
        XCTAssertFalse(SessionResume.isSessionID("a b c d e f g h"))
        XCTAssertFalse(SessionResume.isSessionID("abc&rm -rf"))
        XCTAssertFalse(SessionResume.isSessionID("äöüäöüäöü"))
        XCTAssertFalse(SessionResume.isSessionID(String(repeating: "a", count: 81)))
    }

    func testSessionNoteCarriesTheIDAndOlderPairsStay() {
        let note = WorkItem.sessionNote(drive: .claude, machine: "m", model: ModelName("opus"), startCommit: "1a2b3c4d5e6f",
                                        sessionID: id)
        XCTAssertEqual(note.text, "[entwickelt-mit:claude] Sitzung gestartet (Modell: opus · ab: 1a2b3c4d5e6f · Sitzung: \(id))")
        XCTAssertEqual(note.sessionID, id)
        XCTAssertEqual(note.model, "opus")
        XCTAssertEqual(note.startCommit, "1a2b3c4d5e6f")
        // an invalid ID is never written
        let bad = WorkItem.sessionNote(drive: .claude, machine: "m", sessionID: "x y")
        XCTAssertEqual(bad.text, "[entwickelt-mit:claude] Sitzung gestartet")
    }

    func testAddingTheIDAfterwards() {
        let plain = WorkItem.sessionNote(drive: .codex, machine: "m")
        XCTAssertEqual(plain.addingSessionID(id).text, "[entwickelt-mit:codex] Sitzung gestartet (Sitzung: \(id))")
        let withSuffix = WorkItem.sessionNote(drive: .codex, machine: "m", startCommit: "abcdef1")
        let added = withSuffix.addingSessionID(id)
        XCTAssertEqual(added.text, "[entwickelt-mit:codex] Sitzung gestartet (ab: abcdef1 · Sitzung: \(id))")
        XCTAssertEqual(added.startCommit, "abcdef1")
        XCTAssertEqual(added.sessionID, id)
        // a second ID or an invalid one changes nothing
        XCTAssertEqual(added.addingSessionID("ffffffff-0000").text, added.text)
        XCTAssertEqual(plain.addingSessionID("$(boom)").text, plain.text)
        // the review state still sees a session
        XCTAssertEqual(added.kind, .sessionStarted(.codex))
    }

    func testLastResumableSessionIsTheNewestOfThisMachine() {
        var item = WorkItem(number: 3, project: "P", title: "T")
        item.notes = [
            WorkItem.sessionNote(drive: .claude, machine: "hier", sessionID: "11111111-aaaa"),
            WorkItem.sessionNote(drive: .codex, machine: "dort", sessionID: "22222222-bbbb"),
            WorkItem.sessionNote(drive: .copilot, machine: "hier", sessionID: "33333333-cccc"),
            WorkItem.sessionNote(drive: .agy, machine: "hier"),
        ]
        XCTAssertEqual(SessionResume.last(of: item, machine: "hier")?.id, "11111111-aaaa")
        XCTAssertEqual(SessionResume.last(of: item, machine: "hier")?.drive, .claude)
        XCTAssertEqual(SessionResume.last(of: item, machine: "dort")?.drive, .codex)
        XCTAssertNil(SessionResume.last(of: item, machine: "anders"))
    }

    func testArgumentsForNewAndContinuedSessions() {
        let model = ModelName("m1")
        // a new claude session gets the ID Relaybox chose
        XCTAssertEqual(AIRunner.interactiveArguments(for: .claude, prompt: "Bau", model: model, session: .preset(id)),
                       ["--model", "m1", "--session-id", id, "Bau"])
        XCTAssertEqual(AIRunner.interactiveArguments(for: .claude, prompt: nil, session: .preset(id), extra: ["--permission-mode", "plan"]),
                       ["--permission-mode", "plan", "--session-id", id])
        // continue
        XCTAssertEqual(AIRunner.interactiveArguments(for: .claude, prompt: nil, model: model, session: .resume(id)),
                       ["--model", "m1", "--resume", id])
        XCTAssertEqual(AIRunner.interactiveArguments(for: .codex, prompt: nil, model: model, session: .resume(id), extra: ["-s", "read-only"]),
                       ["resume", "-m", "m1", "-s", "read-only", id])
        XCTAssertEqual(AIRunner.interactiveArguments(for: .agy, prompt: nil, session: .resume(id)), ["--conversation", id])
        // Copilot can't continue: a new session
        XCTAssertEqual(AIRunner.interactiveArguments(for: .copilot, prompt: "x", session: .resume(id)), ["-i", "x"])
        // an ID from the pool that isn't one is never passed
        XCTAssertEqual(AIRunner.interactiveArguments(for: .claude, prompt: nil, session: .resume("--dangerous x")), [])
        // the older form is unchanged
        XCTAssertEqual(AIRunner.arguments(for: .agy, prompt: "-x", interactive: true), ["-i", " -x"])
        XCTAssertEqual(SessionResume.freshStart(for: .claude, makeID: { "abcdefgh" }), .preset("abcdefgh"))
        XCTAssertEqual(SessionResume.freshStart(for: .codex), .fresh)
    }

    func testCodexSessionIsFoundByFolderAndTime() throws {
        let home = try tempDir()
        defer { try? FileManager.default.removeItem(at: home) }
        let day = home.appendingPathComponent(".codex/sessions/2026/12/20")
        try FileManager.default.createDirectory(at: day, withIntermediateDirectories: true)
        let start = Date()
        func session(_ name: String, id: String, cwd: String, began: Date) throws {
            let stamp = ISO8601DateFormatter().string(from: began)
            let line = #"{"timestamp":"\#(stamp)","type":"session_meta","payload":{"id":"\#(id)","timestamp":"\#(stamp)","cwd":"\#(cwd)"}}"#
            try (line + "\n{\"type\":\"other\"}\n").write(to: day.appendingPathComponent(name), atomically: true, encoding: .utf8)
        }
        let project = try tempDir()
        defer { try? FileManager.default.removeItem(at: project) }
        try session("a.jsonl", id: "aaaaaaaa-1111", cwd: "/somewhere/else", began: start.addingTimeInterval(2))
        try session("b.jsonl", id: "bbbbbbbb-2222", cwd: project.path, began: start.addingTimeInterval(-3600))
        XCTAssertNil(SessionResume.discover(drive: .codex, cwd: project.path, since: start, home: home.path, environment: [:]))
        try session("c.jsonl", id: "cccccccc-3333", cwd: project.path, began: start.addingTimeInterval(3))
        XCTAssertEqual(SessionResume.discover(drive: .codex, cwd: project.path, since: start, home: home.path, environment: [:]),
                       "cccccccc-3333")
        // CODEX_HOME wins
        XCTAssertNil(SessionResume.discover(drive: .codex, cwd: project.path, since: start, home: home.path,
                                            environment: ["CODEX_HOME": home.appendingPathComponent("leer").path]))
    }

    func testAgySessionOnlyWhenExactlyOneChanged() throws {
        let home = try tempDir()
        defer { try? FileManager.default.removeItem(at: home) }
        let folder = home.appendingPathComponent(".gemini/antigravity-cli/conversations")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let old = folder.appendingPathComponent("11111111-0000-0000-0000-000000000000.db")
        try Data("x".utf8).write(to: old)
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-3600)], ofItemAtPath: old.path)
        let start = Date()
        XCTAssertNil(SessionResume.discover(drive: .agy, cwd: "/x", since: start, home: home.path, environment: [:]))
        try Data("y".utf8).write(to: folder.appendingPathComponent("22222222-0000-0000-0000-000000000000.db"))
        XCTAssertEqual(SessionResume.discover(drive: .agy, cwd: "/x", since: start, home: home.path, environment: [:]),
                       "22222222-0000-0000-0000-000000000000")
        try Data("z".utf8).write(to: folder.appendingPathComponent("33333333-0000-0000-0000-000000000000.db"))
        XCTAssertNil(SessionResume.discover(drive: .agy, cwd: "/x", since: start, home: home.path, environment: [:]))
    }

    func testQuestionWords() {
        let now = Date()
        let r = SessionResume.Resumable(drive: .claude, id: id, model: nil, date: now.addingTimeInterval(-2 * 3600 - 5))
        XCTAssertEqual(SessionResume.question(r, now: now), "Letzte Sitzung mit Claude Code (vor 2 Std.) fortsetzen?")
        XCTAssertEqual(SessionResume.ago(now.addingTimeInterval(-30), now: now), "gerade eben")
        XCTAssertEqual(SessionResume.ago(now.addingTimeInterval(-600), now: now), "vor 10 Min.")
        XCTAssertEqual(SessionResume.ago(now.addingTimeInterval(-3 * 86400), now: now), "vor 3 Tagen")
    }

    private func tempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("relaybox-sitzung-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }
}
