import XCTest
@testable import RelayboxCore

/// V-4 rights level per role, V-5 handover note, V-3 subscription usage, V-6 notices on the phone.
final class RightsHandoverQuotaNoticeTests: XCTestCase {
    // MARK: V-4

    func testRightsWordsAndSwitches() {
        XCTAssertEqual(RightsLevel.fromCLI("Nur-Lesen"), .lesen)
        XCTAssertEqual(RightsLevel.fromCLI("änderungen"), .aenderungen)
        XCTAssertEqual(RightsLevel.fromCLI("voll"), .voll)
        XCTAssertNil(RightsLevel.fromCLI("quatsch"))
        XCTAssertEqual(RightsLevel.arguments(for: .claude, level: .standard), [])
        XCTAssertEqual(RightsLevel.arguments(for: .claude, level: .lesen), ["--permission-mode", "plan"])
        XCTAssertEqual(RightsLevel.arguments(for: .claude, level: .aenderungen), ["--permission-mode", "acceptEdits"])
        XCTAssertEqual(RightsLevel.arguments(for: .codex, level: .lesen), ["-s", "read-only"])
        XCTAssertEqual(RightsLevel.arguments(for: .codex, level: .voll), ["--dangerously-bypass-approvals-and-sandbox"])
        XCTAssertEqual(RightsLevel.arguments(for: .agy, level: .aenderungen), ["--mode", "accept-edits"])
        XCTAssertEqual(RightsLevel.arguments(for: .copilot, level: .standard), [])
        XCTAssertNil(RightsLevel.arguments(for: .copilot, level: .lesen))
        XCTAssertNil(RightsLevel.roleProblem(.bauen))
        XCTAssertNotNil(RightsLevel.roleProblem(.pruefen))
        XCTAssertNotNil(RightsLevel.roleProblem(.doku))
    }

    func testRightsAreStoredPerRoleAndProjectAndResolved() throws {
        let dir = try tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let pool = TaskPool(poolPath: dir.path, machineName: "m")
        XCTAssertEqual(pool.loadOrganization().rights.resolve(role: .bauen, project: "P").level, .standard)
        try pool.setRights(.aenderungen, role: .bauen, project: nil)
        try pool.setRights(.lesen, role: .bauen, project: "P")
        try pool.setRights(.lesen, role: .planen, project: nil)
        var rights = pool.loadOrganization().rights
        XCTAssertTrue(rights.resolve(role: .bauen, project: "P") == (.lesen, .project))
        XCTAssertTrue(rights.resolve(role: .bauen, project: "Q") == (.aenderungen, .global))
        XCTAssertTrue(rights.resolve(role: .design, project: "Q") == (.standard, .none))
        XCTAssertTrue(rights.resolve(role: .pruefen, project: "P") == (.standard, .none))
        XCTAssertThrowsError(try pool.setRights(.voll, role: .pruefen, project: nil))
        // wie-alle removes the project's entry; standard for all projects removes that one
        try pool.setRights(nil, role: .bauen, project: "P")
        try pool.setRights(.standard, role: .planen, project: nil)
        rights = pool.loadOrganization().rights
        XCTAssertTrue(rights.resolve(role: .bauen, project: "P") == (.aenderungen, .global))
        XCTAssertNil(rights.global[.planen])
        // the other settings stay (categories, models) and removing the project takes its entries along
        try pool.setRights(.voll, role: .design, project: "P")
        try pool.resetProjectSettings(project: "P")
        XCTAssertNil(pool.loadOrganization().rights.perProject["P"])
        XCTAssertEqual(pool.loadOrganization().rights.overviewLines(project: nil), ["Rechte Bauen: Änderungen ohne Rückfrage"])
    }

    func testRightsStartLine() {
        XCTAssertNil(RightsSettings.startLine(role: .bauen, level: .standard, source: .none, project: "P"))
        XCTAssertEqual(RightsSettings.startLine(role: .planen, level: .lesen, source: .project, project: "P"),
                       "Rechte (Planen & Ausarbeiten): nur lesen – für P eingestellt.")
    }

    // MARK: V-5

