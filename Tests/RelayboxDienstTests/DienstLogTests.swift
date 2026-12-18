import Foundation
import XCTest
import RelayboxCore
@testable import RelayboxDienst

/// Blackening log excerpts (`LogRedaction`) and tidying the logs (`DienstRunJournal.cleanUp`) – RF-58c.
final class DienstLogTests: XCTestCase {
    // MARK: LogRedaction

    func testKnownKeyPatternsAreBlackened() {
        let cases: [(String, String)] = [
            ("Schlüssel sk-ant-api03-AbCdEf_123-xyz9 im Log", "Schlüssel [geschwärzt] im Log"),
            ("OPENAI sk-proj-abcdefghijklmnopqrstuvwx.", "OPENAI [geschwärzt]."),
            ("token=ghp_abcdefghijklmnopqrstuvwxyz0123456789", "token=[geschwärzt]"),
            ("gho_0123456789abcdefghij und ghs_0123456789abcdefghij", "[geschwärzt] und [geschwärzt]"),
            ("github_pat_11ABCDEFG0123456789_abcdefghijklmnop", "[geschwärzt]"),
            ("key AIzaSyA-1234567890abcdefghijklmnop end", "key [geschwärzt] end"),
        ]
        for (raw, clean) in cases {
            XCTAssertEqual(LogRedaction.clean(raw), clean, raw)
        }
    }

    func testOrdinaryTextStays() {
        for text in ["sk-learn ist eine Bibliothek", "risk-free", "task-123", "AIza", "ghp_kurz", "Ein Satz mit\nZeilen\tund Tab."] {
            XCTAssertEqual(LogRedaction.clean(text), text, text)
        }
    }

    func testValuesOfSecretVariablesAndTheAccessCode() {
        let environment = ["ANTHROPIC_API_KEY": "mein-schluessel-123", "GH_TOKEN": "token-abcdefgh", "HOME": "/home/relaybox",
                           "SSH_AUTH_SOCK": "/tmp/ssh-agent.sock", "PATH": "/usr/bin:/bin", "KURZ_TOKEN": "abc",
                           "CLAUDE_CODE_OAUTH_TOKEN": "oauth-wert-0815", "NAME": "bauserver-dienst"]
        let secrets = LogRedaction.secretValues(environment: environment, accessCode: "abcd0123efgh4567jkmn")
        XCTAssertEqual(Set(secrets), ["mein-schluessel-123", "token-abcdefgh", "oauth-wert-0815", "abcd0123efgh4567jkmn"],
                       "only variables named for a secret, never a path, nothing short")
        let text = "Fehler: mein-schluessel-123 abgelehnt, Code abcd0123efgh4567jkmn, Ordner /home/relaybox, Name bauserver-dienst"
        XCTAssertEqual(LogRedaction.clean(text, secrets: secrets),
                       "Fehler: [geschwärzt] abgelehnt, Code [geschwärzt], Ordner /home/relaybox, Name bauserver-dienst")
    }

    func testALongerSecretGoesAsAWhole() {
        XCTAssertEqual(LogRedaction.clean("x geheimnis-12345678-lang y", secrets: ["geheimnis-12345678", "geheimnis-12345678-lang"]),
                       "x [geschwärzt] y")
    }

    func testControlCharactersGo() {
        let raw = "rot \u{1B}[31mFehler\u{1B}[0m\u{07} Titel\u{1B}]0;böse\u{07} Ende\r\nZeile 2\u{0}\u{7F}\u{9B}\tTab"
        XCTAssertEqual(LogRedaction.clean(raw), "rot Fehler Titel Ende\nZeile 2\tTab")
    }

    // MARK: Tidying the logs

    private var data: URL!

    override func setUpWithError() throws {
        data = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("rb-dienst-protokolle-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: data, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: data)
    }

    /// A run folder with a journal and a log of `bytes` bytes, both last changed at `changed`.
    @discardableResult
    private func run(_ name: String, project: String = "wetterstation", changed: Date, bytes: Int = 10,
                     owes: Bool = false) throws -> URL {
        let folder = try XCTUnwrap(DienstRunJournal.folder(data: data, project: project, run: name))
        let journal = DienstRunJournal(folder: folder, entry: DienstRunJournal.Entry(
            lauf: name, projekt: project, vorhaben: "v1", kennung: "V-1", dienst: "bauserver", bauKI: "claude", versuch: 1,
            begonnen: changed, phase: "fertig", schritte: [],
            notizen: [DienstRunJournal.Note(text: "[dienst:fertig:bauserver] Zweig x hochgeladen.", am: changed, geschrieben: !owes)]))
        XCTAssertTrue(journal.update { $0.ergebnis = "fertig" })
        try Data(count: bytes).write(to: journal.logURL("bauen"))
        for file in [journal.url, journal.logURL("bauen")] {
            try FileManager.default.setAttributes([.modificationDate: changed], ofItemAtPath: file.path)
        }
        return folder
    }

    private func runs() -> [String] {
        DienstRunJournal.runFolders(data: data).map(\.lastPathComponent).sorted()
    }

    func testRunsOlderThanThirtyDaysGo() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        try run("alt", changed: now.addingTimeInterval(-31 * 24 * 3600))
        try run("alt-schuldet", project: "garten", changed: now.addingTimeInterval(-40 * 24 * 3600), owes: true)
        try run("jung", changed: now.addingTimeInterval(-29 * 24 * 3600))
        XCTAssertEqual(DienstRunJournal.cleanUp(data: data, now: now), 2)
        XCTAssertEqual(runs(), ["jung"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: data.appendingPathComponent("protokolle/garten").path),
                       "an empty project folder goes too")
    }

    func testTheOldestGoWhileEverythingIsTooLarge() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        try run("a", changed: now.addingTimeInterval(-500), bytes: 400)
        try run("b", changed: now.addingTimeInterval(-400), bytes: 400, owes: true)
        try run("c", changed: now.addingTimeInterval(-300), bytes: 400)
        let current = try run("d", changed: now.addingTimeInterval(-200), bytes: 400)
        try run("e", changed: now.addingTimeInterval(-100), bytes: 400)
        // room for three runs (b, d, e – and a little more)
        let one = try FileManager.default.contentsOfDirectory(at: current, includingPropertiesForKeys: nil)
            .reduce(Int64(0)) { $0 + ((try? FileManager.default.attributesOfItem(atPath: $1.path)[.size] as? NSNumber)?.int64Value ?? 0) }
        XCTAssertEqual(DienstRunJournal.cleanUp(data: data, now: now, maxBytes: 3 * one + 100, keeping: current), 2)
        XCTAssertEqual(runs(), ["b", "d", "e"], "the oldest went – never one that still owes the pool, never the current one")
    }

    func testNothingGoesWhenEverythingFits() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        try run("a", changed: now.addingTimeInterval(-3600))
        XCTAssertEqual(DienstRunJournal.cleanUp(data: data, now: now), 0)
        XCTAssertEqual(DienstRunJournal.cleanUp(data: URL(fileURLWithPath: "/gibt/es/nicht"), now: now), 0)
        XCTAssertEqual(runs(), ["a"])
    }
}
