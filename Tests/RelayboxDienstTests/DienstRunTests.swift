import Foundation
import XCTest
import RelayboxCore
@testable import RelayboxDienst

/// The build of the dienst up to the local commit (RF-58a): real git against a local bare repository, the AI CLIs as
/// stub scripts in a folder of the test – the search path holds nothing else but git, so no real AI CLI can be reached.
final class DienstRunTests: XCTestCase {
    private var scratch: DienstScratch!
    private var remote: URL!
    private var bin: URL!
    private var aiLog: URL!
    private var stubEnvironment: [String: String] = [:]
    private var configExtra = "UNBELEGTE_KI=\"ja\""
    private var dienstEnvironment: [String: String] = [:]

    override func setUpWithError() throws {
        scratch = try DienstScratch()
        bin = scratch.root.appendingPathComponent("bin")
        aiLog = scratch.root.appendingPathComponent("ki-aufrufe.log")
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        for name in ["claude", "codex", "agy"] { try writeStub(name) }
        // git sees an empty global configuration: no identity, settings or signing of the machine running the tests
        let emptyConfig = scratch.root.appendingPathComponent("gitconfig-leer")
        try Data().write(to: emptyConfig)
        stubEnvironment = ["GIT_CONFIG_GLOBAL": emptyConfig.path, "GIT_CONFIG_NOSYSTEM": "1", "KI_TEST_LOG": aiLog.path]

        // the project's repository: a bare repository with one commit on main
        let seed = scratch.root.appendingPathComponent("vorlage")
        try FileManager.default.createDirectory(at: seed, withIntermediateDirectories: true)
        DienstScratch.git(["init", "-q"], in: seed)
        DienstScratch.git(["checkout", "-q", "-b", "main"], in: seed)
        try Data("Wetterstation\n".utf8).write(to: seed.appendingPathComponent("README.md"))
        DienstScratch.git(["add", "-A"], in: seed)
        DienstScratch.git(["commit", "-q", "-m", "Anfang"], in: seed)
        remote = scratch.root.appendingPathComponent("wetterstation.git")
        DienstScratch.git(["clone", "-q", "--bare", seed.path, remote.path], in: scratch.root)

        let person = scratch.taskPool(machine: "buero-mac")
        try person.addProject(ProjectEntry(name: "wetterstation", remote: remote.path))
        try person.updateDienstPermission(project: "wetterstation") { $0.allow("bauserver", by: "buero-mac") }
        dienstEnvironment = ["RELAYBOX_DIENST_CONFIG": scratch.configURL.path, "PATH": "/usr/bin:/bin", "HOME": scratch.root.path]
    }

    override func tearDownWithError() throws {
        scratch = nil
    }

    // MARK: Setting

    /// A stub of an AI CLI: logs every call (one line per call, arguments separated by NUL); status calls
    /// (`--version`, `auth status`, `login status`) answer with exit 0. A build call (`-p`, `exec`) does what the
    /// `KI_TEST_*` variables say: write a file (`KI_TEST_DATEI`), commit it (`KI_TEST_COMMIT=ja`), dump its environment
    /// (`KI_TEST_UMGEBUNG`), name a folder (`KI_TEST_ORDNER`, default the working folder), answer like claude with
    /// a `subtype` (`KI_TEST_SUBTYPE`) and end with `KI_TEST_EXIT`.
    private func writeStub(_ name: String) throws {
        let script = """
        #!/bin/bash
        NAME=${0##*/}
        { printf -- '--- %s\\n' "$NAME"; for a in "$@"; do printf '%s\\0' "$a"; done; printf '\\n'; } >> "$KI_TEST_LOG"
        build=no
        for a in "$@"; do case "$a" in -p|exec) build=yes ;; esac; done
        if [ "$build" = no ]; then echo "0.0.0 ($NAME-Testattrappe)"; exit 0; fi
        if [ -n "$KI_TEST_UMGEBUNG" ]; then export -p > "$KI_TEST_UMGEBUNG"; fi
        if [ -n "$KI_TEST_DATEI" ]; then printf 'von %s\\n' "$NAME" > "$KI_TEST_DATEI"; fi
        if [ "$KI_TEST_COMMIT" = ja ]; then git add -A && git commit -q -m "KI: Regenmesser" || exit 9; fi
        ordner=${KI_TEST_ORDNER:-$PWD}
        case "$NAME" in
          claude) printf '{"type":"result","subtype":"%s","is_error":false,"result":"ORDNER: %s\\\\nFERTIG: erledigt"}\\n' "${KI_TEST_SUBTYPE:-success}" "$ordner" ;;
          codex)
            out=""; prev=""
            for a in "$@"; do if [ "$prev" = "-o" ]; then out=$a; fi; prev=$a; done
            printf 'ORDNER: %s\\nFERTIG: erledigt\\n' "$ordner" > "$out"
            echo "codex: fertig" ;;
          *) printf 'ORDNER: %s\\nFERTIG: erledigt\\n' "$ordner" ;;
        esac
        exit ${KI_TEST_EXIT:-0}
        """
        let url = bin.appendingPathComponent(name)
        try Data(script.utf8).write(to: url)
        try PrivateFiles.setRights(0o755, of: url)
    }