    func testHandoverNoteAndPrompts() throws {
        var item = WorkItem(number: 7, project: "P", title: "Export")
        XCTAssertNil(item.handoverText)
        XCTAssertNil(WorkItem.handoverNote("   ", machine: "m"))
        item.notes.append(try XCTUnwrap(WorkItem.handoverNote("alt", machine: "m")))
        item.notes.append(WorkItem.sessionNote(drive: .claude, machine: "m"))
        item.notes.append(try XCTUnwrap(WorkItem.handoverNote("  CSV fertig, PDF offen  ", machine: "m")))
        XCTAssertEqual(item.handoverText, "CSV fertig, PDF offen")
        XCTAssertEqual(item.handover?.kind, .handover)
        XCTAssertEqual(item.handover?.displayText, "Übergabe: CSV fertig, PDF offen")
        // the handover doesn't change the review state: the session after it still waits
        XCTAssertEqual(item.reviewBadge, .none)
        let prompt = BuildPrompt.text(item: item, unattended: false)
        XCTAssertTrue(prompt.contains("Übergabe aus der letzten Sitzung:\nCSV fertig, PDF offen"))
        XCTAssertTrue(prompt.contains("rb uebergabe V-7"))
        // the Relaybox-Dienst gets the text, but no `rb` call (it has none)
        let unattended = BuildPrompt.text(item: item, unattended: true)
        XCTAssertTrue(unattended.contains("CSV fertig"))
        XCTAssertFalse(unattended.contains("rb uebergabe"))
        let review = ReviewRun.prompt(item: item, developedWith: [.claude])
        XCTAssertTrue(review.contains("Übergabe der Bau-Sitzung"))
        XCTAssertTrue(review.contains("CSV fertig, PDF offen"))
        // long texts are cut
        let long = try XCTUnwrap(WorkItem.handoverNote(String(repeating: "x", count: 5000), machine: "m"))
        XCTAssertEqual(long.marker.rest.count, WorkItem.maxHandoverLength)
    }

    // MARK: V-3

    func testAgyUsageIsRead() {
        let json = """
        {"status":"SUCCESS","command":{"name":"usage","data":{"groups":[{"name":"Gemini Models","buckets":[
        {"id":"g-w","window":"weekly","remaining_fraction":0.7065,"reset_time":"2026-12-21T16:50:52Z"},
        {"id":"g-5","window":"5h","remaining_fraction":1}]},{"name":"Leer","buckets":[]}]}}}
        """
        let reports = QuotaUsage.parseAgy(json)
        XCTAssertEqual(reports.count, 1)
        XCTAssertEqual(reports[0].group, "Gemini Models")
        XCTAssertEqual(reports[0].limits.map(\.percentLeft), [71, 100])
        XCTAssertEqual(reports[0].limits.map(\.window), ["Woche", "5 Std."])
        XCTAssertEqual(reports[0].lowestLeft, 71)
        XCTAssertEqual(QuotaUsage.pickerHint(reports), "noch 71 %")
        XCTAssertEqual(QuotaUsage.parseAgy("kein json"), [])
        let now = ISO8601DateFormatter().date(from: "2026-12-20T10:00:00Z")!
        XCTAssertTrue(QuotaUsage.line(reports[0], now: now).hasPrefix("noch 71 % (Woche, voll ab 21.12."))
    }

    func testCodexUsageComesFromTheNewestSessionFile() throws {
        let home = try tempDir()
        defer { try? FileManager.default.removeItem(at: home) }
        XCTAssertNil(QuotaUsage.codex(home: home.path, environment: [:]))
        let day = home.appendingPathComponent(".codex/sessions/2026/12/18")
        try FileManager.default.createDirectory(at: day, withIntermediateDirectories: true)
        let lines = [
            #"{"timestamp":"2026-12-18T09:58:08Z","type":"session_meta","payload":{"id":"x"}}"#,
            #"{"timestamp":"2026-12-18T10:00:00Z","type":"event_msg","payload":{"type":"token_count","rate_limits":{"primary":{"used_percent":40.0,"window_minutes":300,"resets_at":1798123461},"secondary":null}}}"#,
            #"{"timestamp":"2026-12-18T10:06:00Z","type":"event_msg","payload":{"type":"token_count","rate_limits":{"primary":{"used_percent":12.5,"window_minutes":10080,"resets_at":1798123461},"secondary":{"used_percent":3,"window_minutes":300}}}}"#,
            #"{"timestamp":"2026-12-18T10:07:00Z","type":"event_msg","payload":{"type":"agent_message"}}"#,
        ]
        try lines.joined(separator: "\n").write(to: day.appendingPathComponent("rollout.jsonl"), atomically: true, encoding: .utf8)
        let report = try XCTUnwrap(QuotaUsage.codex(home: home.path, environment: [:]))
        XCTAssertEqual(report.drive, .codex)
        XCTAssertEqual(report.limits.map(\.percentLeft), [88, 97])
        XCTAssertEqual(report.limits.map(\.window), ["Woche", "5 Std."])
        XCTAssertNotNil(report.asOf)
    }

    // MARK: V-6

