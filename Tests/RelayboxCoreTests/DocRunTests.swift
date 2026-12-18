import Foundation
import XCTest
@testable import RelayboxCore

/// The run of the documentation AI (RF-91): it may only read, waits for no answer, has a time limit, and when it
/// changed anything in the project – despite its prompt – no documentation is written. Every AI here is a stand-in
/// (a closure, or a small script in a temp folder); no real AI CLI is started.
final class DocRunTests: XCTestCase {
    private var tmp: URL!
    private var projectDir: URL!
    private let project = ProjectEntry(name: "wetterstation")

    override func setUpWithError() throws {
        tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("relaybox-docrun-\(UUID().uuidString)")
        projectDir = tmp.appendingPathComponent("wetterstation")
        try FileManager.default.createDirectory(at: projectDir, withIntermediateDirectories: true)
        try git(["init", "-q", "-b", "main"])
        try write("alt\n", "Sources/Alt.swift")
        try write("sauber\n", "README.md")
        try write("build/\n", ".gitignore")
        try git(["add", "-A"])
        try git(["commit", "-qm", "start"])
        // the work on the item: not saved yet, as is usual when documenting
        try write("geändert\n", "Sources/Alt.swift")
        try write("neu\n", "Neu/Datei.swift")
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tmp)
    }

    @discardableResult
    private func git(_ args: [String]) throws -> String {
        let r = GitSync.runGit(["-c", "user.name=Test", "-c", "user.email=test@example.invalid", "-c", "commit.gpgsign=false"] + args,
                               cwd: projectDir.path)
        guard r.ok else { throw NSError(domain: "git", code: Int(r.exitCode), userInfo: [NSLocalizedDescriptionKey: "git \(args): \(r.stderr)"]) }
        return r.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func write(_ text: String, _ relative: String) throws {
        let url = projectDir.appendingPathComponent(relative)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }

    private var item: WorkItem {
        WorkItem(id: "item-7", number: 7, project: "wetterstation", title: "Messwerte als Diagramm", stage: .done,
                 notes: [ItemNote(machine: "m", text: "[entwickelt-mit:claude] Sitzung gestartet"),
                         ItemNote(machine: "m", text: "[pruefung:ok:codex] Gut")])
    }

    private var goodAnswer: String {
        "ORDNER: \(projectDir.path)\n## Ziel\nDie Werte zeigen.\n## Fachliche Beschreibung\nFür alle.\n"
            + "## Technische Umsetzung\nEin View.\n## Offene Punkte\nKeine.\n"
    }

    /// A stand-in for the AI: does `action` in the project, then answers `output` with `exit`. Counts its calls.
    private final class FakeAI: @unchecked Sendable {
        var calls = 0
        var prompts: [String] = []
        var models: [ModelName?] = []
    }

    private func runner(_ fake: FakeAI, output: String? = nil, exit: Int32 = 0,
                        action: @escaping () throws -> Void = {}) -> DocRun.Runner {
        let answer = output ?? goodAnswer
        return { _, _, prompt, model, _ in
            fake.calls += 1
            fake.prompts.append(prompt)
            fake.models.append(model)
            try? action()
            return GitSync.ShellResult(exitCode: exit, stdout: answer, stderr: exit == 0 ? "" : "Fehler A\nAnmeldung abgelaufen\n")
        }
    }

    private func run(_ runner: @escaping DocRun.Runner, drive: DriveKind = .claude, overwrite: Bool = false,
                     timeout: TimeInterval = DocRun.timeout) -> DocOutcome {
        DocRun.run(item: item, feature: nil, project: project, projectDir: projectDir, drive: drive, model: ModelName("sonnet"),
                   settings: DocSettings(), overwriteManualEdits: overwrite, timeout: timeout,
                   isInstalled: { _ in true }, runner: runner)
    }

    private func status() throws -> [String] {
        try git(["status", "--porcelain=v1", "--untracked-files=all"]).components(separatedBy: "\n").filter { !$0.isEmpty }.sorted()
    }

    private func assertChanged(_ outcome: DocOutcome, contains path: String, file: StaticString = #filePath, line: UInt = #line) {
        guard case .failed(.changedFiles(let paths)) = outcome else {
            return XCTFail("expected changedFiles, got \(outcome)", file: file, line: line)
        }
        XCTAssertTrue(paths.contains(path), "\(paths)", file: file, line: line)
        XCTAssertFalse(FileManager.default.fileExists(atPath: projectDir.appendingPathComponent("docs").path),
                       "no documentation written", file: file, line: line)
    }

    // MARK: Success

    func testSuccessWritesTheOneFileAndNothingElse() throws {
        let before = try status()
        let fake = FakeAI()
        let outcome = run(runner(fake))
        XCTAssertEqual(outcome, .written(ItemDoc.WriteResult(path: "docs/vorhaben/V-7-messwerte-als-diagramm.md"),
                                         replacedManualEdit: false))
        XCTAssertEqual(fake.calls, 1)
        XCTAssertEqual(fake.models, [ModelName("sonnet")])
        XCTAssertTrue(fake.prompts[0].contains("Ändere keine Datei und führe nichts aus"))
        XCTAssertEqual(try status(), (before + ["?? docs/vorhaben/V-7-messwerte-als-diagramm.md"]).sorted())
        let doc = projectDir.appendingPathComponent("docs/vorhaben/V-7-messwerte-als-diagramm.md")
        XCTAssertTrue(DocPaths.isUntouched(doc))
        XCTAssertTrue(try String(contentsOf: doc, encoding: .utf8).contains("- **Dokumentiert mit:** Claude Code (Modell sonnet)"))
        XCTAssertEqual(DocRun.note(for: outcome, drive: .claude, model: ModelName("sonnet"), machine: "m").text,
                       "[doku:ok:claude] docs/vorhaben/V-7-messwerte-als-diagramm.md (Modell: sonnet)")
    }

    // MARK: The AI changed something

    func testNewFileIsNoticedAndStays() {
        let outcome = run(runner(FakeAI()) { try self.write("x", "Fremd.txt") })
        assertChanged(outcome, contains: "Fremd.txt")
        XCTAssertTrue(FileManager.default.fileExists(atPath: projectDir.appendingPathComponent("Fremd.txt").path), "Relaybox doesn't clean up")
        if case .failed(let failure) = outcome {
            XCTAssertEqual(failure.sentence, "Die Doku-KI hat Dateien im Projekt verändert, obwohl sie nur lesen sollte (Fremd.txt). "
                           + "Relaybox hat keine Doku geschrieben – bitte sieh dir die Änderungen an.")
        }
    }

    func testChangeToACleanFileIsNoticed() {
        assertChanged(run(runner(FakeAI()) { try self.write("anders\n", "README.md") }), contains: "README.md")
    }

    func testFurtherChangeToAnAlreadyChangedFileIsNoticed() {
        assertChanged(run(runner(FakeAI()) { try self.write("noch einmal geändert\n", "Sources/Alt.swift") }),
                      contains: "Sources/Alt.swift")
    }

    func testNewFileInAnUnversionedFolderIsNoticed() {
        assertChanged(run(runner(FakeAI()) { try self.write("x", "Neu/Zweite.swift") }), contains: "Neu/Zweite.swift")
    }

    func testDeletedFileIsNoticed() {
        assertChanged(run(runner(FakeAI()) { try FileManager.default.removeItem(at: self.projectDir.appendingPathComponent("README.md")) }),
                      contains: "README.md")
    }

    func testBranchCommitAndStashAreNoticed() throws {
        assertChanged(run(runner(FakeAI()) { try self.git(["branch", "seitenweg"]) }), contains: DocRun.refsChanged)
        assertChanged(run(runner(FakeAI()) { try self.git(["commit", "-qm", "heimlich", "--allow-empty"]) }), contains: DocRun.refsChanged)
        assertChanged(run(runner(FakeAI()) { try self.git(["stash", "-q"]) }), contains: DocRun.refsChanged)
    }

    func testAChangeToAnIgnoredFileIsNotSeen() throws {
        // the limit of the comparison, held on purpose: files git ignores are not in it
        try write("alt", "build/ausgabe.txt")
        let outcome = run(runner(FakeAI()) { try self.write("neu", "build/ausgabe.txt") })
        guard case .written = outcome else { return XCTFail("\(outcome)") }
    }

    func testTooManyFilesRunsNothing() {
        let many = (0...DocRun.fileLimit).map { "datei\($0)" }.joined(separator: "\0")
        let git: DocGit = { args, folder in
            if args.first == "ls-files" { return GitSync.ShellResult(exitCode: 0, stdout: many, stderr: "") }
            return DocMaterial.defaultGit(args, folder)
        }
        let fake = FakeAI()
        let outcome = DocRun.run(item: item, feature: nil, project: project, projectDir: projectDir, drive: .codex, model: nil,
                                 settings: DocSettings(), overwriteManualEdits: false, isInstalled: { _ in true },
                                 runner: runner(fake), git: git)
        XCTAssertEqual(outcome, .failed(.tooManyFiles))
        XCTAssertEqual(fake.calls, 0)
    }

    // MARK: Other failures

    func testExitCodeGivesTheLastLine() {
        let outcome = run(runner(FakeAI(), exit: 1))
        XCTAssertEqual(outcome, .failed(.exit(drive: .claude, code: 1, line: "Anmeldung abgelaufen")))
        if case .failed(let f) = outcome { XCTAssertEqual(f.sentence, "Claude Code ist mit einem Fehler beendet worden: Anmeldung abgelaufen") }
    }

    func testNoSectionsGiveNoResult() {
        XCTAssertEqual(run(runner(FakeAI(), output: "ORDNER: \(projectDir.path)\nIch habe nichts gefunden.")), .failed(.noResult))
    }

    func testARefusedActionSaysSoAndNamesOtherAIs() {
        // agy 1.5.32 in plan mode (RF-99): exit 0, an empty answer, the reason on stderr
        let said = "jetski: no output produced — a tool required the \"command\" permission that headless mode cannot "
            + "prompt for, so it was auto-denied. Add an allow-rule under permissions.allow in settings.json."
        let agy: DocRun.Runner = { _, _, _, _, _ in GitSync.ShellResult(exitCode: 0, stdout: "\n\n", stderr: said) }
        let outcome = run(agy, drive: .agy)
        XCTAssertEqual(outcome, .failed(.refusedAction(.agy)))
        if case .failed(let f) = outcome {
            XCTAssertTrue(f.sentence.hasPrefix("Antigravity"), f.sentence)
            XCTAssertTrue(f.sentence.contains("rb antriebe setzen doku claude oder codex"), f.sentence)
        }
        XCTAssertEqual(DocRun.noAnswer(.codex, GitSync.ShellResult(exitCode: 0, stdout: "Nichts.", stderr: "")), .noResult)
    }

    func testForeignOrMissingFolder() {
        let foreign = goodAnswer.replacingOccurrences(of: "ORDNER: \(projectDir.path)", with: "ORDNER: /anderswo")
        XCTAssertEqual(run(runner(FakeAI(), output: foreign)), .failed(.wrongFolder))
        let none = goodAnswer.replacingOccurrences(of: "ORDNER: \(projectDir.path)\n", with: "")
        XCTAssertEqual(run(runner(FakeAI(), output: none)), .failed(.wrongFolder))
    }

    func testTimeLimit() throws {
        let child = try TestEnvironment.testChildPath()
        let sleeper: DocRun.Runner = { _, folder, _, _, timeout in
            Shell.run(executable: child, arguments: ["schlaf", "10"], cwd: folder, timeout: timeout, stdin: .closed)
        }
        let started = Date()
        let outcome = run(sleeper, timeout: 0.2)
        XCTAssertEqual(outcome, .failed(.timeout(0.2)))
        XCTAssertLessThan(Date().timeIntervalSince(started), 8)
        XCTAssertEqual(DocFailure.timeout(DocRun.timeout).sentence, "Die Doku-KI hat nach 15 Minuten nicht geantwortet.")
    }

    func testManualEditWithoutPermissionRunsNothing() throws {
        XCTAssertEqual(run(runner(FakeAI())), .written(ItemDoc.WriteResult(path: "docs/vorhaben/V-7-messwerte-als-diagramm.md"),
                                                       replacedManualEdit: false))
        let doc = projectDir.appendingPathComponent("docs/vorhaben/V-7-messwerte-als-diagramm.md")
        try (String(contentsOf: doc, encoding: .utf8) + "Von Hand.\n").write(to: doc, atomically: true, encoding: .utf8)
        let fake = FakeAI()
        let refused = run(runner(fake))
        XCTAssertEqual(refused, .failed(.manualEdits(tag: "V-7", path: "docs/vorhaben/V-7-messwerte-als-diagramm.md")))
        XCTAssertEqual(fake.calls, 0, "no AI run")
        if case .failed(let f) = refused { XCTAssertEqual(f.sentence, "Die Doku zu V-7 wurde von Hand geändert – sie bleibt, wie sie ist.") }
        XCTAssertTrue(try String(contentsOf: doc, encoding: .utf8).hasSuffix("Von Hand.\n"))

        guard case .written(_, let replaced) = run(runner(fake), overwrite: true) else { return XCTFail() }
        XCTAssertTrue(replaced)
        XCTAssertEqual(fake.calls, 1)
        XCTAssertTrue(DocPaths.isUntouched(doc))
    }

    func testTwoFilesWithOneIDTheTargetCounts() throws {
        // two machines wrote before and after a renaming: V-7-alt.md (first by name) and the target
        let dir = "docs/vorhaben/"
        let target = projectDir.appendingPathComponent(dir + "V-7-messwerte-als-diagramm.md")
        let old = projectDir.appendingPathComponent(dir + "V-7-alt.md")
        func untouched() -> String { DocPaths.compose(kind: .vorhaben, id: "item-7", stand: Date(), body: "# alt\n") }
        try write(untouched(), dir + "V-7-alt.md")
        try write(untouched() + "Von Hand.\n", dir + "V-7-messwerte-als-diagramm.md")
        XCTAssertEqual(ItemDoc.manualEdit(for: item, projectDir: projectDir, settings: DocSettings()),
                       ItemDoc.ManualEdit(path: dir + "V-7-messwerte-als-diagramm.md", overwrites: true))
        let fake = FakeAI()
        XCTAssertEqual(run(runner(fake)), .failed(.manualEdits(tag: "V-7", path: dir + "V-7-messwerte-als-diagramm.md")))
        XCTAssertEqual(fake.calls, 0)
        guard case .written(let result, let replaced) = run(runner(fake), overwrite: true) else { return XCTFail() }
        XCTAssertTrue(replaced, "the target changed by hand was written over")
        XCTAssertEqual(result.removedOld, dir + "V-7-alt.md")
        XCTAssertTrue(DocPaths.isUntouched(target))

        // the other way round: the old name was changed by hand, the target is untouched – asked, but nothing is lost
        try write(untouched() + "Von Hand.\n", dir + "V-7-alt.md")
        XCTAssertEqual(ItemDoc.manualEdit(for: item, projectDir: projectDir, settings: DocSettings()),
                       ItemDoc.ManualEdit(path: dir + "V-7-alt.md", overwrites: false))
        XCTAssertEqual(run(runner(fake)), .failed(.manualEdits(tag: "V-7", path: dir + "V-7-alt.md")))
        guard case .written(let again, let replacedAgain) = run(runner(fake), overwrite: true) else { return XCTFail() }
        XCTAssertFalse(replacedAgain, "no file changed by hand was written over")
        XCTAssertEqual(again.keptOld, dir + "V-7-alt.md")
        XCTAssertTrue(try String(contentsOf: old, encoding: .utf8).hasSuffix("Von Hand.\n"))
        XCTAssertTrue(DocOverview.manualEditQuestion(tag: "V-7", path: "x", overwrites: false).contains("bleibt liegen"))
    }

    func testCopilotIsRefusedWithTheSentence() {
        let fake = FakeAI()
        let outcome = run(runner(fake), drive: .copilot)
        XCTAssertEqual(fake.calls, 0)
        XCTAssertEqual(outcome, .failed(.blocked(DriveRules.documentProblem(.copilot)!)))
        XCTAssertEqual(DocRun.problem(for: .copilot),
                       "GitHub Copilot kann Relaybox nicht auf „nur lesen“ stellen – bitte für Dokumentieren eine andere KI wählen.")
        XCTAssertNil(DocRun.problem(for: .claude))
    }

    func testMissingFolderOrNoRepository() throws {
        let gone = DocRun.run(item: item, feature: nil, project: project, projectDir: tmp.appendingPathComponent("fehlt"),
                              drive: .claude, model: nil, settings: DocSettings(), overwriteManualEdits: false,
                              isInstalled: { _ in true }, runner: runner(FakeAI()))
        XCTAssertEqual(gone, .failed(.noProject))
        XCTAssertEqual(DocFailure.noProject.sentence, "Der Projektordner fehlt auf diesem Rechner.")
        let plain = tmp.appendingPathComponent("ohne-git")
        try FileManager.default.createDirectory(at: plain, withIntermediateDirectories: true)
        let fake = FakeAI()
        XCTAssertEqual(DocRun.run(item: item, feature: nil, project: project, projectDir: plain, drive: .claude, model: nil,
                                  settings: DocSettings(), overwriteManualEdits: false, isInstalled: { _ in true },
                                  runner: runner(fake)), .failed(.noProject))
        XCTAssertEqual(fake.calls, 0)
        let notInstalled = DocRun.run(item: item, feature: nil, project: project, projectDir: projectDir, drive: .agy, model: nil,
                                      settings: DocSettings(), overwriteManualEdits: false, isInstalled: { _ in false },
                                      runner: runner(fake))
        XCTAssertEqual(notInstalled, .failed(.notInstalled(.agy)))
    }

    // MARK: Arguments and the real start

    func testReadOnlyArguments() {
        let p = "Auftrag"
        XCTAssertEqual(AIRunner.readOnlyArguments(for: .claude, prompt: p, model: ModelName("sonnet"), timeout: 900),
                       ["--model", "sonnet", "-p", p, "--disallowedTools", "Bash", "Edit", "Write", "NotebookEdit"])
        XCTAssertFalse(AIRunner.readOnlyArguments(for: .claude, prompt: p, model: nil, timeout: 900)!.contains("--allowedTools"))
        XCTAssertEqual(AIRunner.readOnlyArguments(for: .codex, prompt: p, model: ModelName("gpt-5"), timeout: 900),
                       ["exec", "-m", "gpt-5", "-s", "read-only", p])
        XCTAssertEqual(AIRunner.readOnlyArguments(for: .agy, prompt: p, model: ModelName("gemini-3"), timeout: 900),
                       ["--model", "gemini-3", "--mode", "plan", "--print-timeout", "900s", "-p", p])
        XCTAssertEqual(AIRunner.readOnlyArguments(for: .agy, prompt: p, model: nil, timeout: 900),
                       ["--mode", "plan", "--print-timeout", "900s", "-p", p])
        XCTAssertNil(AIRunner.readOnlyArguments(for: .copilot, prompt: p, model: nil, timeout: 900))
        XCTAssertEqual(AIRunner.readOnlyArguments(for: .codex, prompt: "--frei", model: nil, timeout: 1), ["exec", "-s", "read-only", " --frei"],
                       "a prompt is never read as an option")
        // the Relaybox-Dienst (RF-97): claude without settings, hooks and MCP servers of the repository
        XCTAssertEqual(AIRunner.readOnlyArguments(for: .claude, prompt: p, model: ModelName("haiku"), timeout: 900, unattended: true),
                       ["--model", "haiku", "--setting-sources", "user", "--strict-mcp-config", "-p", p,
                        "--disallowedTools", "Bash", "Edit", "Write", "NotebookEdit"])
        XCTAssertEqual(AIRunner.readOnlyArguments(for: .codex, prompt: p, model: nil, timeout: 900, unattended: true),
                       ["exec", "-s", "read-only", p])
        XCTAssertEqual(AIRunner.readOnlyArguments(for: .agy, prompt: p, model: nil, timeout: 900, unattended: true),
                       ["--mode", "plan", "--print-timeout", "900s", "-p", p])
        XCTAssertNil(AIRunner.readOnlyArguments(for: .copilot, prompt: p, model: nil, timeout: 900, unattended: true))
        // RF-99: claude and codex held in the real run; agy ends without the documentation; Copilot can't be told to only read
        XCTAssertEqual(DriveKind.allCases.filter(AIRunner.isReadOnlyVerified), [.claude, .codex])
    }

    #if !os(Windows)
    // Windows: the stand-in is a POSIX shell script
    func testRunReadOnlyClosesTheInputAndPassesTheArguments() throws {
        let bin = tmp.appendingPathComponent("bin")
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        let script = bin.appendingPathComponent("claude")
        try "#!/bin/sh\nfor a in \"$@\"; do echo \"arg:$a\"; done\ncat\necho \"ende\"\n".write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        let started = Date()
        let r = AIRunner.runReadOnly(drive: .claude, cwd: projectDir.path, prompt: "Auftrag", model: nil, timeout: 20,
                                     forwardInterrupt: false, searchPaths: [bin.path])
        XCTAssertTrue(r.ok, r.stderr)
        XCTAssertEqual(r.stdout, "arg:-p\narg:Auftrag\narg:--disallowedTools\narg:Bash\narg:Edit\narg:Write\narg:NotebookEdit\nende\n",
                       "the input is closed: `cat` ends at once")
        XCTAssertLessThan(Date().timeIntervalSince(started), 10)

        let copilot = AIRunner.runReadOnly(drive: .copilot, cwd: projectDir.path, prompt: "Auftrag", model: nil, timeout: 20,
                                           forwardInterrupt: false, searchPaths: [bin.path])
        XCTAssertEqual(copilot.exitCode, 126)
        XCTAssertEqual(copilot.stderr, DriveRules.documentProblem(.copilot))
        XCTAssertEqual(AIRunner.runReadOnly(drive: .codex, cwd: projectDir.path, prompt: "x", model: nil, timeout: 20,
                                            forwardInterrupt: false, searchPaths: [bin.path]).exitCode, 127)
    }
    #endif
}