    /// The stubs, then git – nothing else.
    private var searchPaths: [String] {
        [bin.path] + DienstScratch.searchPaths.filter { !$0.contains("pruef-attrappen") }
    }

    private var programs: DienstPrograms {
        DienstPrograms(searchPaths: searchPaths, environment: stubEnvironment)
    }

    private var config: DienstConfig {
        DienstConfig.parse(scratch.basicConfig(extra: configExtra))
    }

    private var pool: TaskPool { scratch.taskPool(machine: "bauserver") }

    private func runner() -> DienstRun {
        DienstRun(name: "bauserver", config: config, pool: pool, data: scratch.data, programs: programs,
                  isShared: { _ in false }, carry: { _ in }, environment: dienstEnvironment)
    }

    /// A new item released for the dienst, claimed by it (`[dienst:start]`, run file `wartet`).
    private func claimed(_ title: String, drive: String = "claude") throws -> DienstQueue.Claim {
        try pool.updateDienstPermission(project: "wetterstation") { $0.buildDrive = drive }
        let person = scratch.taskPool(machine: "buero-mac")
        let item = try person.createItem(project: "wetterstation", title: title, stage: .ideas)
        let note = ItemNote(date: Date().addingTimeInterval(-60), machine: "buero-mac", text: DienstMarker.release(dienst: "bauserver"))
        _ = try person.update(id: item.id, project: "wetterstation") { $0.notes.append(note) }
        try scratch.writeConfig(scratch.basicConfig(extra: configExtra))
        let config = DienstConfig.load(from: scratch.configURL, environment: [:])!
        let queue = DienstQueue(name: "bauserver", projects: ["wetterstation"], pool: pool, journal: DienstJournal(data: scratch.data),
                                limit: DienstRunLimit(configURL: scratch.configURL, initial: config), settleSeconds: 0,
                                sleep: { _ in }, isShared: { _ in false }, carry: { _ in })
        return try XCTUnwrap(queue.next(now: Date()))
    }

    private var work: URL { scratch.data.appendingPathComponent("arbeit/wetterstation") }

