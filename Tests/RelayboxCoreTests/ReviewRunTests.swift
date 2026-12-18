import XCTest
@testable import RelayboxCore

/// The review without a terminal (`ReviewRun`, RF-49): prompt, choice of the reviewer, the run with a runner
/// stand-in, and the note at the item.
final class ReviewRunTests: XCTestCase {
    /// The project folder, compared in Windows style – a pure comparison on every system (the POSIX comparison with
    /// symlinks has its own test below).
    private let folder = #"C:\Projekte\wetterstation"#

    private let item = WorkItem(number: 12, project: "wetterstation", title: "Messwerte glätten", details: "Ausreißer verwerfen.")

    /// Every AI installed as a real program.
    private var allInstalled: [DriveKind: AIRunner.FoundTool] {
        Dictionary(uniqueKeysWithValues: DriveKind.allCases.map { ($0, AIRunner.FoundTool(path: "/opt/ki/\($0.binaryName)", kind: .executable)) })
    }

    /// A runner stand-in: records what it was given, answers with `stdout`/`exitCode`.
    private final class FakeRunner {
        var calls: [(drive: DriveKind, folder: String, prompt: String, allowCommands: Bool, model: ModelName?)] = []
        var result: GitSync.ShellResult

        init(stdout: String = "", stderr: String = "", exitCode: Int32 = 0, interrupted: Bool = false) {
            result = GitSync.ShellResult(exitCode: exitCode, stdout: stdout, stderr: stderr)
            result.interrupted = interrupted
        }

        func run(_ drive: DriveKind, _ folder: String, _ prompt: String, _ allowCommands: Bool,
                 _ model: ModelName?) -> GitSync.ShellResult {
            calls.append((drive, folder, prompt, allowCommands, model))
            return result
        }
    }

    private func run(_ fake: FakeRunner, model: ModelName? = nil, installed: Bool = true) -> ReviewRun.Report {
        ReviewRun.run(item: item, folder: folder, reviewer: .codex, developedWith: [.claude], model: model,
                      allowCommands: true, style: .windows, isInstalled: { _ in installed }, runner: fake.run)
    }

    // MARK: prompt

    func testPromptSnapshot() {
        let expected = """
        Du bist der unabhängige Code-Prüfer (anderer Hersteller als Claude Code, Antigravity (Gemini)).
        Prüfe die aktuellen Änderungen (Diff / letzten Commit) in diesem Projekt gründlich.
        Führe die vorhandenen Tests aus, falls du hier Befehle ausführen darfst. Darfst du das nicht oder liefen sie nicht, schreibe in deine Zusammenfassung ausdrücklich „Tests nicht ausgeführt“ – behaupte nie, Tests seien grün, die du nicht laufen gesehen hast.
        Vorhaben: V-12 – Messwerte glätten
        Beschreibung: Ausreißer verwerfen.

        Antworte am Ende mit genau diesen zwei Zeilen:
        ORDNER: <absoluter Pfad des Ordners, in dem du gearbeitet hast>
        ERGEBNIS: OK <kurze Zusammenfassung>
        (oder statt der zweiten Zeile: ERGEBNIS: ZURUECK <konkreter Grund>)
        """
        XCTAssertEqual(ReviewRun.prompt(item: item, developedWith: [.claude, .agy]), expected)
        XCTAssertEqual(DriveKind.claude.label, "Claude Code")
    }

    func testPromptWithoutItemKeepsTheEmptyLine() {
        let text = ReviewRun.prompt(item: nil, developedWith: [.codex])
        XCTAssertTrue(text.contains("gesehen hast.\n\n\nAntworte am Ende"), text)
        XCTAssertFalse(text.contains("Vorhaben:"))
    }

    // MARK: run

    func testPassed() {
        let fake = FakeRunner(stdout: "Alles gut.\nORDNER: /c/projekte/wetterstation/\nERGEBNIS: OK Tests grün\n")
        let report = run(fake)
        XCTAssertEqual(report.outcome, .passed(summary: "Tests grün"))
        XCTAssertEqual(report.output, "Alles gut.\nORDNER: /c/projekte/wetterstation/\nERGEBNIS: OK Tests grün")
        XCTAssertEqual(fake.calls.count, 1)
        XCTAssertEqual(fake.calls.first?.drive, .codex)
        XCTAssertEqual(fake.calls.first?.folder, folder)
        XCTAssertEqual(fake.calls.first?.prompt, ReviewRun.prompt(item: item, developedWith: [.claude]))
        XCTAssertEqual(fake.calls.first?.allowCommands, true)
        XCTAssertNil(fake.calls.first?.model)
    }