    func testNoticeAddressAndHooks() {
        XCTAssertTrue(PhoneNotice.isValidAddress("https://ntfy.sh/geheim-123"))
        XCTAssertFalse(PhoneNotice.isValidAddress("ftp://x/y"))
        XCTAssertFalse(PhoneNotice.isValidAddress("https://a b"))
        XCTAssertFalse(PhoneNotice.isValidAddress("https://x/\"y"))
        XCTAssertNil(PhoneNotice.address(configFile: [:]))
        XCTAssertNil(PhoneNotice.address(configFile: ["MELDUNG": "quatsch"]))
        XCTAssertEqual(PhoneNotice.address(configFile: ["MELDUNG": "https://ntfy.sh/t"]), "https://ntfy.sh/t")
        XCTAssertEqual(PhoneNotice.shownAddress("https://ntfy.example.org:8443/geheim"), "https://ntfy.example.org:8443/…")

        let claude = PhoneNotice.arguments(for: .claude, rb: "/opt/homebrew/bin/rb", style: .posix)
        XCTAssertEqual(claude?.first, "--settings")
        let json = claude?.last ?? ""
        XCTAssertTrue(json.contains(#""UserPromptSubmit""#))
        XCTAssertTrue(json.contains(#"'/opt/homebrew/bin/rb' melden fertig"#), json)
        XCTAssertTrue(json.contains(#""matcher":"permission_prompt""#))
        XCTAssertEqual(PhoneNotice.arguments(for: .codex, rb: "/usr/local/bin/rb", style: .posix),
                       ["-c", #"notify=["/usr/local/bin/rb","melden","fertig"]"#])
        XCTAssertNil(PhoneNotice.arguments(for: .agy, rb: "/usr/local/bin/rb", style: .posix))
        XCTAssertNil(PhoneNotice.arguments(for: .claude, rb: "C:\\rb.exe", style: .windows))
        XCTAssertNil(PhoneNotice.arguments(for: .claude, rb: "/tmp/it's/rb", style: .posix))
        XCTAssertNil(PhoneNotice.arguments(for: .claude, rb: "rb", style: .posix))
    }

    func testNoticeOnlyAfterAMinuteOfWork() {
        let t0 = Date()
        XCTAssertEqual(PhoneNotice.decide(.start, storedStart: nil, now: t0), .init(send: false, newStart: t0))
        XCTAssertFalse(PhoneNotice.decide(.fertig, storedStart: t0, now: t0.addingTimeInterval(30)).send)
        let done = PhoneNotice.decide(.fertig, storedStart: t0, now: t0.addingTimeInterval(90))
        XCTAssertTrue(done.send)
        XCTAssertEqual(done.newStart, t0.addingTimeInterval(90))
        XCTAssertFalse(PhoneNotice.decide(.fertig, storedStart: nil, now: t0).send)
        let wait = PhoneNotice.decide(.wartet, storedStart: t0, now: t0.addingTimeInterval(61))
        XCTAssertTrue(wait.send)
        XCTAssertNil(wait.newStart)
        XCTAssertEqual(PhoneNotice.message(.wartet, drive: "claude", subject: "P · V-3 Export").body,
                       "Claude Code braucht eine Freigabe – P · V-3 Export")
        XCTAssertEqual(PhoneNotice.message(.fertig, drive: nil, subject: nil).body, "Die KI ist fertig und wartet auf dich")
    }

    func testHandleKeepsTheTimerAndSendsOnce() throws {
        let state = try tempDir()
        defer { try? FileManager.default.removeItem(at: state) }
        let env = [PhoneNotice.idVariable: "abcdef12-3456", PhoneNotice.subjectVariable: "P", PhoneNotice.driveVariable: "codex"]
        let config = ["MELDUNG": "https://ntfy.sh/t"]
        var sent: [String] = []
        let send: (String, String, String) -> Bool = { _, _, body in sent.append(body); return true }
        let t0 = Date()
        XCTAssertFalse(PhoneNotice.handle(.start, environment: env, configFile: config, stateDir: state, now: t0, send: send))
        XCTAssertFalse(PhoneNotice.handle(.fertig, environment: env, configFile: config, stateDir: state, now: t0.addingTimeInterval(20), send: send))
        XCTAssertTrue(PhoneNotice.handle(.fertig, environment: env, configFile: config, stateDir: state, now: t0.addingTimeInterval(100), send: send))
        XCTAssertEqual(sent, ["ChatGPT (Codex) ist fertig und wartet auf dich – P"])
        // without an address or ID nothing happens
        XCTAssertFalse(PhoneNotice.handle(.fertig, environment: env, configFile: [:], stateDir: state, now: t0.addingTimeInterval(500), send: send))
        XCTAssertFalse(PhoneNotice.handle(.fertig, environment: [:], configFile: config, stateDir: state, now: t0.addingTimeInterval(500), send: send))
        XCTAssertEqual(sent.count, 1)
    }

    func testConfigValueIsWrittenAndRemoved() throws {
        let dir = try tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("config")
        try "POOL=\"/p\"\n# Kommentar\n".write(to: file, atomically: true, encoding: .utf8)
        try RelayboxConfig.setFileValue("MELDUNG", "https://ntfy.sh/t", to: file)
        XCTAssertEqual(RelayboxConfig.loadFile(from: file)["MELDUNG"], "https://ntfy.sh/t")
        XCTAssertEqual(RelayboxConfig.loadFile(from: file)["POOL"], "/p")
        try RelayboxConfig.setFileValue("MELDUNG", nil, to: file)
        XCTAssertNil(RelayboxConfig.loadFile(from: file)["MELDUNG"])
        XCTAssertTrue(try String(contentsOf: file, encoding: .utf8).contains("# Kommentar"))
        XCTAssertThrowsError(try RelayboxConfig.setFileValue("MELDUNG", "a\"b", to: file))
    }

    private func tempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("relaybox-t3-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }
}