    private func git(_ args: [String], in dir: URL) -> String {
        let r = Shell.run(executable: AIRunner.findExecutable("git", searchPaths: searchPaths) ?? "/usr/bin/git",
                          arguments: args, cwd: dir.path, timeout: 30, environment: stubEnvironment, stdin: .closed)
        return r.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func notes(_ claim: DienstQueue.Claim) -> [String] {
        pool.loadItem(id: claim.item.id, project: "wetterstation")?.notes.map(\.text) ?? []
    }

    private func failureNotes(_ claim: DienstQueue.Claim) -> [String] {
        notes(claim).filter { $0.hasPrefix("[dienst:fehler:bauserver]") }
    }

    /// The calls the stubs logged: program and arguments.
    private func aiCalls() -> [(program: String, arguments: [String])] {
        guard let text = try? String(contentsOf: aiLog, encoding: .utf8) else { return [] }
        var calls: [(String, [String])] = []
        for block in text.components(separatedBy: "--- ").dropFirst() {
            guard let newline = block.firstIndex(of: "\n") else { continue }
            let program = String(block[..<newline])
            let args = block[block.index(after: newline)...].split(separator: "\0", omittingEmptySubsequences: false)
                .map(String.init).filter { $0 != "\n" && !$0.isEmpty }
            calls.append((program, args))
        }
        return calls
    }

    private func buildCalls() -> [(program: String, arguments: [String])] {
        aiCalls().filter { $0.arguments.contains("-p") || $0.arguments.first == "exec" }
    }

    private func built(_ outcome: DienstRun.Outcome, file: StaticString = #filePath, line: UInt = #line) throws -> DienstRun.Built {
        guard case .built(let built) = outcome else {
            XCTFail("expected a build, got \(outcome)", file: file, line: line)
            throw XCTSkip("no build")
        }
        return built
    }

    // MARK: Up to the local commit

    func testBuildsUpToALocalCommitWithTheDienstsIdentity() throws {
        stubEnvironment["KI_TEST_DATEI"] = "regen.txt"
        let envDump = scratch.root.appendingPathComponent("ki-umgebung.txt")
        stubEnvironment["KI_TEST_UMGEBUNG"] = envDump.path
        let claim = try claimed("Regenmesser anbinden")
        let result = try built(runner().run(claim))

        XCTAssertEqual(result.branch, "relaybox/dienst/\(claim.item.tag)")
        XCTAssertEqual(result.base, "main")
        XCTAssertEqual(result.folder, work.path)
        XCTAssertEqual(result.answer.done, "erledigt")
        XCTAssertEqual(git(["symbolic-ref", "--short", "HEAD"], in: work), result.branch)
        XCTAssertEqual(git(["log", "-1", "--format=%s"], in: work), "\(claim.item.tag): Regenmesser anbinden")
        XCTAssertEqual(git(["log", "-1", "--format=%an <%ae>"], in: work), "Relaybox-Dienst bauserver <bauserver@users.noreply.example>",
                       "the dienst's identity – the global configuration is empty")
        XCTAssertEqual(git(["rev-parse", "HEAD"], in: work), result.head)
        XCTAssertEqual(git(["rev-list", "--count", "\(result.baseCommit)..HEAD"], in: work), "1")
        XCTAssertEqual(git(["status", "--porcelain"], in: work), "", "everything committed, the backlog mirror stays outside")
        XCTAssertTrue(FileManager.default.fileExists(atPath: work.appendingPathComponent(".relaybox/backlog.md").path))
        XCTAssertEqual(git(["ls-remote", "--heads", remote.path], in: work).components(separatedBy: "\n").count, 1,
                       "nothing uploaded yet")

        // the call: claude without settings or MCP servers from the repository, the prompt for a run without anyone watching
        let call = try XCTUnwrap(buildCalls().first)
        XCTAssertEqual(call.program, "claude")
        for word in ["--setting-sources", "user", "--strict-mcp-config", "--output-format", "json"] {
            XCTAssertTrue(call.arguments.contains(word), word)
        }
        XCTAssertFalse(call.arguments.contains("--mcp-config"))
        XCTAssertFalse(call.arguments.contains("--max-budget-usd"), "no KOSTEN_MAX_USD")
        let prompt = try XCTUnwrap(call.arguments.firstIndex(of: "-p").map { call.arguments[$0 + 1] })
        XCTAssertTrue(prompt.contains("Regenmesser anbinden"))
        XCTAssertTrue(prompt.hasSuffix(BuildPrompt.unattendedRules))

        // the cleaned environment
        let env = try String(contentsOf: envDump, encoding: .utf8)
        XCTAssertFalse(env.contains("RELAYBOX_DIENST_CONFIG"))
        XCTAssertTrue(env.contains("GIT_TERMINAL_PROMPT"))

        // pool: still „being built“, run file in phase bauen with the branch; no failure note
        XCTAssertEqual(failureNotes(claim), [])
        XCTAssertEqual(DienstState.of(pool.loadItem(id: claim.item.id, project: "wetterstation")!).phase, .baut("bauserver"))
        let record = try XCTUnwrap(try pool.dienstRuns(project: "wetterstation").first)
        XCTAssertEqual(record.phase, .bauen)
        XCTAssertEqual(record.branch, result.branch)
        XCTAssertEqual(result.record.phase, .bauen)

        // journal
        let journal = try XCTUnwrap(DienstRunJournal.load(folder: result.journal))
        XCTAssertEqual(journal.entry.ergebnis, "ok")
        XCTAssertEqual(journal.entry.zweig, result.branch)
        XCTAssertEqual(journal.entry.commit, result.head)
        XCTAssertEqual(journal.entry.schritte.map(\.phase), ["vorbereiten", "bauen"])
        XCTAssertEqual(result.journal.deletingLastPathComponent().deletingLastPathComponent().lastPathComponent, "protokolle")
        XCTAssertTrue(FileManager.default.fileExists(atPath: result.journal.appendingPathComponent("bauen.log").path))
        #if !os(Windows)
        XCTAssertEqual(PrivateFiles.rights(journal.url), 0o600)
        XCTAssertEqual(PrivateFiles.rights(result.journal), 0o700)
        #endif
    }

    func testTheAIsOwnCommitsCountAndCarryTheDienstsIdentity() throws {
        stubEnvironment["KI_TEST_DATEI"] = "regen.txt"
        stubEnvironment["KI_TEST_COMMIT"] = "ja"
        let claim = try claimed("Regenmesser", drive: "codex")
        let result = try built(runner().run(claim))
        XCTAssertEqual(git(["log", "-1", "--format=%s"], in: work), "KI: Regenmesser", "no second commit when nothing is left")
        XCTAssertEqual(git(["log", "-1", "--format=%an <%ae>"], in: work), "Relaybox-Dienst bauserver <bauserver@users.noreply.example>")
        XCTAssertEqual(result.answer.folder.map { ReviewVerdict.sameFolder($0, work.path) }, true, "read from codex' -o file")
        let call = try XCTUnwrap(buildCalls().first)
        XCTAssertEqual(Array(call.arguments.prefix(5)), ["exec", "-s", "workspace-write", "-C", work.path])
        XCTAssertTrue(call.arguments.contains("-o"))
    }

    func testARepeatGetsTheNextFreeBranchName() throws {
        stubEnvironment["KI_TEST_DATEI"] = "regen.txt"
        let claim = try claimed("Regenmesser")
        // the branch of an earlier run of this item already lies on the server
        let tag = claim.item.tag
        let other = scratch.root.appendingPathComponent("andere")
        DienstScratch.git(["clone", "-q", remote.path, other.path], in: scratch.root)
        DienstScratch.git(["push", "-q", "origin", "HEAD:refs/heads/relaybox/dienst/\(tag)"], in: other)
        let result = try built(runner().run(claim))
        XCTAssertEqual(result.branch, "relaybox/dienst/\(tag)-2")
    }

    // MARK: Checked, never the exit code alone

    func testNothingChangedEndsTheRun() throws {
        // agy ends with exit 0 also when it changed nothing (refused actions are dropped quietly)
        let claim = try claimed("Regenmesser", drive: "agy")
        guard case .failed(let sentence) = runner().run(claim) else { return XCTFail("expected a failure") }
        XCTAssertEqual(sentence, "Die KI hat nichts geändert.")
        XCTAssertEqual(failureNotes(claim), ["[dienst:fehler:bauserver] Die KI hat nichts geändert."])
        XCTAssertEqual(try pool.dienstRuns(project: "wetterstation"), [], "the run has ended")
        XCTAssertEqual(DienstState.of(pool.loadItem(id: claim.item.id, project: "wetterstation")!).phase,
                       .fehler("bauserver", text: "Die KI hat nichts geändert."))
        let call = try XCTUnwrap(buildCalls().first)
        XCTAssertEqual(call.program, "agy")
        XCTAssertEqual(Array(call.arguments.prefix(4)), ["--mode", "accept-edits", "--print-timeout", "3600s"])
    }

    func testWorkInAnotherFolderEndsTheRun() throws {
        stubEnvironment["KI_TEST_ORDNER"] = "/irgendwo/anders"
        let claim = try claimed("Regenmesser")
        guard case .failed(let sentence) = runner().run(claim) else { return XCTFail("expected a failure") }
        XCTAssertEqual(sentence, "Die KI hat in einem anderen Ordner gearbeitet (/irgendwo/anders).")
        XCTAssertEqual(failureNotes(claim), ["[dienst:fehler:bauserver] \(sentence)"])
    }

    func testAnExitCodeOtherThanZeroEndsTheRunAndKeepsTheIntermediateState() throws {
        stubEnvironment["KI_TEST_DATEI"] = "halb.txt"
        stubEnvironment["KI_TEST_EXIT"] = "3"
        let claim = try claimed("Regenmesser")
        guard case .failed(let sentence) = runner().run(claim) else { return XCTFail("expected a failure") }
        XCTAssertEqual(sentence, "Claude Code hat das Bauen mit Code 3 beendet. Der Zwischenstand ist gesichert.")
        let parked = git(["ls-remote", remote.path, "refs/relaybox/bauserver/*"], in: scratch.root)
        XCTAssertTrue(parked.contains("refs/relaybox/bauserver/relaybox%2Fdienst%2F\(claim.item.tag)"), parked)
        XCTAssertEqual(git(["status", "--porcelain"], in: work), "")
    }

    func testCostLimitReached() throws {
        configExtra += "\nKOSTEN_MAX_USD=\"5\""
        stubEnvironment["KI_TEST_DATEI"] = "halb.txt"
        stubEnvironment["KI_TEST_SUBTYPE"] = "error_max_budget_usd"
        let claim = try claimed("Regenmesser")
        guard case .failed(let sentence) = runner().run(claim) else { return XCTFail("expected a failure") }
        XCTAssertEqual(sentence, "Die Kostengrenze von 5 USD wurde erreicht. Der Zwischenstand ist gesichert.")
        let call = try XCTUnwrap(buildCalls().first)
        let budget = try XCTUnwrap(call.arguments.firstIndex(of: "--max-budget-usd"))
        XCTAssertEqual(call.arguments[budget + 1], "5")
    }

    // MARK: Not ready – nothing is cloned

    func testWithoutGitIdentityNothingRuns() throws {
        let claim = try claimed("Regenmesser")
        let noIdentity = DienstConfig.parse("NAME=\"bauserver\"\nDATEN=\"\(scratch.data.path)\"\nUNBELEGTE_KI=\"ja\"\n")
        let run = DienstRun(name: "bauserver", config: noIdentity, pool: pool, data: scratch.data, programs: programs,
                            isShared: { _ in false }, carry: { _ in }, environment: dienstEnvironment)
        guard case .failed(let sentence) = run.run(claim) else { return XCTFail("expected a failure") }
        XCTAssertEqual(sentence, "Auf „bauserver“ fehlen Name und E-Mail für Commits (rb-dienst einrichten).")
        XCTAssertFalse(FileManager.default.fileExists(atPath: work.path), "nothing cloned")
        XCTAssertEqual(buildCalls().count, 0)
        XCTAssertEqual(try pool.dienstRuns(project: "wetterstation"), [])
    }

    func testAnUnconfirmedCallNeedsTheSwitch() throws {
        configExtra = ""
        let claim = try claimed("Regenmesser")
        guard case .failed(let sentence) = runner().run(claim) else { return XCTFail("expected a failure") }
        XCTAssertEqual(sentence, "Claude Code ist auf „bauserver“ nicht einsatzbereit: Der Aufruf ohne Rückfragen ist noch nicht "
            + "im echten Lauf erprobt (freischalten: UNBELEGTE_KI=\"ja\").")
        XCTAssertEqual(buildCalls().count, 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: work.path))
    }