    #if !os(Windows)
    /// POSIX: the folder is compared resolved (`/tmp` and `/private/tmp` on macOS are the same).
    func testPosixFolderIsComparedResolved() throws {
        let real = FileManager.default.temporaryDirectory.appendingPathComponent("reviewrun-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: real, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: real) }
        let fake = FakeRunner(stdout: "ORDNER: \(real.path)/\nERGEBNIS: OK passt")
        let report = ReviewRun.run(item: nil, folder: real.resolvingSymlinksInPath().path, reviewer: .agy,
                                   developedWith: [.codex], model: nil, allowCommands: false, style: .posix,
                                   isInstalled: { _ in true }, runner: fake.run)
        XCTAssertEqual(report.outcome, .passed(summary: "passt"))
        XCTAssertEqual(fake.calls.first?.allowCommands, false)
        XCTAssertEqual(fake.calls.first?.prompt, ReviewRun.prompt(item: nil, developedWith: [.codex]))
    }
    #endif

    func testRejected() {
        let fake = FakeRunner(stdout: "ORDNER: \(folder)\nERGEBNIS: ZURUECK Test fehlt")
        XCTAssertEqual(run(fake).outcome, .rejected(summary: "Test fehlt"))
    }

    func testCrashGivesNoVerdictWithTheFirstErrorLine() {
        let long = String(repeating: "x", count: 400)
        let fake = FakeRunner(stdout: "ERGEBNIS: OK", stderr: "\n  nicht angemeldet  \n\(long)", exitCode: 3)
        XCTAssertEqual(run(fake).outcome, .notRun(reason: .failed(exitCode: 3, firstError: "nicht angemeldet")))
        let longFirst = FakeRunner(stderr: long, exitCode: 1)
        XCTAssertEqual(run(longFirst).outcome, .notRun(reason: .failed(exitCode: 1, firstError: String(repeating: "x", count: 300))))
        let silent = FakeRunner(exitCode: 1)
        XCTAssertEqual(run(silent).outcome, .notRun(reason: .failed(exitCode: 1, firstError: nil)))
    }

    func testMissingFolderLine() {
        XCTAssertEqual(run(FakeRunner(stdout: "ERGEBNIS: OK passt")).outcome, .notRun(reason: .noFolder))
    }

    func testForeignFolder() {
        let other = #"C:\Projekte\anderes"#
        let fake = FakeRunner(stdout: "ORDNER: \(other)\nERGEBNIS: OK passt")
        XCTAssertEqual(run(fake).outcome, .notRun(reason: .foreignFolder(other)))
    }

    func testUnclearVerdict() {
        let fake = FakeRunner(stdout: "ORDNER: \(folder)\nERGEBNIS: OKAY passt")
        XCTAssertEqual(run(fake).outcome, .notRun(reason: .noVerdict))
    }

    func testInterruptedAndNotInstalled() {
        let interrupted = FakeRunner(stdout: "ERGEBNIS: OK", exitCode: 130, interrupted: true)
        XCTAssertEqual(run(interrupted), ReviewRun.Report(outcome: .notRun(reason: .interrupted), output: ""))
        let never = FakeRunner(stdout: "ERGEBNIS: OK")
        XCTAssertEqual(run(never, installed: false).outcome, .notRun(reason: .notInstalled))
        XCTAssertTrue(never.calls.isEmpty, "nothing runs when the reviewer isn't installed")
    }

    func testModelGoesToTheRunnerAndIntoTheNote() throws {
        let gpt = try XCTUnwrap(ModelName("gpt-5"))
        let fake = FakeRunner(stdout: "ORDNER: \(folder)\nERGEBNIS: OK fein")
        let report = run(fake, model: gpt)
        XCTAssertEqual(fake.calls.first?.model, gpt)
        let note = try XCTUnwrap(ReviewRun.note(for: report.outcome, reviewer: .codex, model: gpt, machine: "bauserver"))
        XCTAssertEqual(note.text, "[pruefung:ok:codex] (Modell: gpt-5) fein")
        XCTAssertEqual(note.machine, "bauserver")
    }

    // MARK: note

    func testNotes() {
        XCTAssertEqual(ReviewRun.note(for: .passed(summary: ""), reviewer: .agy, model: nil, machine: "m")?.text,
                       "[pruefung:ok:agy] Prüfung bestanden (ob Tests liefen, hat der Prüfer nicht gesagt)")
        XCTAssertEqual(ReviewRun.note(for: .rejected(summary: ""), reviewer: .claude, model: nil, machine: "m")?.text,
                       "[pruefung:zurueck:claude] Prüfung hat Einwände")
        XCTAssertEqual(ReviewRun.note(for: .rejected(summary: "Test fehlt"), reviewer: .codex, model: nil, machine: "m")?.text,
                       "[pruefung:zurueck:codex] Test fehlt")
        for reason: ReviewRun.NotRunReason in [.notInstalled, .interrupted, .failed(exitCode: 1, firstError: nil), .noFolder,
                                               .foreignFolder("/x"), .noVerdict] {
            XCTAssertNil(ReviewRun.note(for: .notRun(reason: reason), reviewer: .codex, model: nil, machine: "m"), "\(reason)")
        }
    }

    // MARK: chooseReviewer

    private func choose(_ sessions: [DeveloperSession], configured: DriveKind? = .codex, explicit: DriveKind? = nil,
                        installed: [DriveKind: AIRunner.FoundTool]? = nil,
                        confirmed: DriveRules.ProviderFamily? = nil) -> Result<DriveKind, ReviewRun.ReviewProblem> {
        ReviewRun.chooseReviewer(developerSessions: sessions, configured: configured, installed: installed ?? allInstalled,
                                 explicit: explicit, confirmedCopilotFamily: confirmed, style: .posix)
    }

    func testConfiguredReviewerWhenAllowedElseTheFirstAllowed() {
        XCTAssertEqual(choose([DeveloperSession(drive: .claude)]), .success(.codex))
        XCTAssertEqual(choose([DeveloperSession(drive: .codex)]), .success(.agy))
        XCTAssertEqual(choose([DeveloperSession(drive: .codex)], configured: .claude), .success(.claude))
    }

    func testNoAllowedReviewer() {
        let all = [DeveloperSession(drive: .claude), DeveloperSession(drive: .codex), DeveloperSession(drive: .agy)]
        XCTAssertEqual(choose(all), .failure(.noneAllowed))
        XCTAssertEqual(ReviewRun.ReviewProblem.noneAllowed.exitCode, 2)
    }

    func testExplicitReviewer() {
        XCTAssertEqual(choose([DeveloperSession(drive: .claude)], explicit: .agy), .success(.agy))
        XCTAssertEqual(choose([DeveloperSession(drive: .claude)], explicit: .copilot), .failure(.copilotCannotReview))
        let violated = choose([DeveloperSession(drive: .claude), DeveloperSession(drive: .agy)], explicit: .claude)
        XCTAssertEqual(violated, .failure(.crossReviewViolated(reviewer: .claude, blocking: [DeveloperSession(drive: .claude)],
                                                               allowed: [.codex], copilotUnclear: false)))
        if case .failure(let problem) = violated { XCTAssertEqual(problem.exitCode, 2) }
    }

    func testCopilotAsBuilder() throws {
        // without a model: the cautious set (Anthropic, OpenAI) – only Antigravity may review (rb pruefen asks first)
        XCTAssertEqual(choose([DeveloperSession(drive: .copilot)]), .success(.agy))
        let unclear = choose([DeveloperSession(drive: .copilot)], explicit: .codex)
        XCTAssertEqual(unclear, .failure(.crossReviewViolated(reviewer: .codex, blocking: [DeveloperSession(drive: .copilot)],
                                                              allowed: [.agy], copilotUnclear: true)))
        // with a Gemini model, unconfirmed: the cautious set plus Google – nobody may review
        XCTAssertEqual(choose([DeveloperSession(drive: .copilot, model: "gemini-x")]), .failure(.noneAllowed))
        // with a Claude model, confirmed in the terminal: Anthropic alone – the configured Codex reviews
        let claudeModel = [DeveloperSession(drive: .copilot, model: "claude-x")]
        XCTAssertEqual(choose(claudeModel, confirmed: .anthropic), .success(.codex))
        XCTAssertEqual(choose(claudeModel, configured: .claude, confirmed: .anthropic), .success(.codex))
        // the same, unconfirmed: Anthropic and OpenAI – Antigravity
        XCTAssertEqual(choose(claudeModel), .success(.agy))
    }

    func testNotInstalledNamesTheOthers() {
        var tools = allInstalled
        tools[.codex] = nil
        XCTAssertEqual(choose([DeveloperSession(drive: .claude)], installed: tools),
                       .failure(.notInstalled(reviewer: .codex, others: [.agy])))
        XCTAssertEqual(choose([DeveloperSession(drive: .claude)], explicit: .codex, installed: tools),
                       .failure(.notInstalled(reviewer: .codex, others: [.agy])))
        XCTAssertEqual(ReviewRun.ReviewProblem.notInstalled(reviewer: .codex, others: []).exitCode, 1)
    }

    func testScriptLinksUnderWindows() {
        var tools = allInstalled
        tools[.codex] = AIRunner.FoundTool(path: #"C:\npm\codex.cmd"#, kind: .script)
        // chosen without a name: the script link is skipped
        let picked = ReviewRun.chooseReviewer(developerSessions: [DeveloperSession(drive: .claude)], configured: .codex,
                                              installed: tools, explicit: nil, style: .windows)
        XCTAssertEqual(picked, .success(.agy))
        // named: refused with the sentence
        let named = ReviewRun.chooseReviewer(developerSessions: [DeveloperSession(drive: .claude)], configured: .codex,
                                             installed: tools, explicit: .codex, style: .windows)
        guard case .failure(.scriptOnly(let reviewer, let message)) = named else { return XCTFail("\(named)") }
        XCTAssertEqual(reviewer, .codex)
        XCTAssertTrue(message.contains("codex"), message)
        // all allowed ones only as script links
        tools[.agy] = AIRunner.FoundTool(path: #"C:\npm\agy.cmd"#, kind: .script)
        let none = ReviewRun.chooseReviewer(developerSessions: [DeveloperSession(drive: .claude)], configured: .codex,
                                            installed: tools, explicit: nil, style: .windows)
        XCTAssertEqual(none, .failure(.noneCanTakePrompt(scriptOnly: [.codex, .agy])))
    }

    /// A project with its own builder and reviewer (`kiJeProjekt`): the project's reviewer is chosen, never one of the
    /// vendor of the project's builder – also when nothing is recorded at the item (the project's builder is assumed).
    func testProjectWithItsOwnBuilderAndReviewer() throws {
        let json = #"""
        {"cli": {"develop": "claude", "plan": "claude", "review": "codex", "design": "codex"},
         "kiJeProjekt": {"wetterstation": {"bauen": "codex", "pruefen": "claude"}, "garten": {"bauen": "codex"}}}
        """#
        let org = try JSONDecoder().decode(Organization.self, from: Data(json.utf8))
        let drives = DriveChoice.effective(cli: org.cli, project: "wetterstation", settings: org.drives)
        let sessions = DriveRules.reviewedSessions(recorded: [], session: nil, override: nil, configured: drives.config.develop)
        XCTAssertEqual(sessions, [DeveloperSession(drive: .codex)])
        XCTAssertEqual(choose(sessions, configured: drives.config.review), .success(.claude))
        // a project that only switched its builder to Codex: the reviewer for all projects (Codex) may not check
        // Codex' work – another vendor is taken
        let garten = DriveChoice.effective(cli: org.cli, project: "garten", settings: org.drives)
        let gartenSessions = DriveRules.reviewedSessions(recorded: [], session: nil, override: nil,
                                                         configured: garten.config.develop)
        guard case .success(let reviewer) = choose(gartenSessions, configured: garten.config.review) else {
            return XCTFail("kein Prüfer")
        }
        XCTAssertTrue(DriveRules.families(of: reviewer).isDisjoint(with: DriveRules.families(of: .codex)), "\(reviewer)")
    }
}