    func testAnAIThatIsNotInstalledIsNotReady() throws {
        try FileManager.default.removeItem(at: bin.appendingPathComponent("codex"))
        let claim = try claimed("Regenmesser", drive: "codex")
        guard case .failed(let sentence) = runner().run(claim) else { return XCTFail("expected a failure") }
        XCTAssertEqual(sentence, "ChatGPT (Codex) ist auf „bauserver“ nicht einsatzbereit: nicht installiert.")
    }

    // MARK: A working folder that isn't clean

    /// Builds once (so the working copy exists), then leaves a changed and an untracked file in it.
    private func dirtyWorkingCopy() throws {
        stubEnvironment["KI_TEST_DATEI"] = "regen.txt"
        _ = try built(runner().run(try claimed("Erster Lauf")))
        try Data("geändert\n".utf8).write(to: work.appendingPathComponent("README.md"))
        try Data("liegen geblieben\n".utf8).write(to: work.appendingPathComponent("rest.txt"))
        stubEnvironment["KI_TEST_DATEI"] = "wind.txt"
    }

    func testDirtyFolderIsParkedOnTheServer() throws {
        try dirtyWorkingCopy()
        let first = git(["symbolic-ref", "--short", "HEAD"], in: work)
        let claim = try claimed("Windmesser")
        let result = try built(runner().run(claim))

        let ref = GitSync.parkRef(machine: "bauserver", branch: first)
        let parked = git(["ls-remote", remote.path, ref], in: scratch.root)
        XCTAssertFalse(parked.isEmpty, "the old state lies on the dienst's park ref")
        let sha = String(parked.prefix(40))
        XCTAssertEqual(git(["show", "\(sha):rest.txt"], in: work), "liegen geblieben", "untracked files too")
        XCTAssertEqual(git(["show", "\(sha):README.md"], in: work), "geändert")
        XCTAssertEqual(failureNotes(claim), [], "parked on the server: no note")
        XCTAssertEqual(DienstRunJournal.load(folder: result.journal)?.entry.rettung, ref)
        // the new run started from the base, without the old files
        XCTAssertFalse(FileManager.default.fileExists(atPath: work.appendingPathComponent("rest.txt").path))
        XCTAssertEqual(try String(contentsOf: work.appendingPathComponent("README.md"), encoding: .utf8), "Wetterstation\n")
        XCTAssertEqual(git(["rev-list", "--count", "\(result.baseCommit)..HEAD"], in: work), "1")
    }

    func testDirtyFolderStaysAsLocalBranchWhenTheServerRefusesOwnRefs() throws {
        try dirtyWorkingCopy()
        let hook = remote.appendingPathComponent("hooks/update")
        try Data("#!/bin/sh\ncase \"$1\" in refs/relaybox/*) echo \"eigene Refs nicht erlaubt\" >&2; exit 1 ;; esac\nexit 0\n".utf8)
            .write(to: hook)
        try PrivateFiles.setRights(0o755, of: hook)
        let claim = try claimed("Windmesser")
        let result = try built(runner().run(claim))

        XCTAssertEqual(git(["ls-remote", remote.path, "refs/relaybox/*"], in: scratch.root), "", "nothing on the server")
        let rescue = git(["for-each-ref", "--format=%(refname:short)", "refs/heads/relaybox/dienst/rettung-*"], in: work)
        XCTAssertTrue(rescue.hasPrefix("relaybox/dienst/rettung-"), rescue)
        XCTAssertEqual(git(["show", "\(rescue):rest.txt"], in: work), "liegen geblieben")
        XCTAssertEqual(git(["show", "\(rescue):README.md"], in: work), "geändert")
        XCTAssertEqual(failureNotes(claim), ["[dienst:fehler:bauserver] Im Arbeitsordner lag ein alter Zwischenstand; er liegt auf dem "
            + "Server unter dem lokalen Zweig \(rescue) (nicht hochgeladen)."])
        XCTAssertEqual(result.branch, "relaybox/dienst/\(claim.item.tag)", "the run went on")
        XCTAssertEqual(git(["log", "-1", "--format=%s"], in: work), "\(claim.item.tag): Windmesser")
    }

    func testNothingIsResetWhenTheOldStateCannotBeCommitted() throws {
        try dirtyWorkingCopy()
        // another git process holds the index: neither `git add` nor a commit is possible
        try Data().write(to: work.appendingPathComponent(".git/index.lock"))
        let claim = try claimed("Windmesser")
        guard case .failed(let sentence) = runner().run(claim) else { return XCTFail("expected a failure") }
        XCTAssertTrue(sentence.hasPrefix("Im Arbeitsordner lag ein alter Zwischenstand, der sich nicht sichern ließ ("), sentence)
        XCTAssertTrue(sentence.hasSuffix("). Der Arbeitsordner bleibt, wie er ist."), sentence)
        XCTAssertEqual(failureNotes(claim), ["[dienst:fehler:bauserver] \(sentence)"])
        XCTAssertEqual(try String(contentsOf: work.appendingPathComponent("rest.txt"), encoding: .utf8), "liegen geblieben\n")
        XCTAssertEqual(try String(contentsOf: work.appendingPathComponent("README.md"), encoding: .utf8), "geändert\n")
        XCTAssertEqual(buildCalls().count, 1, "only the first run built")
        XCTAssertEqual(try pool.dienstRuns(project: "wetterstation").map(\.itemID).contains(claim.item.id), false)
    }

    func testOldRescueBranchesAreRemoved() throws {
        stubEnvironment["KI_TEST_DATEI"] = "regen.txt"
        _ = try built(runner().run(try claimed("Erster Lauf")))
        let formatter = DienstRun.stampFormatter(.current)
        let old = "relaybox/dienst/rettung-" + formatter.string(from: Date().addingTimeInterval(-31 * 24 * 3600))
        let young = "relaybox/dienst/rettung-" + formatter.string(from: Date().addingTimeInterval(-29 * 24 * 3600))
        DienstScratch.git(["branch", old], in: work)
        DienstScratch.git(["branch", young], in: work)
        stubEnvironment["KI_TEST_DATEI"] = "wind.txt"
        _ = try built(runner().run(try claimed("Windmesser")))
        let branches = git(["for-each-ref", "--format=%(refname:short)", "refs/heads/relaybox/dienst/"], in: work)
        XCTAssertFalse(branches.contains(old), branches)
        XCTAssertTrue(branches.contains(young), branches)
    }

    // MARK: Pure parts

    func testAnswerText() {
        let claude = #"{"type":"result","subtype":"success","is_error":false,"result":"ORDNER: /a\nFERTIG: gut"}"#
        XCTAssertEqual(BuildPrompt.parseResult(DienstRun.answerText(drive: .claude, stdout: claude, resultFile: nil)),
                       BuildPrompt.Result(folder: "/a", done: "gut"))
        XCTAssertEqual(DienstRun.answerText(drive: .claude, stdout: "ORDNER: /b", resultFile: nil), "ORDNER: /b", "no JSON")
        XCTAssertEqual(DienstRun.answerText(drive: .codex, stdout: "Fortschritt …", resultFile: "ORDNER: /c\n"), "ORDNER: /c\n")
        XCTAssertEqual(DienstRun.answerText(drive: .codex, stdout: "ORDNER: /d", resultFile: "  \n"), "ORDNER: /d")
        XCTAssertEqual(DienstRun.answerText(drive: .agy, stdout: #"{"response":"OFFEN: Tests"}"#, resultFile: nil), "OFFEN: Tests")
        let lines = "{\"type\":\"system\"}\n{\"type\":\"result\",\"result\":\"FERTIG: x\"}\n"
        XCTAssertEqual(DienstRun.answerText(drive: .claude, stdout: lines, resultFile: nil), "FERTIG: x")
    }

    func testBudgetReached() {
        XCTAssertTrue(DienstRun.budgetReached(claudeOutput: #"{"type":"result","subtype":"error_max_budget_usd","is_error":true}"#))
        XCTAssertFalse(DienstRun.budgetReached(claudeOutput: #"{"type":"result","subtype":"success"}"#))
        XCTAssertFalse(DienstRun.budgetReached(claudeOutput: "budget"))
        XCTAssertEqual(DienstRun.amountText(5), "5")
        XCTAssertEqual(DienstRun.amountText(2.5), "2.5")
    }

    func testBranchNamesAndDefaultBranch() {
        XCTAssertEqual(DienstRun.branchTag("V-12"), "V-12")
        XCTAssertEqual(DienstRun.branchTag("B-3"), "B-3")
        XCTAssertEqual(DienstRun.branchTag("../x y"), "x-y")
        XCTAssertEqual(DienstRun.branchTag("..."), "vorhaben")
        XCTAssertEqual(DienstRun.symrefBranch("ref: refs/heads/main\tHEAD\nabc123\tHEAD\n"), "main")
        XCTAssertEqual(DienstRun.symrefBranch("ref: refs/heads/trunk HEAD"), "trunk")
        XCTAssertNil(DienstRun.symrefBranch("abc123\tHEAD\n"))
        let item = WorkItem(number: 7, project: "wetterstation", title: "Regen\nmesser")
        XCTAssertEqual(DienstRun.commitMessage(item), "V-7: Regen messer")
    }
}
