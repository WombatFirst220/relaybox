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
        for name in ["claude", "codex", "agy", "copilot", "gemini"] { try writeStub(name) }
        try writeGitHubStub()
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
    /// (`--version`, `auth status`, `login status`) answer with exit 0 – exit 1 for a program named in
    /// `KI_TEST_ABGEMELDET` (signed out). A review call (its prompt asks for `ERGEBNIS: OK`; ASCII – arguments may reach the stub decomposed) answers with
    /// `ORDNER: <Ordner>` (`KI_TEST_PRUEF_ORDNER`, default the working folder) and `ERGEBNIS: <n-tes Urteil>` from
    /// `KI_TEST_URTEILE` (`|`-separated, one per review, the last one repeats; default `OK alles gut`) and ends with
    /// `KI_TEST_PRUEF_EXIT`. A build call (`-p`, `exec`) does what the `KI_TEST_*` variables say: write a file
    /// (`KI_TEST_DATEI` – its content names the build round, so a rework changes it), commit it (`KI_TEST_COMMIT=ja`),
    /// dump its environment (`KI_TEST_UMGEBUNG`), name a folder (`KI_TEST_ORDNER`, default the working folder; none with
    /// `KI_TEST_OHNE_ORDNER=ja`), answer
    /// like claude with a `subtype` (`KI_TEST_SUBTYPE`) and end with `KI_TEST_EXIT`; from the second build on
    /// `KI_TEST_NACHBESSERN=nichts` changes nothing; the first build sleeps `KI_TEST_SCHLAF` seconds after writing its
    /// file (and says so in `<log>.schlaeft`).
    private func writeStub(_ name: String) throws {
        let script = """
        #!/bin/bash
        NAME=${0##*/}
        { printf -- '--- %s\\n' "$NAME"; for a in "$@"; do printf '%s\\0' "$a"; done; printf '\\n'; } >> "$KI_TEST_LOG"
        build=no
        review=no
        doku=no
        for a in "$@"; do case "$a" in -p|exec) build=yes ;; *"ERGEBNIS: OK"*) review=yes ;; *"Du schreibst die Dokumentation"*) doku=yes ;; esac; done
        if [ "$build" = no ]; then
          case ",$KI_TEST_ABGEMELDET," in *",$NAME,"*) echo "nicht angemeldet" >&2; exit 1 ;; esac
          echo "0.0.0 ($NAME-Testattrappe)"; exit 0
        fi
        if [ "$doku" = yes ]; then
          if [ -n "$KI_TEST_DOKU_DATEI" ]; then printf 'von der Doku-KI %s\n' "$NAME" > "$KI_TEST_DOKU_DATEI"; fi
          if [ -n "$KI_TEST_DOKU_SCHLAF" ]; then sleep "$KI_TEST_DOKU_SCHLAF"; fi
          printf 'ORDNER: %s\n## Ziel\nRegen messen (%s)\n## Fachliche Beschreibung\nMisst Regen.\n## Technische Umsetzung\nEine Datei.\n## Offene Punkte\nKeine.\n' "${KI_TEST_DOKU_ORDNER:-$PWD}" "$NAME"
          exit ${KI_TEST_DOKU_EXIT:-0}
        fi
        if [ "$review" = yes ]; then
          n=$(cat "$KI_TEST_LOG.pruefungen" 2>/dev/null || echo 0); n=$((n + 1)); echo "$n" > "$KI_TEST_LOG.pruefungen"
          urteil=$(printf '%s\\n' "${KI_TEST_URTEILE:-OK alles gut}" | awk -F'|' -v n="$n" '{ if (n > NF) n = NF; print $n }')
          printf 'Bericht von %s\\nORDNER: %s\\nERGEBNIS: %s\\n' "$NAME" "${KI_TEST_PRUEF_ORDNER:-$PWD}" "$urteil"
          exit ${KI_TEST_PRUEF_EXIT:-0}
        fi
        b=$(cat "$KI_TEST_LOG.bauten" 2>/dev/null || echo 0); b=$((b + 1)); echo "$b" > "$KI_TEST_LOG.bauten"
        if [ -n "$KI_TEST_UMGEBUNG" ]; then export -p > "$KI_TEST_UMGEBUNG"; fi
        if [ -n "$KI_TEST_DATEI" ] && { [ "$b" = 1 ] || [ "$KI_TEST_NACHBESSERN" != nichts ]; }; then
          printf 'von %s, Bau %s\\n' "$NAME" "$b" > "$KI_TEST_DATEI"
        fi
        if [ -n "$KI_TEST_SCHLAF" ] && [ "$b" = 1 ]; then echo "schlaeft" > "$KI_TEST_LOG.schlaeft"; sleep "$KI_TEST_SCHLAF"; fi
        if [ "$KI_TEST_COMMIT" = ja ]; then git add -A && git commit -q -m "KI: Regenmesser" || exit 9; fi
        ordner="ORDNER: ${KI_TEST_ORDNER:-$PWD}"
        if [ "$KI_TEST_OHNE_ORDNER" = ja ]; then ordner=""; fi
        case "$NAME" in
          claude) printf '{"type":"result","subtype":"%s","is_error":false,"result":"%s\\\\nFERTIG: erledigt"}\\n' "${KI_TEST_SUBTYPE:-success}" "$ordner" ;;
          codex)
            out=""; prev=""
            for a in "$@"; do if [ "$prev" = "-o" ]; then out=$a; fi; prev=$a; done
            printf '%s\\nFERTIG: erledigt\\n' "$ordner" > "$out"
            echo "codex: fertig" ;;
          *) printf '%s\\nFERTIG: erledigt\\n' "$ordner" ;;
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

    private func runner(aiRun: DienstRun.AIRun? = nil, accessCode: String? = nil,
                        watchInterval: TimeInterval = DienstRun.watchInterval) -> DienstRun {
        DienstRun(name: "bauserver", config: config, pool: pool, data: scratch.data, programs: programs,
                  isShared: { _ in false }, carry: { _ in }, aiRun: aiRun ?? DienstRun.loggedAIRun,
                  environment: dienstEnvironment, accessCode: accessCode, watchInterval: watchInterval)
    }

    /// A stub of `gh`: logs like the AI stubs; `--version` and `auth status` answer (signed out with
    /// `GH_TEST_ABGEMELDET=ja`); `pr create` keeps its body (stdin) in `<log>.pr-rumpf` and answers with an address – or
    /// with `GH_TEST_PR_FEHLER` on stderr and exit 1.
    private func writeGitHubStub() throws {
        let script = """
        #!/bin/bash
        { printf -- '--- gh\\n'; for a in "$@"; do printf '%s\\0' "$a"; done; printf '\\n'; } >> "$KI_TEST_LOG"
        case "$1" in
          --version) echo "gh version 2.0.0 (Testattrappe)"; exit 0 ;;
          auth) if [ "$GH_TEST_ABGEMELDET" = ja ]; then echo "You are not logged into any GitHub hosts. To log in, run: gh auth login" >&2; exit 1; fi
                echo "Logged in to github.com"; exit 0 ;;
          pr) cat > "$KI_TEST_LOG.pr-rumpf"
              if [ -n "$GH_TEST_PR_FEHLER" ]; then echo "$GH_TEST_PR_FEHLER" >&2; exit 1; fi
              echo "https://github.com/beispiel/wetterstation/pull/7"; exit 0 ;;
        esac
        exit 1
        """
        let url = bin.appendingPathComponent("gh")
        try Data(script.utf8).write(to: url)
        try PrivateFiles.setRights(0o755, of: url)
    }

    /// A new item released for the dienst, claimed by it (`[dienst:start]`, run file `wartet`). `drive` goes into
    /// `dienst.json › bauen` (nil: none – the project's AI in the pool builds).
    private func claimed(_ title: String, drive: String? = "claude") throws -> DienstQueue.Claim {
        try XCTUnwrap(claim(title, drive: drive))
    }

    /// As `claimed`, nil when the dienst doesn't claim it (the item then has its failure note).
    private func claim(_ title: String, drive: String? = "claude") throws -> DienstQueue.Claim? {
        try pool.updateDienstPermission(project: "wetterstation") { $0.buildDrive = drive }
        let person = scratch.taskPool(machine: "buero-mac")
        let item = try person.createItem(project: "wetterstation", title: title, stage: .ideas)
        let note = ItemNote(date: Date().addingTimeInterval(-60), machine: "buero-mac", text: DienstMarker.release(dienst: "bauserver"))
        _ = try person.update(id: item.id, project: "wetterstation") { $0.notes.append(note) }
        lastItemID = item.id
        try scratch.writeConfig(scratch.basicConfig(extra: configExtra))
        let config = DienstConfig.load(from: scratch.configURL, environment: [:])!
        let queue = DienstQueue(name: "bauserver", projects: ["wetterstation"], pool: pool, journal: DienstJournal(data: scratch.data),
                                limit: DienstRunLimit(configURL: scratch.configURL, initial: config), settleSeconds: 0,
                                sleep: { _ in }, isShared: { _ in false }, carry: { _ in }, config: config)
        return queue.next(now: Date())
    }

    /// The item of the last `claim`.
    private var lastItemID: String?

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
        aiCalls().filter { ($0.arguments.contains("-p") || $0.arguments.first == "exec") && !Self.isReview($0.arguments)
            && !Self.isDoc($0.arguments) }
    }

    private func docCalls() -> [(program: String, arguments: [String])] {
        aiCalls().filter { Self.isDoc($0.arguments) }
    }

    private static func isDoc(_ arguments: [String]) -> Bool {
        arguments.contains { $0.contains("Du schreibst die Dokumentation") }
    }

    private func reviewCalls() -> [(program: String, arguments: [String])] {
        aiCalls().filter { Self.isReview($0.arguments) }
    }

    private static func isReview(_ arguments: [String]) -> Bool {
        arguments.contains { $0.contains("ERGEBNIS: OK") }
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
        let result = try built(runner().buildAndReview(claim))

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

        // pool: still „being built“, run file in phase pruefen (the review followed) with the branch; no failure note
        XCTAssertEqual(failureNotes(claim), [])
        XCTAssertEqual(DienstState.of(pool.loadItem(id: claim.item.id, project: "wetterstation")!).phase, .baut("bauserver"))
        let record = try XCTUnwrap(try pool.dienstRuns(project: "wetterstation").first)
        XCTAssertEqual(record.phase, .pruefen)
        XCTAssertEqual(record.branch, result.branch)
        XCTAssertEqual(result.record.phase, .pruefen)

        // journal
        let journal = try XCTUnwrap(DienstRunJournal.load(folder: result.journal))
        XCTAssertEqual(journal.entry.ergebnis, "ok")
        XCTAssertEqual(journal.entry.zweig, result.branch)
        XCTAssertEqual(journal.entry.commit, result.head)
        XCTAssertEqual(journal.entry.schritte.map(\.phase), ["vorbereiten", "bauen", "pruefen"])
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
        let result = try built(runner().buildAndReview(claim))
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
        let result = try built(runner().buildAndReview(claim))
        XCTAssertEqual(result.branch, "relaybox/dienst/\(tag)-2")
    }

    // MARK: Checked, never the exit code alone

    func testNothingChangedEndsTheRun() throws {
        // agy ends with exit 0 also when it changed nothing (refused actions are dropped quietly)
        let claim = try claimed("Regenmesser", drive: "agy")
        guard case .failed(let sentence) = runner().buildAndReview(claim) else { return XCTFail("expected a failure") }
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
        guard case .failed(let sentence) = runner().buildAndReview(claim) else { return XCTFail("expected a failure") }
        XCTAssertEqual(sentence, "Die KI hat in einem anderen Ordner gearbeitet (/irgendwo/anders).")
        XCTAssertEqual(failureNotes(claim), ["[dienst:fehler:bauserver] \(sentence)"])
    }

    /// Never only the exit code: an answer without „ORDNER:“ counts as not confirmed (Stapel-D-Nachprüfung).
    func testAnAnswerWithoutTheFolderEndsTheRunAndKeepsTheIntermediateState() throws {
        stubEnvironment["KI_TEST_DATEI"] = "halb.txt"
        stubEnvironment["KI_TEST_OHNE_ORDNER"] = "ja"
        let claim = try claimed("Regenmesser")
        guard case .failed(let sentence) = runner().buildAndReview(claim) else { return XCTFail("expected a failure") }
        XCTAssertEqual(sentence, "Die KI hat ihren Arbeitsordner nicht genannt (Zeile „ORDNER: …“ fehlt). Der Zwischenstand ist gesichert.")
        XCTAssertEqual(failureNotes(claim), ["[dienst:fehler:bauserver] \(sentence)"])
        let parked = git(["ls-remote", remote.path, "refs/relaybox/bauserver/*"], in: scratch.root)
        XCTAssertTrue(parked.contains("refs/relaybox/bauserver/relaybox%2Fdienst%2F\(claim.item.tag)"), parked)
        XCTAssertTrue(reviewCalls().isEmpty, "nothing reviewed")
    }

    func testAnExitCodeOtherThanZeroEndsTheRunAndKeepsTheIntermediateState() throws {
        stubEnvironment["KI_TEST_DATEI"] = "halb.txt"
        stubEnvironment["KI_TEST_EXIT"] = "3"
        let claim = try claimed("Regenmesser")
        guard case .failed(let sentence) = runner().buildAndReview(claim) else { return XCTFail("expected a failure") }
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
        guard case .failed(let sentence) = runner().buildAndReview(claim) else { return XCTFail("expected a failure") }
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
        guard case .failed(let sentence) = run.buildAndReview(claim) else { return XCTFail("expected a failure") }
        XCTAssertEqual(sentence, "Auf „bauserver“ fehlen Name und E-Mail für Commits (rb-dienst einrichten).")
        XCTAssertFalse(FileManager.default.fileExists(atPath: work.path), "nothing cloned")
        XCTAssertEqual(buildCalls().count, 0)
        XCTAssertEqual(try pool.dienstRuns(project: "wetterstation"), [])
    }

    func testAnUnconfirmedCallNeedsTheSwitch() throws {
        configExtra = ""
        let claim = try claimed("Regenmesser")
        guard case .failed(let sentence) = runner().buildAndReview(claim) else { return XCTFail("expected a failure") }
        XCTAssertEqual(sentence, "Claude Code ist auf „bauserver“ nicht einsatzbereit: Der Aufruf ohne Rückfragen ist noch nicht "
            + "im echten Lauf erprobt (freischalten: UNBELEGTE_KI=\"ja\").")
        XCTAssertEqual(buildCalls().count, 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: work.path))
    }

    func testAnAIThatIsNotInstalledIsNotReady() throws {
        try FileManager.default.removeItem(at: bin.appendingPathComponent("codex"))
        let claim = try claimed("Regenmesser", drive: "codex")
        guard case .failed(let sentence) = runner().buildAndReview(claim) else { return XCTFail("expected a failure") }
        XCTAssertEqual(sentence, "ChatGPT (Codex) ist auf „bauserver“ nicht einsatzbereit: nicht installiert.")
    }

    // MARK: A working folder that isn't clean

    /// Builds once (so the working copy exists), then leaves a changed and an untracked file in it.
    private func dirtyWorkingCopy() throws {
        stubEnvironment["KI_TEST_DATEI"] = "regen.txt"
        _ = try built(runner().buildAndReview(try claimed("Erster Lauf")))
        try Data("geändert\n".utf8).write(to: work.appendingPathComponent("README.md"))
        try Data("liegen geblieben\n".utf8).write(to: work.appendingPathComponent("rest.txt"))
        stubEnvironment["KI_TEST_DATEI"] = "wind.txt"
    }

    func testDirtyFolderIsParkedOnTheServer() throws {
        try dirtyWorkingCopy()
        let first = git(["symbolic-ref", "--short", "HEAD"], in: work)
        let claim = try claimed("Windmesser")
        let result = try built(runner().buildAndReview(claim))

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
        let result = try built(runner().buildAndReview(claim))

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
        guard case .failed(let sentence) = runner().buildAndReview(claim) else { return XCTFail("expected a failure") }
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
        _ = try built(runner().buildAndReview(try claimed("Erster Lauf")))
        let formatter = DienstRun.stampFormatter(.current)
        let old = "relaybox/dienst/rettung-" + formatter.string(from: Date().addingTimeInterval(-31 * 24 * 3600))
        let young = "relaybox/dienst/rettung-" + formatter.string(from: Date().addingTimeInterval(-29 * 24 * 3600))
        DienstScratch.git(["branch", old], in: work)
        DienstScratch.git(["branch", young], in: work)
        stubEnvironment["KI_TEST_DATEI"] = "wind.txt"
        _ = try built(runner().buildAndReview(try claimed("Windmesser")))
        let branches = git(["for-each-ref", "--format=%(refname:short)", "refs/heads/relaybox/dienst/"], in: work)
        XCTAssertFalse(branches.contains(old), branches)
        XCTAssertTrue(branches.contains(young), branches)
    }

    // MARK: Reviewing and reworking (RF-58b)

    /// The notes of the item from the dienst's start on, each cut to its marker.
    private func markers(_ claim: DienstQueue.Claim) -> [String] {
        notes(claim).compactMap { text -> String? in
            guard text.hasPrefix("["), let end = text.firstIndex(of: "]") else { return nil }
            return String(text[...end])
        }.filter { $0 != "[dienst:freigabe:bauserver]" }
    }

    private func item(_ claim: DienstQueue.Claim) throws -> WorkItem {
        try XCTUnwrap(pool.loadItem(id: claim.item.id, project: "wetterstation"))
    }

    func testPassedReviewLeavesTheItemInBuildWithThePassedBadge() throws {
        stubEnvironment["KI_TEST_DATEI"] = "regen.txt"
        stubEnvironment["KI_TEST_URTEILE"] = "OK Tests grün"
        let claim = try claimed("Regenmesser")
        let result = try built(runner().buildAndReview(claim))

        XCTAssertEqual(result.review, .passed(reviewer: .codex, summary: "Tests grün"))
        XCTAssertEqual(result.rounds, 0)
        let current = try item(claim)
        XCTAssertEqual(current.reviewBadge, .passed(reviewer: "codex", summary: "Tests grün", model: nil))
        XCTAssertEqual(current.stage, .build, "„Fertig“ sets a person")
        XCTAssertEqual(markers(claim), ["[dienst:start:bauserver]", "[entwickelt-mit:claude]", "[pruefung:ok:codex]"])
        XCTAssertEqual(failureNotes(claim), [])

        // the review call: codex, in the working copy, may write there (tests), with the prompt of `ReviewRun`
        let call = try XCTUnwrap(reviewCalls().first)
        XCTAssertEqual(call.program, "codex")
        XCTAssertEqual(Array(call.arguments.prefix(3)), ["exec", "-s", "workspace-write"])
        XCTAssertEqual(reviewCalls().count, 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: result.journal.appendingPathComponent("pruefen.log").path))
        let record = try XCTUnwrap(try pool.dienstRuns(project: "wetterstation").first)
        XCTAssertEqual(record.reviewDrive, "codex")
        XCTAssertEqual(record.round, 0)
        let journal = try XCTUnwrap(DienstRunJournal.load(folder: result.journal))
        XCTAssertEqual(journal.entry.pruefKI, "codex")
        XCTAssertEqual(journal.entry.pruefung, "bestanden")
    }

    func testClaudeReviewsWithoutSettingsFromTheRepository() throws {
        stubEnvironment["KI_TEST_DATEI"] = "regen.txt"
        try pool.updateDienstPermission(project: "wetterstation") { $0.reviewDrive = "claude" }
        let claim = try claimed("Regenmesser", drive: "codex")
        let result = try built(runner().buildAndReview(claim))
        XCTAssertEqual(result.review, .passed(reviewer: .claude, summary: "alles gut"))
        let call = try XCTUnwrap(reviewCalls().first)
        XCTAssertEqual(call.program, "claude")
        XCTAssertEqual(Array(call.arguments.prefix(4)), ["--setting-sources", "user", "--strict-mcp-config", "-p"])
        XCTAssertEqual(Array(call.arguments.suffix(2)), ["--allowedTools", "Bash"])
    }

    func testRejectedThenReworkedAndPassed() throws {
        stubEnvironment["KI_TEST_DATEI"] = "regen.txt"
        stubEnvironment["KI_TEST_URTEILE"] = "ZURUECK Tests fehlen.|OK jetzt mit Tests"
        let claim = try claimed("Regenmesser")
        let result = try built(runner().buildAndReview(claim))

        XCTAssertEqual(result.review, .passed(reviewer: .codex, summary: "jetzt mit Tests"))
        XCTAssertEqual(result.rounds, 1)
        XCTAssertEqual(markers(claim), ["[dienst:start:bauserver]", "[entwickelt-mit:claude]", "[pruefung:zurueck:codex]",
                                        "[entwickelt-mit:claude]", "[pruefung:ok:codex]"])
        XCTAssertEqual(try item(claim).reviewBadge, .passed(reviewer: "codex", summary: "jetzt mit Tests", model: nil))
        XCTAssertEqual(try item(claim).stage, .build)

        // the rework got the reason, built a second commit on the same branch
        let builds = buildCalls()
        XCTAssertEqual(builds.count, 2)
        let prompt = try XCTUnwrap(builds[1].arguments.firstIndex(of: "-p").map { builds[1].arguments[$0 + 1] })
        XCTAssertTrue(prompt.contains("Die Prüfung hat das Ergebnis zurückgegeben: Tests fehlen. Behebe das."), prompt)
        XCTAssertEqual(reviewCalls().count, 2)
        XCTAssertEqual(git(["rev-list", "--count", "\(result.baseCommit)..HEAD"], in: work), "2")
        XCTAssertEqual(git(["rev-parse", "HEAD"], in: work), result.head)
        XCTAssertEqual(git(["symbolic-ref", "--short", "HEAD"], in: work), result.branch)
        for log in ["bauen.log", "pruefen.log", "bauen-2.log", "pruefen-2.log"] {
            XCTAssertTrue(FileManager.default.fileExists(atPath: result.journal.appendingPathComponent(log).path), log)
        }
        let journal = try XCTUnwrap(DienstRunJournal.load(folder: result.journal))
        XCTAssertEqual(journal.entry.schritte.map(\.phase), ["vorbereiten", "bauen", "pruefen", "bauen", "pruefen"])
        XCTAssertEqual(journal.entry.schritte.map(\.ergebnis), ["ok", "ok", "zurückgegeben", "ok", "bestanden"])
        XCTAssertEqual(journal.entry.runde, 1)
        XCTAssertEqual(journal.entry.commit, result.head)
    }

    func testRejectedAgainAfterTheLastRoundGoesOnRejected() throws {
        stubEnvironment["KI_TEST_DATEI"] = "regen.txt"
        stubEnvironment["KI_TEST_URTEILE"] = "ZURUECK Tests fehlen|ZURUECK immer noch rot"
        let claim = try claimed("Regenmesser")
        let result = try built(runner().buildAndReview(claim))

        XCTAssertEqual(result.review, .rejected(reviewer: .codex, summary: "immer noch rot"))
        XCTAssertEqual(result.rounds, 1, "NACHBESSERN defaults to 1")
        XCTAssertEqual(markers(claim), ["[dienst:start:bauserver]", "[entwickelt-mit:claude]", "[pruefung:zurueck:codex]",
                                        "[entwickelt-mit:claude]", "[pruefung:zurueck:codex]"])
        XCTAssertEqual(try item(claim).reviewBadge, .rejected(reviewer: "codex", summary: "immer noch rot", model: nil))
        XCTAssertEqual(failureNotes(claim), [], "given back is no failure of the run")
        XCTAssertEqual(buildCalls().count, 2)
        XCTAssertEqual(DienstRunJournal.load(folder: result.journal)?.entry.pruefung, "zurückgegeben")
    }

    func testWithoutReworkRoundsTheFirstVerdictStands() throws {
        configExtra += "\nNACHBESSERN=\"0\""
        stubEnvironment["KI_TEST_DATEI"] = "regen.txt"
        stubEnvironment["KI_TEST_URTEILE"] = "ZURUECK Tests fehlen"
        let claim = try claimed("Regenmesser")
        let result = try built(runner().buildAndReview(claim))
        XCTAssertEqual(result.review, .rejected(reviewer: .codex, summary: "Tests fehlen"))
        XCTAssertEqual(result.rounds, 0)
        XCTAssertEqual(buildCalls().count, 1)
        XCTAssertEqual(reviewCalls().count, 1)
    }

    func testAReworkThatChangesNothingKeepsTheVerdict() throws {
        stubEnvironment["KI_TEST_DATEI"] = "regen.txt"
        stubEnvironment["KI_TEST_NACHBESSERN"] = "nichts"
        stubEnvironment["KI_TEST_URTEILE"] = "ZURUECK Tests fehlen|OK"
        let claim = try claimed("Regenmesser")
        let result = try built(runner().buildAndReview(claim))
        XCTAssertEqual(result.review, .rejected(reviewer: .codex, summary: "Tests fehlen"))
        XCTAssertEqual(reviewCalls().count, 1, "nothing new to review")
        XCTAssertEqual(markers(claim), ["[dienst:start:bauserver]", "[entwickelt-mit:claude]", "[pruefung:zurueck:codex]"])
        XCTAssertEqual(try item(claim).reviewBadge, .rejected(reviewer: "codex", summary: "Tests fehlen", model: nil))
        XCTAssertEqual(git(["rev-list", "--count", "\(result.baseCommit)..HEAD"], in: work), "1")
    }

    func testNoReviewerReadyGoesOnUnreviewed() throws {
        for name in ["codex", "agy"] { try FileManager.default.removeItem(at: bin.appendingPathComponent(name)) }
        stubEnvironment["KI_TEST_DATEI"] = "regen.txt"
        let claim = try claimed("Regenmesser")
        let result = try built(runner().buildAndReview(claim))

        XCTAssertEqual(result.review, .unreviewed("Keine Prüf-KI eines anderen Herstellers einsatzbereit."))
        XCTAssertEqual(reviewCalls().count, 0)
        XCTAssertEqual(markers(claim), ["[dienst:start:bauserver]", "[entwickelt-mit:claude]", "[ungeprueft]",
                                        "[dienst:fehler:bauserver]"])
        XCTAssertEqual(failureNotes(claim), ["[dienst:fehler:bauserver] Keine Prüf-KI eines anderen Herstellers einsatzbereit."])
        XCTAssertEqual(try item(claim).reviewBadge, .unreviewed)
        XCTAssertEqual(git(["rev-list", "--count", "\(result.baseCommit)..HEAD"], in: work), "1", "the build stays")
        XCTAssertEqual(DienstRunJournal.load(folder: result.journal)?.entry.pruefung, "ungeprüft")
    }

    func testASignedOutReviewerIsNotReady() throws {
        stubEnvironment["KI_TEST_ABGEMELDET"] = "codex"
        stubEnvironment["KI_TEST_DATEI"] = "regen.txt"
        let claim = try claimed("Regenmesser")
        let result = try built(runner().buildAndReview(claim))
        XCTAssertEqual(result.review, .passed(reviewer: .agy, summary: "alles gut"), "codex is signed out: agy reviews")
        XCTAssertEqual(reviewCalls().map(\.program), ["agy"])
    }

    func testTheWishedReviewerOfTheDienstWins() throws {
        stubEnvironment["KI_TEST_DATEI"] = "regen.txt"
        try pool.updateDienstPermission(project: "wetterstation") { $0.reviewDrive = "agy" }
        let claim = try claimed("Regenmesser")
        XCTAssertEqual(try built(runner().buildAndReview(claim)).review, .passed(reviewer: .agy, summary: "alles gut"))
    }

    func testAWishedReviewerThatIsNotReadyGivesWay() throws {
        try FileManager.default.removeItem(at: bin.appendingPathComponent("agy"))
        stubEnvironment["KI_TEST_DATEI"] = "regen.txt"
        try pool.updateDienstPermission(project: "wetterstation") { $0.reviewDrive = "agy" }
        let claim = try claimed("Regenmesser")
        XCTAssertEqual(try built(runner().buildAndReview(claim)).review, .passed(reviewer: .codex, summary: "alles gut"))
    }

    func testAReviewerOfTheBuildersVendorIsNeverTaken() throws {
        stubEnvironment["KI_TEST_DATEI"] = "regen.txt"
        try pool.updateDienstPermission(project: "wetterstation") { $0.reviewDrive = "codex" }
        let claim = try claimed("Regenmesser", drive: "codex")
        let result = try built(runner().buildAndReview(claim))
        guard case .passed(let reviewer, _) = result.review else { return XCTFail("\(result.review)") }
        XCTAssertNotEqual(reviewer, .codex)
        XCTAssertFalse(reviewCalls().contains { $0.program == "codex" })
    }

    func testAnUnknownReviewerInTheProjectIsNeverReplacedSilently() throws {
        stubEnvironment["KI_TEST_DATEI"] = "regen.txt"
        try pool.updateDienstPermission(project: "wetterstation") { $0.reviewDrive = "neue-ki" }
        let claim = try claimed("Regenmesser")
        let result = try built(runner().buildAndReview(claim))
        XCTAssertEqual(result.review, .unreviewed("Für Prüfen ist in wetterstation eine KI eingetragen, die hier nicht geht."))
        XCTAssertEqual(reviewCalls().count, 0)
    }

    func testACrashedReviewerIsUnreviewedNotRejected() throws {
        stubEnvironment["KI_TEST_DATEI"] = "regen.txt"
        stubEnvironment["KI_TEST_PRUEF_EXIT"] = "3"
        let claim = try claimed("Regenmesser")
        let result = try built(runner().buildAndReview(claim))
        XCTAssertEqual(result.review, .unreviewed("Nicht geprüft: ChatGPT (Codex) hat das Prüfen mit Code 3 beendet."))
        XCTAssertEqual(try item(claim).reviewBadge, .unreviewed)
        XCTAssertEqual(markers(claim), ["[dienst:start:bauserver]", "[entwickelt-mit:claude]", "[ungeprueft]",
                                        "[dienst:fehler:bauserver]"])
        XCTAssertEqual(buildCalls().count, 1, "no rework without a verdict")
    }

    func testAReviewInAnotherFolderCountsNot() throws {
        stubEnvironment["KI_TEST_DATEI"] = "regen.txt"
        stubEnvironment["KI_TEST_PRUEF_ORDNER"] = "/irgendwo/anders"
        let claim = try claimed("Regenmesser")
        let result = try built(runner().buildAndReview(claim))
        XCTAssertEqual(result.review, .unreviewed("Nicht geprüft: ChatGPT (Codex) hat in einem anderen Ordner geprüft (/irgendwo/anders)."))
        XCTAssertEqual(try item(claim).reviewBadge, .unreviewed)
    }

    // MARK: AI and models in the dienst (RF-84)

    private func setDienstModel(_ model: String?, role: DriveRole, drive: DriveKind) throws {
        try pool.updateDienstPermission(project: "wetterstation") { XCTAssertTrue($0.setModel(model, role: role, drive: drive)) }
    }

    private var person: TaskPool { scratch.taskPool(machine: "buero-mac") }

    private func value(after option: String, in arguments: [String]) -> String? {
        arguments.firstIndex(of: option).flatMap { $0 + 1 < arguments.count ? arguments[$0 + 1] : nil }
    }

    func testTheDienstsModelsReachBothCallsAsArgumentsOfTheirOwn() throws {
        stubEnvironment["KI_TEST_DATEI"] = "regen.txt"
        stubEnvironment["KI_TEST_URTEILE"] = "OK passt"
        try setDienstModel("opus", role: .bauen, drive: .claude)
        try setDienstModel("gpt-x.1", role: .pruefen, drive: .codex)
        // the pool names other models: dienst.json comes first
        try person.setModel("sonnet", role: .bauen, drive: "claude", project: "wetterstation")
        let claim = try claimed("Regenmesser")
        XCTAssertEqual(claim.model, ModelName("opus"))
        XCTAssertEqual(claim.record.buildModel, "opus")
        let result = try built(runner().buildAndReview(claim))

        let build = try XCTUnwrap(buildCalls().first)
        XCTAssertEqual(Array(build.arguments.prefix(3)), ["--model", "opus", "-p"], "the model as an element of its own, before the prompt")
        let review = try XCTUnwrap(reviewCalls().first)
        XCTAssertEqual(review.program, "codex")
        XCTAssertEqual(Array(review.arguments.prefix(5)), ["exec", "-m", "gpt-x.1", "-s", "workspace-write"])

        let texts = notes(claim)
        XCTAssertTrue(texts.contains("[dienst:start:bauserver] Bau gestartet (Claude Code, Modell opus)"), "\(texts)")
        // the session note got the state the build started from once the base was known (RF-89)
        XCTAssertTrue(texts.contains("[entwickelt-mit:claude] Sitzung gestartet (Modell: opus · ab: \(result.baseCommit.prefix(12)))"),
                      "\(texts)")
        XCTAssertTrue(texts.contains("[pruefung:ok:codex] (Modell: gpt-x.1) passt"), "\(texts)")
        XCTAssertEqual(try item(claim).reviewBadge, .passed(reviewer: "codex", summary: "passt", model: "gpt-x.1"))
        let record = try XCTUnwrap(try pool.dienstRuns(project: "wetterstation").first)
        XCTAssertEqual(record.buildModel, "opus")
        XCTAssertEqual(record.reviewModel, "gpt-x.1")
        let journal = try XCTUnwrap(DienstRunJournal.load(folder: result.journal))
        XCTAssertEqual(journal.entry.bauModell, "opus")
        XCTAssertEqual(journal.entry.pruefModell, "gpt-x.1")
    }

    func testThePoolsModelsApplyWithoutOnesOfTheDienst() throws {
        stubEnvironment["KI_TEST_DATEI"] = "regen.txt"
        try person.setModel("sonnet", role: .bauen, drive: "claude", project: "wetterstation")
        try person.setModel("gpt-alle", role: .pruefen, drive: "codex", project: nil)
        let claim = try claimed("Regenmesser")
        _ = try built(runner().buildAndReview(claim))
        XCTAssertEqual(value(after: "--model", in: try XCTUnwrap(buildCalls().first).arguments), "sonnet")
        XCTAssertEqual(value(after: "-m", in: try XCTUnwrap(reviewCalls().first).arguments), "gpt-alle")
    }

    func testWithoutAnyModelNothingIsPassed() throws {
        stubEnvironment["KI_TEST_DATEI"] = "regen.txt"
        let claim = try claimed("Regenmesser")
        _ = try built(runner().buildAndReview(claim))
        XCTAssertFalse(try XCTUnwrap(buildCalls().first).arguments.contains("--model"))
        XCTAssertFalse(try XCTUnwrap(reviewCalls().first).arguments.contains("-m"))
        XCTAssertTrue(notes(claim).contains("[dienst:start:bauserver] Bau gestartet (Claude Code)"))
    }

    func testAModelTheServerDoesNotAllowStartsNothing() throws {
        configExtra += "\nMODELLE_ERLAUBT=\"sonnet\""
        stubEnvironment["KI_TEST_DATEI"] = "regen.txt"
        try setDienstModel("opus", role: .bauen, drive: .claude)
        XCTAssertNil(try claim("Regenmesser"), "no start")
        let id = try XCTUnwrap(lastItemID)
        let texts = pool.loadItem(id: id, project: "wetterstation")?.notes.map(\.text) ?? []
        XCTAssertEqual(texts.last, "[dienst:fehler:bauserver] Das Modell „opus“ ist auf diesem Dienst nicht erlaubt.")
        XCTAssertFalse(texts.contains { $0.hasPrefix("[dienst:start:") })
        XCTAssertEqual(try pool.dienstRuns(project: "wetterstation"), [])
        XCTAssertEqual(aiCalls().count, 0)
        XCTAssertEqual(DienstJournal(data: scratch.data).runsToday(now: Date()), 0, "a run that never began doesn't count")

        // allowed: it runs
        try setDienstModel("sonnet", role: .bauen, drive: .claude)
        let allowed = try claimed("Windmesser")
        XCTAssertEqual(allowed.model, ModelName("sonnet"))
    }

    func testABrokenModelNameStartsNothing() throws {
        try pool.updateDienstPermission(project: "wetterstation") { $0.buildDrive = "claude" }
        let file = scratch.pool.appendingPathComponent("projects/wetterstation/dienst.json")
        var raw = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        raw["modelle"] = ["bauen": ["claude": "opus --dangerously-skip-permissions"]]
        try JSONSerialization.data(withJSONObject: raw).write(to: file)
        XCTAssertNil(try claim("Regenmesser", drive: nil))
        let texts = pool.loadItem(id: try XCTUnwrap(lastItemID), project: "wetterstation")?.notes.map(\.text) ?? []
        XCTAssertEqual(texts.last, "[dienst:fehler:bauserver] Für Bauen ist ein ungültiger Modellname eingestellt.")
        XCTAssertEqual(aiCalls().count, 0)
    }

    func testAReviewModelTheServerDoesNotAllowGoesOnUnreviewed() throws {
        configExtra += "\nMODELLE_ERLAUBT=\"opus\""
        stubEnvironment["KI_TEST_DATEI"] = "regen.txt"
        try setDienstModel("gpt-x.1", role: .pruefen, drive: .codex)
        let claim = try claimed("Regenmesser")
        XCTAssertNil(claim.model, "building with the AI's own default is always allowed")
        let result = try built(runner().buildAndReview(claim))
        XCTAssertEqual(result.review, .unreviewed("Das Modell „gpt-x.1“ ist auf diesem Dienst nicht erlaubt."))
        XCTAssertEqual(reviewCalls().count, 0)
    }

    func testTheProjectsAIBuildsWhenTheDienstNamesNone() throws {
        stubEnvironment["KI_TEST_DATEI"] = "regen.txt"
        XCTAssertEqual(try person.setProjectDrive("codex", role: .bauen, project: "wetterstation", installed: [.claude, .codex, .agy]),
                       .claude, "the project's reviewer switches with it")
        try person.setModel("gpt-bau", role: .bauen, drive: "codex", project: "wetterstation")
        try person.setModel("opus", role: .bauen, drive: "claude", project: "wetterstation")
        let claim = try claimed("Regenmesser", drive: nil)
        XCTAssertEqual(claim.drive, .codex)
        XCTAssertEqual(claim.model, ModelName("gpt-bau"), "the model follows the AI")
        let result = try built(runner().buildAndReview(claim))
        XCTAssertEqual(Array(try XCTUnwrap(buildCalls().first).arguments.prefix(3)), ["exec", "-m", "gpt-bau"])
        XCTAssertEqual(result.review, .passed(reviewer: .claude, summary: "alles gut"))
        XCTAssertEqual(value(after: "--model", in: try XCTUnwrap(reviewCalls().first).arguments), nil,
                       "claude reviews with its model for reviewing – none is set")
    }

    func testAProjectReviewerOfTheVendorOfTheDienstsBuilderGivesWay() throws {
        stubEnvironment["KI_TEST_DATEI"] = "regen.txt"
        // in the pool the project builds with claude and reviews with codex; the dienst builds with codex
        try person.setProjectDrive("codex", role: .pruefen, project: "wetterstation", installed: [.claude, .codex, .agy])
        let claim = try claimed("Regenmesser", drive: "codex")
        let result = try built(runner().buildAndReview(claim))
        guard case .passed(let reviewer, _) = result.review else { return XCTFail("\(result.review)") }
        XCTAssertNotEqual(reviewer, .codex)
        XCTAssertFalse(reviewCalls().contains { $0.program == "codex" })
    }

    func testAnInvalidProjectAIWithoutAnEntryOfTheDienstStartsNothing() throws {
        let file = scratch.pool.appendingPathComponent("organize.json")
        var raw = (try? JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any]) ?? [:]
        raw["kiJeProjekt"] = ["wetterstation": ["bauen": "neue-ki"]]
        try JSONSerialization.data(withJSONObject: raw).write(to: file)
        XCTAssertNil(try claim("Regenmesser", drive: nil))
        let texts = pool.loadItem(id: try XCTUnwrap(lastItemID), project: "wetterstation")?.notes.map(\.text) ?? []
        XCTAssertEqual(texts.last, "[dienst:fehler:bauserver] Für Bauen ist in wetterstation eine KI eingetragen, die hier nicht geht.")
    }

    func testCopilotAsTheProjectsBuilderGetsTheSentenceOfTheDienst() throws {
        try person.setProjectDrive("copilot", role: .bauen, project: "wetterstation", installed: [.claude, .codex, .agy])
        XCTAssertNil(try claim("Regenmesser", drive: nil))
        let texts = pool.loadItem(id: try XCTUnwrap(lastItemID), project: "wetterstation")?.notes.map(\.text) ?? []
        XCTAssertEqual(texts.last, "[dienst:fehler:bauserver] GitHub Copilot kann der Dienst nicht einsetzen – der Hersteller "
            + "des Modells ist nicht erkennbar.")
    }

    func testAReworkSessionCarriesTheModel() throws {
        stubEnvironment["KI_TEST_DATEI"] = "regen.txt"
        stubEnvironment["KI_TEST_URTEILE"] = "ZURUECK Tests fehlen|OK"
        try setDienstModel("opus", role: .bauen, drive: .claude)
        let claim = try claimed("Regenmesser")
        let result = try built(runner().buildAndReview(claim))
        let sessions = try item(claim).notes.filter { if case .sessionStarted = $0.kind { true } else { false } }
        XCTAssertEqual(sessions.map(\.model), ["opus", "opus"])
        // the first session starts from the base, the rework from the first build's commit (RF-89)
        XCTAssertEqual(sessions.first?.startCommit, String(result.baseCommit.prefix(12)))
        let reworkStart = try XCTUnwrap(sessions.last?.startCommit)
        XCTAssertNotEqual(reworkStart, sessions.first?.startCommit)
        XCTAssertFalse(result.baseCommit.hasPrefix(reworkStart))
        XCTAssertEqual(try item(claim).firstStartCommit, String(result.baseCommit.prefix(12)))
        XCTAssertEqual(buildCalls().map { value(after: "--model", in: $0.arguments) }, ["opus", "opus"])
    }

    func testReviewArguments() {
        XCTAssertEqual(DienstRun.reviewArguments(drive: .claude, prompt: "Prüfe", model: ModelName("opus")),
                       ["--model", "opus", "--setting-sources", "user", "--strict-mcp-config", "-p", "Prüfe",
                        "--allowedTools", "Bash"])
        XCTAssertEqual(DienstRun.reviewArguments(drive: .codex, prompt: "Prüfe", model: nil),
                       ["exec", "-s", "workspace-write", "Prüfe"])
        XCTAssertEqual(DienstRun.reviewArguments(drive: .agy, prompt: "Prüfe", model: nil), ["-p", "Prüfe"])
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

    // MARK: Uploading and closing (RF-58c)

    /// The project's address becomes a GitHub repository; git reaches the local bare repository in its place.
    private func useGitHubAddress() throws {
        let person = scratch.taskPool(machine: "buero-mac")
        let projects = try person.readProjects().map { entry -> ProjectEntry in
            var entry = entry
            if entry.name == "wetterstation" { entry.remote = "https://github.com/beispiel/wetterstation.git" }
            return entry
        }
        try person.saveProjects(projects)
        stubEnvironment["GIT_CONFIG_COUNT"] = "1"
        stubEnvironment["GIT_CONFIG_KEY_0"] = "url.\(remote.path).insteadOf"
        stubEnvironment["GIT_CONFIG_VALUE_0"] = "https://github.com/beispiel/wetterstation.git"
    }

    private func gitHubCalls() -> [[String]] {
        aiCalls().filter { $0.program == "gh" }.map(\.arguments)
    }

    private func proposalCalls() -> [[String]] {
        gitHubCalls().filter { $0.first == "pr" }
    }

    private func serverBranch(_ branch: String) -> String {
        String(git(["ls-remote", remote.path, "refs/heads/\(branch)"], in: scratch.root).prefix(40))
    }

    func testAFullRunUploadsTheBranchOpensAProposalAndCloses() throws {
        try useGitHubAddress()
        stubEnvironment["KI_TEST_DATEI"] = "regen.txt"
        stubEnvironment["KI_TEST_URTEILE"] = "OK Tests grün"
        let claim = try claimed("Regenmesser")
        _ = try pool.update(id: claim.item.id, project: "wetterstation") { item in
            item.details = "Der Regenmesser soll jede Stunde melden."
            item.criteria = [Criterion(text: "Meldet stündlich")]
        }
        let result = try built(runner().run(claim))

        let address = "https://github.com/beispiel/wetterstation/pull/7"
        XCTAssertTrue(result.uploaded)
        XCTAssertEqual(result.proposal, address)
        XCTAssertEqual(serverBranch(result.branch), result.head, "the branch is on the server")
        XCTAssertEqual(git(["ls-remote", "--heads", remote.path], in: scratch.root).components(separatedBy: "\n").count, 2,
                       "main and the dienst's branch – nothing else")

        let call = try XCTUnwrap(proposalCalls().first)
        XCTAssertEqual(call, ["pr", "create", "--repo=beispiel/wetterstation", "--head=\(result.branch)", "--base=main",
                              "--title=\(claim.item.tag): Regenmesser", "--body-file=-"])
        let body = try String(contentsOf: URL(fileURLWithPath: aiLog.path + ".pr-rumpf"), encoding: .utf8)
        for part in ["Der Regenmesser soll jede Stunde melden.", "- Meldet stündlich", "**Prüfung** (ChatGPT (Codex)): bestanden",
                     "Tests grün", "Gebaut vom Relaybox-Dienst „bauserver“ mit Claude Code (\(claim.item.tag)). Übernehmen entscheidet ein Mensch."] {
            XCTAssertTrue(body.contains(part), "\(part) in \(body)")
        }

        XCTAssertEqual(markers(claim), ["[dienst:start:bauserver]", "[entwickelt-mit:claude]", "[pruefung:ok:codex]",
                                        "[doku:ok:claude]", "[dienst:fertig:bauserver]"])
        XCTAssertEqual(notes(claim).last, DienstMarker.finished(dienst: "bauserver", branch: result.branch, proposal: address))
        let current = try item(claim)
        XCTAssertEqual(DienstState.of(current).phase, .fertig("bauserver", adresse: address))
        XCTAssertEqual(current.stage, .build, "„Fertig“ sets a person – the dienst never takes anything over")
        XCTAssertEqual(try pool.dienstRuns(project: "wetterstation"), [], "the run file is gone")
        XCTAssertEqual(git(["rev-parse", "HEAD"], in: work), result.baseCommit, "the working copy is back on the base")
        XCTAssertEqual(git(["status", "--porcelain"], in: work), "")

        let journal = try XCTUnwrap(DienstRunJournal.load(folder: result.journal))
        XCTAssertEqual(journal.entry.ergebnis, "fertig")
        XCTAssertEqual(journal.entry.hochgeladen, result.branch)
        XCTAssertEqual(journal.entry.vorschlag, address)
        XCTAssertEqual(journal.entry.pruefSatz, "Tests grün")
        XCTAssertEqual(journal.entry.schritte.map(\.phase), ["vorbereiten", "bauen", "pruefen", "dokumentieren", "hochladen"])
        XCTAssertNil(journal.entry.laufDateiOffen)
        XCTAssertTrue(journal.entry.notizen.allSatisfy(\.geschrieben))
    }

    func testRejectedOrUnreviewedUploadsOnlyTheBranch() throws {
        try useGitHubAddress()
        configExtra += "\nNACHBESSERN=\"0\""
        stubEnvironment["KI_TEST_DATEI"] = "regen.txt"
        stubEnvironment["KI_TEST_URTEILE"] = "ZURUECK Tests fehlen"
        let rejected = try claimed("Regenmesser")
        let first = try built(runner().run(rejected))
        XCTAssertEqual(first.review, .rejected(reviewer: .codex, summary: "Tests fehlen"))
        XCTAssertTrue(first.uploaded)
        XCTAssertNil(first.proposal)
        XCTAssertEqual(serverBranch(first.branch), first.head)
        XCTAssertEqual(notes(rejected).last, DienstMarker.finished(dienst: "bauserver", branch: first.branch, proposal: nil))

        stubEnvironment["KI_TEST_ABGEMELDET"] = "codex,agy"
        stubEnvironment["KI_TEST_DATEI"] = "wind.txt"
        let unreviewed = try claimed("Windmesser")
        let second = try built(runner().run(unreviewed))
        XCTAssertEqual(second.review, .unreviewed("Keine Prüf-KI eines anderen Herstellers einsatzbereit."))
        XCTAssertTrue(second.uploaded)
        XCTAssertNil(second.proposal)
        XCTAssertEqual(serverBranch(second.branch), second.head)
        XCTAssertEqual(markers(unreviewed), ["[dienst:start:bauserver]", "[entwickelt-mit:claude]", "[ungeprueft]",
                                             "[dienst:fehler:bauserver]", "[dienst:fertig:bauserver]"])
        XCTAssertEqual(proposalCalls().count, 0, "no proposal without a passed review")
    }

    func testOnlyTheBranchWhenTheProjectAsksForItOrTheRepositoryIsNotOnGitHub() throws {
        stubEnvironment["KI_TEST_DATEI"] = "regen.txt"
        let local = try claimed("Regenmesser")
        let first = try built(runner().run(local))
        XCTAssertNil(first.proposal, "a local repository is no GitHub repository")
        XCTAssertEqual(failureNotes(local), [], "without a word")

        try useGitHubAddress()
        try pool.updateDienstPermission(project: "wetterstation") { $0.target = .zweig }
        stubEnvironment["KI_TEST_DATEI"] = "wind.txt"
        let branchOnly = try claimed("Windmesser")
        let second = try built(runner().run(branchOnly))
        XCTAssertNil(second.proposal)
        XCTAssertEqual(serverBranch(second.branch), second.head)
        XCTAssertEqual(failureNotes(branchOnly), [])
        XCTAssertEqual(proposalCalls().count, 0)
    }

    func testWithoutGitHubSignInOnlyTheBranchAndTheItemSaysWhy() throws {
        try useGitHubAddress()
        stubEnvironment["KI_TEST_DATEI"] = "regen.txt"
        stubEnvironment["GH_TEST_ABGEMELDET"] = "ja"
        let claim = try claimed("Regenmesser")
        let result = try built(runner().run(claim))
        XCTAssertNil(result.proposal)
        XCTAssertEqual(serverBranch(result.branch), result.head)
        XCTAssertEqual(failureNotes(claim), ["[dienst:fehler:bauserver] Auf „bauserver“ ist niemand bei GitHub angemeldet "
            + "(rb-dienst anmelden gh) – der Vorschlag zum Übernehmen ließ sich nicht anlegen. Hochgeladen ist nur der Zweig."])
        XCTAssertEqual(DienstState.of(try item(claim)).phase, .fertig("bauserver", adresse: nil), "the closing note comes last")
        XCTAssertEqual(proposalCalls().count, 0)
    }

    func testARefusedProposalLeavesTheUploadedBranch() throws {
        try useGitHubAddress()
        stubEnvironment["KI_TEST_DATEI"] = "regen.txt"
        stubEnvironment["GH_TEST_PR_FEHLER"] = "pull request create failed: GraphQL: Resource not accessible by integration"
        let claim = try claimed("Regenmesser")
        let result = try built(runner().run(claim))
        XCTAssertNil(result.proposal)
        XCTAssertEqual(failureNotes(claim), ["[dienst:fehler:bauserver] GitHub hat den Vorschlag zum Übernehmen nicht angelegt. "
            + "Hochgeladen ist nur der Zweig."])
        XCTAssertEqual(markers(claim).last, "[dienst:fertig:bauserver]")
    }

    func testARefusedPushEndsWithTheReasonAndKeepsTheBranchLocal() throws {
        stubEnvironment["KI_TEST_DATEI"] = "regen.txt"
        let hook = remote.appendingPathComponent("hooks/update")
        try Data("#!/bin/sh\ncase \"$1\" in refs/heads/relaybox/*) echo \"Zweige des Dienstes sind gesperrt\" >&2; exit 1 ;; esac\nexit 0\n".utf8)
            .write(to: hook)
        try PrivateFiles.setRights(0o755, of: hook)
        let claim = try claimed("Regenmesser")
        guard case .failed(let sentence) = runner().run(claim) else { return XCTFail("expected a failure") }
        let branch = "relaybox/dienst/\(claim.item.tag)"
        XCTAssertTrue(sentence.hasPrefix("Der Zweig \(branch) ließ sich nicht hochladen ("), sentence)
        XCTAssertTrue(sentence.hasSuffix("). Er liegt nur im Arbeitsordner auf „bauserver“."), sentence)
        XCTAssertEqual(failureNotes(claim), ["[dienst:fehler:bauserver] \(sentence)"])
        XCTAssertEqual(serverBranch(branch), "")
        XCTAssertFalse(git(["rev-parse", "--verify", "--quiet", "refs/heads/\(branch)"], in: work).isEmpty, "the branch stays here")
        XCTAssertEqual(try pool.dienstRuns(project: "wetterstation"), [])
        XCTAssertEqual(proposalCalls().count, 0)
    }

    func testNeverUploadsOutsideTheDienstsBranches() throws {
        XCTAssertTrue(DienstRun.mayUpload("relaybox/dienst/V-12", base: "main"))
        XCTAssertTrue(DienstRun.mayUpload("relaybox/dienst/V-12-2", base: "main"))
        for branch in ["main", "relaybox/dienst/", "relaybox/dienst/rettung-20261216-201502", "relaybox/backlog",
                       "feature/relaybox/dienst/V-1", "relaybox/dienst/../main", "relaybox/dienst/V 1", "relaybox/dienst/V:1",
                       "relaybox/dienst/V-1.lock", "relaybox/dienst/V-1@{0}"] {
            XCTAssertFalse(DienstRun.mayUpload(branch, base: "main"), branch)
        }
        XCTAssertFalse(DienstRun.mayUpload("relaybox/dienst/x", base: "relaybox/dienst/x"), "never the base")

        stubEnvironment["KI_TEST_DATEI"] = "regen.txt"
        let claim = try claimed("Regenmesser")
        var result = try built(runner().buildAndReview(claim))
        let mainBefore = serverBranch("main")
        result.branch = "main"
        guard case .failed(let sentence) = runner().upload(result, claim: claim) else { return XCTFail("expected a failure") }
        XCTAssertEqual(sentence, "Der Zweig main liegt nicht unter relaybox/dienst/ – der Dienst lädt ihn nicht hoch.")
        XCTAssertEqual(serverBranch("main"), mainBefore, "the default branch is untouched")
        XCTAssertEqual(git(["ls-remote", "--heads", remote.path], in: scratch.root).components(separatedBy: "\n").count, 1)
    }

    func testAMovedPoolKeepsTheResultInTheJournalAndItIsCaughtUpLater() throws {
        stubEnvironment["KI_TEST_DATEI"] = "regen.txt"
        let claim = try claimed("Regenmesser")
        let poolPath = scratch.pool.path
        // right after the build the pool moves away: nothing more can be written into it
        let moving: DienstRun.AIRun = { executable, arguments, cwd, environment, log, timeout in
            let result = DienstRun.loggedAIRun(executable, arguments, cwd, environment, log, timeout)
            if log.lastPathComponent == "bauen.log" {
                try? PoolMigration.writeMovedMarker(PoolMigration.MovedMarker(machine: "buero-mac", folder: "/anderswo"), in: poolPath)
            }
            return result
        }
        let result = try built(runner(aiRun: moving).run(claim))
        XCTAssertTrue(result.uploaded)
        XCTAssertEqual(serverBranch(result.branch), result.head, "uploading needs no pool")
        XCTAssertEqual(markers(claim), ["[dienst:start:bauserver]", "[entwickelt-mit:claude]"], "nothing reached the item")
        XCTAssertEqual(try pool.dienstRuns(project: "wetterstation").map(\.itemID), [claim.item.id])
        let journal = try XCTUnwrap(DienstRunJournal.load(folder: result.journal))
        XCTAssertEqual(journal.entry.notizen.filter { !$0.geschrieben }.map(\.text),
                       ["[pruefung:ok:codex] alles gut",
                        DocMarker.written(drive: .claude, model: nil, path: "docs/vorhaben/\(claim.item.tag)-regenmesser.md"),
                        DienstMarker.finished(dienst: "bauserver", branch: result.branch, proposal: nil)])
        XCTAssertEqual(journal.entry.laufDateiOffen, true)

        // still moved: nothing is caught up
        XCTAssertEqual(runner().catchUp(), 0)
        try PoolMigration.clearMovedMarker(in: poolPath)
        XCTAssertEqual(runner().catchUp(), 3)
        XCTAssertEqual(markers(claim), ["[dienst:start:bauserver]", "[entwickelt-mit:claude]", "[pruefung:ok:codex]",
                                        "[doku:ok:claude]", "[dienst:fertig:bauserver]"])
        let fertig = try XCTUnwrap(try item(claim).notes.last)
        XCTAssertEqual(fertig.date, journal.entry.notizen.last?.am, "with the time it happened")
        XCTAssertEqual(try pool.dienstRuns(project: "wetterstation"), [])
        XCTAssertNil(DienstRunJournal.load(folder: result.journal)?.entry.laufDateiOffen)
        XCTAssertEqual(runner().catchUp(), 0, "nothing twice")
    }

    func testSecretsAreBlackenedInNotesAndInTheProposal() throws {
        try useGitHubAddress()
        dienstEnvironment["GH_TOKEN"] = "gho-geheim-0815-abc"
        stubEnvironment["KI_TEST_DATEI"] = "regen.txt"
        stubEnvironment["KI_TEST_URTEILE"] = "OK gut, aber sk-ant-api03-abcdefghijklmnop und gho-geheim-0815-abc und zugang0123456789 liegen offen"
        let claim = try claimed("Regenmesser")
        let result = try built(runner(accessCode: "zugang0123456789").run(claim))
        let verdict = try XCTUnwrap(notes(claim).first { $0.hasPrefix("[pruefung:ok:codex]") })
        XCTAssertEqual(verdict, "[pruefung:ok:codex] gut, aber [geschwärzt] und [geschwärzt] und [geschwärzt] liegen offen")
        let body = try String(contentsOf: URL(fileURLWithPath: aiLog.path + ".pr-rumpf"), encoding: .utf8)
        XCTAssertTrue(body.contains("gut, aber [geschwärzt] und [geschwärzt] und [geschwärzt] liegen offen"), body)
        for secret in ["sk-ant-api03", "gho-geheim", "zugang0123456789"] {
            XCTAssertFalse(body.contains(secret), secret)
            XCTAssertFalse(notes(claim).joined().contains(secret), secret)
            XCTAssertFalse(try String(contentsOf: result.journal.appendingPathComponent("lauf.json"), encoding: .utf8).contains(secret), secret)
        }
    }

    func testTheDaemonBuildsAReleasedItemToTheEnd() throws {
        stubEnvironment["KI_TEST_DATEI"] = "regen.txt"
        try scratch.writeConfig(scratch.basicConfig(extra: configExtra))
        let person = scratch.taskPool(machine: "buero-mac")
        let item = try person.createItem(project: "wetterstation", title: "Regenmesser", stage: .ideas)
        let release = ItemNote(date: Date().addingTimeInterval(-60), machine: "buero-mac", text: DienstMarker.release(dienst: "bauserver"))
        _ = try person.update(id: item.id, project: "wetterstation") { $0.notes.append(release) }
        try pool.updateDienstPermission(project: "wetterstation") { $0.buildDrive = "claude" }

        let config = try XCTUnwrap(DienstConfig.load(from: scratch.configURL, environment: [:]))
        guard case .success(let daemon) = DienstDaemon.prepare(configURL: scratch.configURL, config: config, programs: programs,
                                                                stateDir: scratch.state, now: Date(),
                                                                environment: dienstEnvironment) else {
            return XCTFail("the dienst doesn't start")
        }
        defer { daemon.stop() }
        var lines: [String] = []
        let runner = daemon.runner(clock: Date.init)
        XCTAssertTrue(daemon.work(queue: daemon.queue(clock: Date.init, sleep: { _ in }), runner: runner, now: Date.init,
                                  log: { lines.append($0) }))
        XCTAssertEqual(lines.first, "\(item.tag) (wetterstation): Bau beginnt mit Claude Code.")
        XCTAssertEqual(lines.last, "\(item.tag) (wetterstation): Zweig relaybox/dienst/\(item.tag) hochgeladen.")
        let notes = pool.loadItem(id: item.id, project: "wetterstation")?.notes.map(\.text) ?? []
        XCTAssertEqual(notes.last, DienstMarker.finished(dienst: "bauserver", branch: "relaybox/dienst/\(item.tag)", proposal: nil))
        let status = try XCTUnwrap(try pool.dienstStatuses().first { $0.name == "bauserver" })
        XCTAssertNil(status.running, "the run has ended")
        XCTAssertNil(status.lastError)
        XCTAssertEqual(status.runsToday, 1)
        XCTAssertFalse(daemon.work(queue: daemon.queue(clock: Date.init, sleep: { _ in }), runner: runner, now: Date.init,
                                   log: { lines.append($0) }), "nothing left to build")
    }
}

// MARK: Stopping, time limits, restarts (RF-59)

extension DienstRunTests {
    private var branchPrefix: String { "relaybox/dienst/" }

    /// The commit under `ref` in the bare repository (empty: none).
    private func serverRef(_ ref: String) -> String {
        String(git(["ls-remote", remote.path, ref], in: scratch.root).prefix(40))
    }

    /// The content of `file` in `ref` of the bare repository.
    private func serverFile(_ ref: String, _ file: String) -> String {
        git(["--git-dir", remote.path, "show", "\(ref):\(file)"], in: scratch.root)
    }

    private func runRecord(_ claim: DienstQueue.Claim) throws -> DienstRunRecord? {
        try pool.dienstRuns(project: "wetterstation").first { $0.itemID == claim.item.id }
    }

    /// Waits (at most 30 s) until the sleeping stub has started its build.
    private func waitForTheSleepingBuild() -> Bool {
        let marker = aiLog.path + ".schlaeft"
        let end = Date().addingTimeInterval(30)
        while Date() < end {
            if FileManager.default.fileExists(atPath: marker) { return true }
            Thread.sleep(forTimeInterval: 0.1)
        }
        return false
    }

    /// In the background: once the stub sleeps, `action` runs.
    private func whenTheBuildSleeps(_ action: @escaping @Sendable () -> Void) -> XCTestExpectation {
        let done = expectation(description: "Aktion während des Baus")
        let marker = aiLog.path + ".schlaeft"
        DispatchQueue.global().async {
            let end = Date().addingTimeInterval(30)
            while Date() < end, !FileManager.default.fileExists(atPath: marker) { Thread.sleep(forTimeInterval: 0.1) }
            action()
            done.fulfill()
        }
        return done
    }

    private static func writeStopNote(_ itemID: String, poolPath: String, state: URL) {
        let person = TaskPool(poolPath: poolPath, machineName: "buero-mac", stateDir: state)
        let note = ItemNote(date: Date(), machine: "buero-mac", text: DienstMarker.stop(dienst: "bauserver"))
        _ = try? person.update(id: itemID, project: "wetterstation") { $0.notes.append(note) }
    }

    func testABuildOverTheTimeLimitEndsWithTheIntermediateStateKept() throws {
        stubEnvironment["KI_TEST_DATEI"] = "regen.txt"
        stubEnvironment["KI_TEST_SCHLAF"] = "20"
        let claim = try claimed("Regenmesser")
        // the time limit of the configuration (60 minutes) is named; the stub is ended after one second
        let short: DienstRun.AIRun = { executable, arguments, cwd, environment, log, timeout in
            DienstRun.loggedAIRun(executable, arguments, cwd, environment, log, log.lastPathComponent == "bauen.log" ? 1 : timeout)
        }
        let started = Date()
        guard case .failed(let sentence) = runner(aiRun: short).run(claim) else { return XCTFail("the run must fail") }
        XCTAssertLessThan(Date().timeIntervalSince(started), 15)
        XCTAssertEqual(sentence, "Das Bauen hat länger als 60 Minuten gedauert und wurde beendet. Der Zwischenstand ist gesichert.")
        XCTAssertEqual(notes(claim).last, DienstMarker.failed(dienst: "bauserver", sentence: sentence))
        let ref = GitSync.parkRef(machine: "bauserver", branch: branchPrefix + claim.item.tag)
        XCTAssertFalse(serverRef(ref).isEmpty, "parked on the server")
        XCTAssertEqual(serverFile(ref, "regen.txt"), "von claude, Bau 1")
        XCTAssertNil(try runRecord(claim), "the run file is gone")
    }

    func testAStopNoteEndsTheBuildAndSaysWhereTheIntermediateStateLies() throws {
        stubEnvironment["KI_TEST_DATEI"] = "regen.txt"
        stubEnvironment["KI_TEST_SCHLAF"] = "30"
        let claim = try claimed("Regenmesser")
        let itemID = claim.item.id
        let poolPath = scratch.pool.path, state = scratch.state
        let stop = whenTheBuildSleeps { Self.writeStopNote(itemID, poolPath: poolPath, state: state) }
        let started = Date()
        let outcome = runner(watchInterval: 0.2).run(claim)
        wait(for: [stop], timeout: 5)
        XCTAssertLessThan(Date().timeIntervalSince(started), 20, "the sleeping stub was ended")
        guard case .failed = outcome else { return XCTFail("expected the end of the run, got \(outcome)") }

        let ref = GitSync.parkRef(machine: "bauserver", branch: branchPrefix + claim.item.tag)
        XCTAssertEqual(serverFile(ref, "regen.txt"), "von claude, Bau 1", "the intermediate state is on the server")
        XCTAssertEqual(notes(claim).last, DienstMarker.text(.abgebrochen, dienst: "bauserver",
                                                            "Bauen abgebrochen. Der Zwischenstand ist gesichert (auf dem Server unter \(ref))."))
        XCTAssertEqual(DienstState.of(try item(claim)).phase, .abgebrochen("bauserver"))
        XCTAssertNil(try runRecord(claim))
        XCTAssertTrue(reviewCalls().isEmpty, "nothing reviewed")
        XCTAssertTrue(serverBranch(branchPrefix + claim.item.tag).isEmpty, "nothing uploaded")
    }

    func testAStopWhenTheServerRefusesTheParkRefKeepsALocalRescueBranch() throws {
        // the server takes no refs of its own (as TFS/Azure DevOps may)
        let hook = remote.appendingPathComponent("hooks/pre-receive")
        try Data("#!/bin/sh\nwhile read old new ref; do case \"$ref\" in refs/relaybox/*) exit 1 ;; esac; done\nexit 0\n".utf8).write(to: hook)
        try PrivateFiles.setRights(0o755, of: hook)
        stubEnvironment["KI_TEST_DATEI"] = "regen.txt"
        stubEnvironment["KI_TEST_SCHLAF"] = "30"
        let claim = try claimed("Regenmesser")
        let itemID = claim.item.id
        let poolPath = scratch.pool.path, state = scratch.state
        let stop = whenTheBuildSleeps { Self.writeStopNote(itemID, poolPath: poolPath, state: state) }
        _ = runner(watchInterval: 0.2).run(claim)
        wait(for: [stop], timeout: 5)

        let last = try XCTUnwrap(notes(claim).last)
        let head = "[dienst:abgebrochen:bauserver] Bauen abgebrochen. Der Zwischenstand ist gesichert (nur auf „bauserver“ im lokalen Zweig "
        XCTAssertTrue(last.hasPrefix(head + DienstRun.rescuePrefix), last)
        let rescue = String(last.dropFirst(head.count).dropLast(2))
        XCTAssertEqual(git(["show", "\(rescue):regen.txt"], in: work), "von claude, Bau 1")
        XCTAssertNil(try runRecord(claim))
    }

    func testTerminatingTheDienstLeavesTheRunWaitingAndTheNextStartBuildsItAgain() throws {
        stubEnvironment["KI_TEST_DATEI"] = "regen.txt"
        stubEnvironment["KI_TEST_SCHLAF"] = "30"
        let claim = try claimed("Regenmesser")
        let run = runner()
        let stop = whenTheBuildSleeps { run.requestStop(.terminating) }
        let outcome = run.run(claim)
        wait(for: [stop], timeout: 5)
        guard case .interrupted = outcome else { return XCTFail("expected an interruption, got \(outcome)") }

        let ref = GitSync.parkRef(machine: "bauserver", branch: branchPrefix + claim.item.tag)
        XCTAssertEqual(serverFile(ref, "regen.txt"), "von claude, Bau 1", "parked")
        let record = try XCTUnwrap(try runRecord(claim))
        XCTAssertEqual(record.phase, .wartet)
        XCTAssertEqual(record.attempt, 2)
        XCTAssertEqual(markers(claim), ["[dienst:start:bauserver]", "[entwickelt-mit:claude]"], "the item learns nothing")
        let journalFolder = try XCTUnwrap(DienstRunJournal.folder(data: scratch.data, project: "wetterstation", run: record.run ?? ""))
        XCTAssertEqual(DienstRunJournal.load(folder: journalFolder)?.entry.ergebnis, "unterbrochen")

        // the next start: the run is taken up and built from the beginning (the stub no longer sleeps)
        stubEnvironment["KI_TEST_SCHLAF"] = nil
        let again = runner()
        XCTAssertEqual(again.staleRuns(projects: ["wetterstation"]).map(\.record.itemID), [claim.item.id])
        let result = try built(XCTUnwrap(again.resume(project: "wetterstation", record: record)))
        XCTAssertTrue(result.uploaded)
        XCTAssertEqual(notes(claim).last, DienstMarker.finished(dienst: "bauserver", branch: result.branch, proposal: nil))
        XCTAssertNil(try runRecord(claim))
        let journal = try XCTUnwrap(DienstRunJournal.load(folder: journalFolder))
        XCTAssertEqual(journal.entry.versuch, 2)
        XCTAssertEqual(journal.entry.ergebnis, "fertig")
    }

    /// The watcher reads the item every 30 seconds, but renews the sign of life (run file, `status.json`) only every
    /// 5 minutes – a synced pool stays quiet during a long build (Stapel-D-Nachprüfung).
    func testTheSignOfLifeIsRenewedEveryFiveMinutesOnly() throws {
        let claim = try claimed("Regenmesser")
        let clock = LineBox()
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let told = LineBox()
        let run = DienstRun(name: "bauserver", config: config, pool: pool, data: scratch.data, programs: programs,
                            clock: { start.addingTimeInterval(TimeInterval(clock.all.count * 30)) },
                            isShared: { _ in false }, carry: { _ in }, environment: dienstEnvironment,
                            phaseChanged: { told.add($0?.phase ?? "-") })
        run.beginRun(claim)
        run.watch(claim)
        XCTAssertEqual(told.all, ["wartet"], "the first look tells the daemon")
        XCTAssertEqual(try runRecord(claim)?.heartbeat, start)
        for _ in 1...9 {
            clock.add("30 s")
            run.watch(claim)
        }
        XCTAssertEqual(told.all, ["wartet"], "4½ minutes: nothing written")
        XCTAssertEqual(try runRecord(claim)?.heartbeat, start)
        clock.add("30 s")
        run.watch(claim)
        XCTAssertEqual(told.all, ["wartet", "wartet"], "after 5 minutes the sign of life")
        XCTAssertEqual(try runRecord(claim)?.heartbeat, start.addingTimeInterval(300))
        // a change of phase is told at once – and the next sign of life is due 5 minutes after it
        var record = try XCTUnwrap(try runRecord(claim))
        record.phaseValue = DienstRunRecord.Phase.bauen.rawValue
        clock.add("30 s")
        run.writeRecord(record, project: "wetterstation")
        XCTAssertEqual(told.all, ["wartet", "wartet", "bauen"])
        clock.add("30 s")
        run.watch(claim)
        XCTAssertEqual(told.all.count, 3)
    }

    /// SIGTERM between the claim and the beginning of the work: nothing is cloned, the run waits for the next start
    /// without using up an attempt (Stapel-D-Nachprüfung).
    func testTheEndOfTheDienstBeforeTheWorkBeginsUsesUpNoAttempt() throws {
        let claim = try claimed("Regenmesser")
        let run = runner()
        run.requestStop(.terminating)
        guard case .interrupted = run.run(claim) else { return XCTFail("expected an interruption") }
        XCTAssertFalse(FileManager.default.fileExists(atPath: work.path), "nothing cloned")
        XCTAssertTrue(buildCalls().isEmpty, "no AI started")
        let record = try XCTUnwrap(try runRecord(claim))
        XCTAssertEqual(record.phase, .wartet)
        XCTAssertEqual(record.attempt, 1)
        XCTAssertEqual(markers(claim), ["[dienst:start:bauserver]", "[entwickelt-mit:claude]"])
    }

    /// The run kept an old state in a local branch and builds on: the item reads „baut“, a stop is allowed, and after
    /// SIGTERM the next start takes the run up again (Stapel-D-Nachprüfung).
    func testALocalRescueKeepsTheItemBuildingStoppableAndResumable() throws {
        try dirtyWorkingCopy()
        let hook = remote.appendingPathComponent("hooks/update")
        try Data("#!/bin/sh\ncase \"$1\" in refs/relaybox/*) echo \"eigene Refs nicht erlaubt\" >&2; exit 1 ;; esac\nexit 0\n".utf8)
            .write(to: hook)
        try PrivateFiles.setRights(0o755, of: hook)
        try? FileManager.default.removeItem(atPath: aiLog.path + ".bauten") // the stub sleeps in its first build only
        stubEnvironment["KI_TEST_DATEI"] = "regen.txt"
        stubEnvironment["KI_TEST_SCHLAF"] = "30"
        let claim = try claimed("Regenmesser")
        let run = runner()
        let poolPath = scratch.pool.path, state = scratch.state, itemID = claim.item.id
        let seen = LineBox()
        let stop = whenTheBuildSleeps {
            let person = TaskPool(poolPath: poolPath, machineName: "buero-mac", stateDir: state)
            if let item = person.loadItem(id: itemID, project: "wetterstation") {
                seen.add(DienstState.of(item).phase == .baut("bauserver") ? "baut" : "\(DienstState.of(item).phase)")
                seen.add(DienstActions.problem(.stop, item: item) ?? "abbrechen geht")
            }
            run.requestStop(.terminating)
        }
        let outcome = run.run(claim)
        wait(for: [stop], timeout: 5)
        guard case .interrupted = outcome else { return XCTFail("expected an interruption, got \(outcome)") }
        XCTAssertEqual(seen.all, ["baut", "abbrechen geht"], "the rescue note doesn't end the build; stopping is allowed")
        XCTAssertTrue(failureNotes(claim).first?.contains("lokalen Zweig relaybox/dienst/rettung-") == true, "\(failureNotes(claim))")

        let record = try XCTUnwrap(try runRecord(claim))
        XCTAssertEqual(record.phase, .wartet)
        stubEnvironment["KI_TEST_SCHLAF"] = nil
        let result = try built(XCTUnwrap(runner().resume(project: "wetterstation", record: record)))
        XCTAssertTrue(result.uploaded, "built again after the restart")
        XCTAssertEqual(notes(claim).last, DienstMarker.finished(dienst: "bauserver", branch: result.branch, proposal: nil))
        XCTAssertNil(try runRecord(claim))
    }

    /// A crash in `bauen` or `pruefen`: the intermediate state is parked, the run begins once more; after the second
    /// interruption it ends with a failure and isn't repeated.
    func testAfterACrashWhileBuildingOrReviewingTheRunBeginsOnceMore() throws {
        for phase in [DienstRunRecord.Phase.bauen, .pruefen] {
            try setUpWithError()
            stubEnvironment["KI_TEST_DATEI"] = "regen.txt"
            stubEnvironment["KI_TEST_SCHLAF"] = "30"
            let claim = try claimed("Regenmesser \(phase.rawValue)")
            let run = runner()
            let stop = whenTheBuildSleeps { run.requestStop(.terminating) }
            _ = run.run(claim)
            wait(for: [stop], timeout: 5)
            // as the crash left it: the run file in the phase, the first attempt, something unsaved in the working copy
            var record = try XCTUnwrap(try runRecord(claim))
            record.phaseValue = phase.rawValue
            record.attempt = 1
            try pool.writeDienstRun(record, project: "wetterstation")
            try Data("halb fertig\n".utf8).write(to: work.appendingPathComponent("notiz.txt"))

            stubEnvironment["KI_TEST_SCHLAF"] = nil
            let result = try built(XCTUnwrap(runner().resume(project: "wetterstation", record: record)), line: #line)
            let ref = GitSync.parkRef(machine: "bauserver", branch: branchPrefix + claim.item.tag)
            XCTAssertEqual(serverFile(ref, "notiz.txt"), "halb fertig", "\(phase): parked before the new beginning")
            XCTAssertTrue(result.uploaded, "\(phase)")
            XCTAssertEqual(DienstRunJournal.load(folder: result.journal)?.entry.versuch, 2, "\(phase)")
            XCTAssertNil(try runRecord(claim), "\(phase)")
        }
    }

    func testTheSecondInterruptionEndsTheRunWithoutARepeat() throws {
        stubEnvironment["KI_TEST_DATEI"] = "regen.txt"
        stubEnvironment["KI_TEST_SCHLAF"] = "30"
        let claim = try claimed("Regenmesser")
        let run = runner()
        let stop = whenTheBuildSleeps { run.requestStop(.terminating) }
        _ = run.run(claim)
        wait(for: [stop], timeout: 5)
        var record = try XCTUnwrap(try runRecord(claim))
        record.phaseValue = DienstRunRecord.Phase.bauen.rawValue
        record.attempt = 2
        try pool.writeDienstRun(record, project: "wetterstation")
        let buildsBefore = buildCalls().count

        let outcome = runner().resume(project: "wetterstation", record: record)
        XCTAssertEqual(outcome, .failed("Der Bau wurde zweimal unterbrochen. Der Zwischenstand ist gesichert."))
        XCTAssertEqual(notes(claim).last, DienstMarker.failed(dienst: "bauserver",
                                                              sentence: "Der Bau wurde zweimal unterbrochen. Der Zwischenstand ist gesichert."))
        XCTAssertEqual(buildCalls().count, buildsBefore, "not built again")
        XCTAssertNil(try runRecord(claim))
        XCTAssertNil(DienstQueue.released(pool: pool, name: "bauserver", projects: ["wetterstation"]).first,
                     "no repeat without a new release")
    }

    func testAnInterruptedUploadIsRepeated() throws {
        let claim = try claimed("Regenmesser")
        stubEnvironment["KI_TEST_DATEI"] = "regen.txt"
        let local = try built(runner().buildAndReview(claim))
        var record = try XCTUnwrap(try runRecord(claim))
        record.phaseValue = DienstRunRecord.Phase.hochladen.rawValue
        try pool.writeDienstRun(record, project: "wetterstation")
        XCTAssertTrue(serverBranch(local.branch).isEmpty)

        let result = try built(XCTUnwrap(runner().resume(project: "wetterstation", record: record)))
        XCTAssertTrue(result.uploaded)
        XCTAssertEqual(serverBranch(local.branch), local.head)
        XCTAssertEqual(notes(claim).last, DienstMarker.finished(dienst: "bauserver", branch: local.branch, proposal: nil))
        XCTAssertEqual(buildCalls().count, 1, "not built again")
        XCTAssertNil(try runRecord(claim))
    }

    func testAnInterruptedDeliveryIsNeverRepeated() throws {
        let claim = try claimed("Regenmesser")
        stubEnvironment["KI_TEST_DATEI"] = "regen.txt"
        let local = try built(runner().buildAndReview(claim))
        DienstScratch.git(["push", "-q", "origin", "\(local.branch):\(local.branch)"], in: work)
        DienstRunJournal.load(folder: local.journal)?.update { $0.hochgeladen = local.branch }
        var record = try XCTUnwrap(try runRecord(claim))
        record.phaseValue = DienstRunRecord.Phase.ausliefern.rawValue
        try pool.writeDienstRun(record, project: "wetterstation")

        let outcome = runner().resume(project: "wetterstation", record: record)
        XCTAssertEqual(outcome, .failed("Das Ausliefern wurde unterbrochen und nicht wiederholt."))
        XCTAssertEqual(Array(notes(claim).suffix(2)), [
            DienstMarker.finished(dienst: "bauserver", branch: local.branch, proposal: nil),
            DienstMarker.deliveryFailed(dienst: "bauserver", reason: "Das Ausliefern wurde unterbrochen und nicht wiederholt.")])
        XCTAssertNil(try runRecord(claim))
        XCTAssertNil(runner().resume(project: "wetterstation", record: record), "the file is gone – nothing happens twice")
        XCTAssertEqual(notes(claim).filter { $0.hasPrefix("[dienst:ausliefern-fehler:") }.count, 1)
    }

    func testAClaimWhoseStartNeverReachedTheItemGoesBackToTheQueue() throws {
        let person = scratch.taskPool(machine: "buero-mac")
        let item = try person.createItem(project: "wetterstation", title: "Regenmesser", stage: .ideas)
        let release = ItemNote(date: Date().addingTimeInterval(-60), machine: "buero-mac", text: DienstMarker.release(dienst: "bauserver"))
        _ = try person.update(id: item.id, project: "wetterstation") { $0.notes.append(release) }
        let record = DienstRunRecord(itemID: item.id, dienst: "bauserver", run: "20261217-101500-\(item.tag)", phase: .wartet,
                                     since: Date(), heartbeat: Date(), buildDrive: "claude")
        try pool.writeDienstRun(record, project: "wetterstation")

        XCTAssertNil(runner().resume(project: "wetterstation", record: record))
        XCTAssertTrue(try pool.dienstRuns(project: "wetterstation").isEmpty)
        XCTAssertEqual(DienstQueue.released(pool: pool, name: "bauserver", projects: ["wetterstation"]).map(\.item.id), [item.id],
                       "still released – the queue takes it")
        XCTAssertTrue(buildCalls().isEmpty)
    }

    // MARK: Before a run

    /// A daemon on the test setting (stubs, temp folders).
    private func daemon() throws -> DienstDaemon {
        try scratch.writeConfig(scratch.basicConfig(extra: configExtra))
        let config = try XCTUnwrap(DienstConfig.load(from: scratch.configURL, environment: [:]))
        guard case .success(let daemon) = DienstDaemon.prepare(configURL: scratch.configURL, config: config, programs: programs,
                                                                stateDir: scratch.state, now: Date(),
                                                                environment: dienstEnvironment) else {
            XCTFail("the dienst doesn't start")
            throw XCTSkip("no dienst")
        }
        return daemon
    }

    private func released(_ title: String) throws -> WorkItem {
        let person = scratch.taskPool(machine: "buero-mac")
        let item = try person.createItem(project: "wetterstation", title: title, stage: .ideas)
        let release = ItemNote(date: Date().addingTimeInterval(-60), machine: "buero-mac", text: DienstMarker.release(dienst: "bauserver"))
        _ = try person.update(id: item.id, project: "wetterstation") { $0.notes.append(release) }
        try pool.updateDienstPermission(project: "wetterstation") { $0.buildDrive = "claude" }
        return item
    }

    func testAnAIThatIsNoLongerSignedInBuildsNothing() throws {
        stubEnvironment["KI_TEST_ABGEMELDET"] = "claude"
        let item = try released("Regenmesser")
        let daemon = try daemon()
        defer { daemon.stop() }
        XCTAssertFalse(daemon.work(queue: daemon.queue(clock: Date.init, sleep: { _ in }), runner: daemon.runner(clock: Date.init),
                                   now: Date.init, log: { _ in }))
        let notes = pool.loadItem(id: item.id, project: "wetterstation")?.notes.map(\.text) ?? []
        XCTAssertEqual(notes.last, "[dienst:fehler:bauserver] Claude Code ist auf „bauserver“ nicht mehr angemeldet.")
        XCTAssertFalse(notes.contains { $0.hasPrefix("[dienst:start:") }, "not claimed")
        XCTAssertTrue(try pool.dienstRuns(project: "wetterstation").isEmpty)
        XCTAssertEqual(daemon.journal.runsToday(now: Date()), 0, "no run counted")
        XCTAssertTrue(buildCalls().isEmpty)
    }

    func testNoNewRunWhileThePoolIsMoved() throws {
        stubEnvironment["KI_TEST_DATEI"] = "regen.txt"
        let item = try released("Regenmesser")
        let daemon = try daemon()
        defer { daemon.stop() }
        try PoolMigration.writeMovedMarker(PoolMigration.MovedMarker(machine: "buero-mac", folder: "/anderswo"), in: scratch.pool.path)
        var lines: [String] = []
        let queue = daemon.queue(clock: Date.init, sleep: { _ in })
        let runner = daemon.runner(clock: Date.init)
        XCTAssertFalse(daemon.work(queue: queue, runner: runner, now: Date.init, log: { lines.append($0) }))
        XCTAssertFalse(daemon.work(queue: queue, runner: runner, now: Date.init, log: { lines.append($0) }))
        XCTAssertEqual(lines.count, 1, "said once: \(lines)")
        XCTAssertTrue(lines.first?.hasSuffix("Es beginnt kein neuer Lauf.") == true, "\(lines)")
        XCTAssertTrue(buildCalls().isEmpty)
        XCTAssertEqual(DienstState.of(try XCTUnwrap(pool.loadItem(id: item.id, project: "wetterstation"))).phase, .freigegeben("bauserver"))

        // back again: the item is built
        try PoolMigration.clearMovedMarker(in: scratch.pool.path)
        XCTAssertTrue(daemon.work(queue: queue, runner: runner, now: Date.init, log: { lines.append($0) }))
        XCTAssertEqual(buildCalls().count, 1)
    }

    // MARK: SIGTERM to a real rb-dienst

    /// `rb-dienst`, which SwiftPM builds before the tests (the test target depends on it).
    private func dienstProgram() throws -> String {
        #if os(macOS)
        let folder = Bundle(for: DienstRunTests.self).bundleURL.deletingLastPathComponent()
        #else
        let folder = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
        #endif
        let path = folder.appendingPathComponent("rb-dienst").path
        guard FileManager.default.isExecutableFile(atPath: path) else {
            XCTFail("rb-dienst fehlt neben den Tests: \(path)")
            throw XCTSkip("no rb-dienst")
        }
        return path
    }

    func testSigtermToARunningDienstParksTheBuildAndEndsWithZero() throws {
        let program = try dienstProgram()
        let item = try released("Regenmesser")
        try scratch.writeConfig(scratch.basicConfig(extra: configExtra + "\nSETZZEIT_SEK=\"0\""))
        // only the stubs and git can be found: the stubs come first for every AI CLI and gh, HOME is the test's folder
        let gitFolder = DienstScratch.searchPaths.last ?? "/usr/bin"
        var environment = stubEnvironment
        environment["PATH"] = "\(bin.path):\(gitFolder):/bin"
        environment["HOME"] = scratch.root.path
        environment["RELAYBOX_DIENST_CONFIG"] = scratch.configURL.path
        environment["RELAYBOX_STATE"] = scratch.state.path
        environment["TMPDIR"] = NSTemporaryDirectory()
        environment["KI_TEST_DATEI"] = "regen.txt"
        environment["KI_TEST_SCHLAF"] = "60"
        let output = scratch.root.appendingPathComponent("dienst-ausgabe.txt")
        FileManager.default.createFile(atPath: output.path, contents: nil)
        let handle = try FileHandle(forWritingTo: output)
        defer { try? handle.close() }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: program)
        process.arguments = ["start"]
        process.environment = environment
        process.currentDirectoryURL = scratch.root
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = handle
        process.standardError = handle
        try process.run()
        defer { if process.isRunning { process.interrupt(); process.terminate() } }

        XCTAssertTrue(waitForTheSleepingBuild(), "the dienst didn't begin to build: \((try? String(contentsOf: output, encoding: .utf8)) ?? "")")
        process.terminate()  // SIGTERM
        let end = Date().addingTimeInterval(30)
        while process.isRunning, Date() < end { Thread.sleep(forTimeInterval: 0.1) }
        let text = (try? String(contentsOf: output, encoding: .utf8)) ?? ""
        XCTAssertFalse(process.isRunning, "the dienst ended: \(text)")
        XCTAssertEqual(process.terminationReason, .exit, text)
        XCTAssertEqual(process.terminationStatus, 0, text)
        XCTAssertTrue(text.contains("Relaybox-Dienst „bauserver“ beendet."), text)

        let ref = GitSync.parkRef(machine: "bauserver", branch: branchPrefix + item.tag)
        XCTAssertEqual(serverFile(ref, "regen.txt"), "von claude, Bau 1", "parked")
        let record = try XCTUnwrap(try pool.dienstRuns(project: "wetterstation").first { $0.itemID == item.id })
        XCTAssertEqual(record.phase, .wartet)
        XCTAssertEqual(record.attempt, 2)
        let notes = pool.loadItem(id: item.id, project: "wetterstation")?.notes.map(\.text) ?? []
        XCTAssertFalse(notes.contains { $0.hasPrefix("[dienst:abgebrochen:") || $0.hasPrefix("[dienst:fehler:") }, "\(notes)")
    }
}

// MARK: - Deploying (RF-60)

/// The deploy step after a passed review: only with the project's switch, the server's own command and a passed review;
/// the command runs through the real `/bin/sh` in the working copy (or, for time limit and end of the dienst, through
/// an injected runner).
extension DienstRunTests {
    private func deployRunner(deployRun: DienstRun.AIRun? = nil) -> DienstRun {
        DienstRun(name: "bauserver", config: config, pool: pool, data: scratch.data, programs: programs,
                  isShared: { _ in false }, carry: { _ in }, deployRun: deployRun ?? DienstRun.loggedDeployRun,
                  environment: dienstEnvironment)
    }

    private func switchDeploy(_ on: Bool) throws {
        try pool.updateDienstPermission(project: "wetterstation") { $0.setDeploy(on, for: "bauserver") }
    }

    private func deployCommand(_ command: String) {
        configExtra += "\nPROJEKT.wetterstation.AUSLIEFERN=\"\(command)\""
    }

    private var deployMarker: URL { scratch.root.appendingPathComponent("ausgeliefert.txt") }

    func testDeploysFromTheReviewedBranchWithAFixedEnvironment() throws {
        stubEnvironment["KI_TEST_DATEI"] = "regen.txt"
        let envDump = scratch.root.appendingPathComponent("ausliefern-umgebung.txt")
        let where_ = scratch.root.appendingPathComponent("ausliefern-ort.txt")
        deployCommand("env > '\(envDump.path)'; { pwd; git rev-parse HEAD; cat regen.txt; } > '\(where_.path)'; echo Vorschau bereit")
        dienstEnvironment["VORSCHAU_ZUGANG"] = "aus-der-umgebungsdatei"
        let claim = try claimed("Regenmesser")
        try switchDeploy(true)

        let result = try built(deployRunner().run(claim))
        XCTAssertTrue(result.uploaded)
        XCTAssertEqual(markers(claim), ["[dienst:start:bauserver]", "[entwickelt-mit:claude]", "[pruefung:ok:codex]",
                                        "[doku:ok:claude]", "[dienst:fertig:bauserver]", "[dienst:ausgeliefert:bauserver]"])
        XCTAssertEqual(notes(claim).last, DienstMarker.delivered(
            dienst: "bauserver", "Ausgeliefert vom Zweig \(result.branch) (noch nicht übernommen)."))
        XCTAssertEqual(DienstState.of(try item(claim)).phase, .fertig("bauserver", adresse: nil), "deploying only adds to „fertig“")

        let env = try String(contentsOf: envDump, encoding: .utf8).components(separatedBy: "\n")
        for line in ["RELAYBOX_PROJEKT=wetterstation", "RELAYBOX_VORHABEN=\(claim.item.tag)", "RELAYBOX_ZWEIG=\(result.branch)",
                     "RELAYBOX_COMMIT=\(result.head)", "VORSCHAU_ZUGANG=aus-der-umgebungsdatei"] {
            XCTAssertTrue(env.contains(line), "\(line) in \(env)")
        }
        XCTAssertFalse(env.contains { $0.hasPrefix("RELAYBOX_DIENST_") }, "no RELAYBOX_DIENST_* reaches the command: \(env)")

        let place = try String(contentsOf: where_, encoding: .utf8).components(separatedBy: "\n")
        XCTAssertEqual(URL(fileURLWithPath: place[0]).resolvingSymlinksInPath().path, work.resolvingSymlinksInPath().path,
                       "in the working copy")
        XCTAssertEqual(place[1], result.head, "on the reviewed commit")
        XCTAssertEqual(place[2], "von claude, Bau 1")

        let journal = try XCTUnwrap(DienstRunJournal.load(folder: result.journal))
        XCTAssertEqual(journal.entry.schritte.map(\.phase), ["vorbereiten", "bauen", "pruefen", "dokumentieren", "hochladen",
                                                             "ausliefern"])
        XCTAssertEqual(journal.entry.ausgeliefert, "ausgeliefert")
        XCTAssertEqual(journal.entry.ergebnis, "fertig")
        let log = try String(contentsOf: result.journal.appendingPathComponent("ausliefern.log"), encoding: .utf8)
        XCTAssertTrue(log.contains("Vorschau bereit"), log)
        XCTAssertNil(try runRecord(claim), "the run file is gone")
        XCTAssertEqual(git(["rev-parse", "HEAD"], in: work), result.baseCommit, "the working copy is back on the base")
    }

    func testACommandInAPreparedDienstJsonIsNeverRun() throws {
        stubEnvironment["KI_TEST_DATEI"] = "regen.txt"
        let claim = try claimed("Regenmesser")
        // someone who may write the project's backlog puts a command into dienst.json – only the switch counts
        let url = try pool.dienstPermissionURL(project: "wetterstation")
        var raw = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        var services = raw["dienste"] as? [String: Any] ?? [:]
        var own = services["bauserver"] as? [String: Any] ?? [:]
        own["ausliefern"] = true
        own["ausliefernBefehl"] = "touch '\(deployMarker.path)'"
        services["bauserver"] = own
        raw["dienste"] = services
        raw["ausliefernBefehl"] = "touch '\(deployMarker.path)'"
        raw["befehl"] = "touch '\(deployMarker.path)'"
        try JSONSerialization.data(withJSONObject: raw).write(to: url)

        let result = try built(deployRunner().run(claim))
        XCTAssertFalse(FileManager.default.fileExists(atPath: deployMarker.path), "the command of dienst.json never runs")
        XCTAssertEqual(failureNotes(claim), [DienstMarker.failed(
            dienst: "bauserver", sentence: "Ausliefern ist für wetterstation eingeschaltet, aber auf „bauserver“ ist kein Befehl hinterlegt.")])
        XCTAssertEqual(markers(claim).suffix(2), ["[dienst:fehler:bauserver]", "[dienst:fertig:bauserver]"],
                       "the failure note stands before the closing note – the item stays „fertig“")
        XCTAssertEqual(DienstState.of(try item(claim)).phase, .fertig("bauserver", adresse: nil))
        XCTAssertFalse(markers(claim).contains("[dienst:ausgeliefert:bauserver]"))
        XCTAssertNil(DienstRunJournal.load(folder: result.journal)?.entry.ausgeliefert)
    }

    func testNoDeployWithoutAPassedReviewOrWithoutTheSwitch() throws {
        deployCommand("touch '\(deployMarker.path)'")
        configExtra += "\nNACHBESSERN=\"0\""
        try switchDeploy(true)

        stubEnvironment["KI_TEST_DATEI"] = "regen.txt"
        stubEnvironment["KI_TEST_URTEILE"] = "ZURUECK Tests fehlen"
        let rejected = try claimed("Regenmesser")
        XCTAssertEqual(try built(deployRunner().run(rejected)).review, .rejected(reviewer: .codex, summary: "Tests fehlen"))

        stubEnvironment["KI_TEST_ABGEMELDET"] = "codex,agy"
        stubEnvironment["KI_TEST_DATEI"] = "wind.txt"
        let unreviewed = try claimed("Windmesser")
        XCTAssertEqual(try built(deployRunner().run(unreviewed)).review,
                       .unreviewed("Keine Prüf-KI eines anderen Herstellers einsatzbereit."))

        stubEnvironment["KI_TEST_ABGEMELDET"] = nil
        stubEnvironment["KI_TEST_URTEILE"] = "OK"
        stubEnvironment["KI_TEST_DATEI"] = "sonne.txt"
        try switchDeploy(false)
        let switchedOff = try claimed("Sonnenmesser")
        XCTAssertEqual(try built(deployRunner().run(switchedOff)).review, .passed(reviewer: .codex, summary: ""))

        XCTAssertFalse(FileManager.default.fileExists(atPath: deployMarker.path))
        for claim in [rejected, unreviewed, switchedOff] {
            XCTAssertFalse(markers(claim).contains { $0.hasPrefix("[dienst:ausgeliefert:") || $0.hasPrefix("[dienst:ausliefern-fehler:") },
                           "\(markers(claim))")
            XCTAssertEqual(markers(claim).last, "[dienst:fertig:bauserver]")
        }
        XCTAssertFalse(failureNotes(switchedOff).contains { $0.contains("Ausliefern") })
    }

    func testAFailedDeployUndoesNothingOfTheBuild() throws {
        stubEnvironment["KI_TEST_DATEI"] = "regen.txt"
        deployCommand("echo kaputt >&2; exit 3")
        let claim = try claimed("Regenmesser")
        try switchDeploy(true)

        let result = try built(deployRunner().run(claim))
        XCTAssertEqual(notes(claim).last, DienstMarker.deliveryFailed(dienst: "bauserver", reason: "Der Befehl endete mit Code 3."))
        XCTAssertEqual(serverBranch(result.branch), result.head, "the branch stays on the server")
        XCTAssertEqual(DienstState.of(try item(claim)).phase, .fertig("bauserver", adresse: nil))
        XCTAssertEqual(DienstRunJournal.load(folder: result.journal)?.entry.ausgeliefert, "Der Befehl endete mit Code 3.")
        XCTAssertNil(try runRecord(claim))
    }

    func testADeployGetsItsTimeLimitAndEndsWhenTooLong() throws {
        stubEnvironment["KI_TEST_DATEI"] = "regen.txt"
        deployCommand("./vorschau.sh")
        configExtra += "\nZEIT_AUSLIEFERN_MIN=\"7\""
        let claim = try claimed("Regenmesser")
        try switchDeploy(true)
        let calls = CallBox()
        let runner = deployRunner(deployRun: { executable, arguments, cwd, _, log, timeout in
            calls.add([executable] + arguments + [cwd, log.lastPathComponent, String(Int(timeout))])
            var result = GitSync.ShellResult(exitCode: -1, stdout: "", stderr: "")
            result.timedOut = true
            return result
        })
        let result = try built(runner.run(claim))
        XCTAssertEqual(calls.all, [["/bin/sh", "-c", "./vorschau.sh", work.path, "ausliefern.log", "420"]])
        XCTAssertEqual(notes(claim).last, DienstMarker.deliveryFailed(
            dienst: "bauserver", reason: "Das Ausliefern hat länger als 7 Minuten gedauert und wurde beendet."))
        XCTAssertTrue(result.uploaded)
    }

    func testTheEndOfTheDienstEndsADeployAndItIsNotRepeated() throws {
        stubEnvironment["KI_TEST_DATEI"] = "regen.txt"
        deployCommand("sleep 30; touch '\(deployMarker.path)'")
        let claim = try claimed("Regenmesser")
        try switchDeploy(true)
        let box = RunnerBox()
        let runner = deployRunner(deployRun: { executable, arguments, cwd, environment, log, timeout in
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.5) { box.runner?.requestStop(.terminating) }
            return DienstRun.loggedDeployRun(executable, arguments, cwd, environment, log, timeout)
        })
        box.runner = runner
        defer {
            Shell.resetCancel(group: DienstRun.cancelGroup)
            Shell.resetCancel(group: DienstRun.deployCancelGroup)
        }
        let started = Date()
        _ = try built(runner.run(claim))
        XCTAssertLessThan(Date().timeIntervalSince(started), 25, "the command was ended")
        XCTAssertEqual(notes(claim).last, DienstMarker.deliveryFailed(
            dienst: "bauserver", reason: "Das Ausliefern wurde unterbrochen und nicht wiederholt."))
        XCTAssertNil(try runRecord(claim), "never repeated: the run is closed")
        Thread.sleep(forTimeInterval: 0.2)
        XCTAssertFalse(FileManager.default.fileExists(atPath: deployMarker.path))
    }

    func testAStopAskedForBeforeTheDeployStartsNothing() throws {
        stubEnvironment["KI_TEST_DATEI"] = "regen.txt"
        deployCommand("touch '\(deployMarker.path)'")
        let claim = try claimed("Regenmesser")
        try switchDeploy(true)
        let runner = deployRunner()
        let local = try built(runner.buildAndReview(claim))
        runner.requestStop(.requested)
        defer { Shell.resetCancel(group: DienstRun.cancelGroup) }

        _ = try built(runner.upload(local, claim: claim))
        XCTAssertFalse(FileManager.default.fileExists(atPath: deployMarker.path))
        XCTAssertEqual(notes(claim).last, DienstMarker.deliveryFailed(
            dienst: "bauserver", reason: "Das Ausliefern entfiel, weil der Abbruch angefordert wurde."))
    }

    func testAnInterruptedDeployIsNotRunAgainAfterARestart() throws {
        stubEnvironment["KI_TEST_DATEI"] = "regen.txt"
        deployCommand("touch '\(deployMarker.path)'")
        let claim = try claimed("Regenmesser")
        try switchDeploy(true)
        let local = try built(deployRunner().buildAndReview(claim))
        DienstScratch.git(["push", "-q", "origin", "\(local.branch):\(local.branch)"], in: work)
        DienstRunJournal.load(folder: local.journal)?.update { $0.hochgeladen = local.branch }
        var record = try XCTUnwrap(try runRecord(claim))
        record.phaseValue = DienstRunRecord.Phase.ausliefern.rawValue
        try pool.writeDienstRun(record, project: "wetterstation")

        XCTAssertEqual(deployRunner().resume(project: "wetterstation", record: record),
                       .failed("Das Ausliefern wurde unterbrochen und nicht wiederholt."))
        XCTAssertFalse(FileManager.default.fileExists(atPath: deployMarker.path), "the command never runs again by itself")
        XCTAssertNil(try runRecord(claim))
    }

    func testDeliveryResult() {
        func result(_ code: Int32, timedOut: Bool = false, cancelled: Bool = false) -> GitSync.ShellResult {
            var r = GitSync.ShellResult(exitCode: code, stdout: "", stderr: "")
            r.timedOut = timedOut
            r.cancelled = cancelled
            return r
        }
        typealias R = DienstRun.DeliveryResult
        XCTAssertEqual(DienstRun.deliveryResult(result(0), branch: "relaybox/dienst/V-3", minutes: 15),
                       R.delivered("Ausgeliefert vom Zweig relaybox/dienst/V-3 (noch nicht übernommen)."))
        XCTAssertEqual(DienstRun.deliveryResult(result(2), branch: "b", minutes: 15), R.failure("Der Befehl endete mit Code 2."))
        XCTAssertEqual(DienstRun.deliveryResult(result(-1, timedOut: true), branch: "b", minutes: 15),
                       R.failure("Das Ausliefern hat länger als 15 Minuten gedauert und wurde beendet."))
        XCTAssertEqual(DienstRun.deliveryResult(result(-1, cancelled: true), branch: "b", minutes: 15),
                       R.failure("Das Ausliefern wurde unterbrochen und nicht wiederholt."))
        XCTAssertEqual(DienstRun.deliveryResult(result(-1), branch: "b", minutes: 15), R.failure("Der Befehl ließ sich nicht starten."))
    }

    // MARK: Documenting after a passed review (RF-97)

    /// The files of the last commit on the server's branch and its subject.
    private func lastServerCommit(_ branch: String) -> (subject: String, files: [String]) {
        let subject = git(["--git-dir", remote.path, "log", "-1", "--format=%s", "refs/heads/\(branch)"], in: scratch.root)
        let files = git(["--git-dir", remote.path, "show", "--name-only", "--format=", "refs/heads/\(branch)"], in: scratch.root)
            .split(separator: "\n").map(String.init)
        return (subject, files)
    }

    func testAPassedReviewIsDocumentedInACommitOfItsOwn() throws {
        try useGitHubAddress()
        stubEnvironment["KI_TEST_DATEI"] = "regen.txt"
        let claim = try claimed("Regenmesser")
        let person = scratch.taskPool(machine: "buero-mac")
        let feature = try person.createFeature(project: "wetterstation", title: "Wetterdaten")
        _ = try person.update(id: claim.item.id, project: "wetterstation") { $0.featureID = feature.id }
        let result = try built(runner().run(claim))

        XCTAssertTrue(result.uploaded)
        XCTAssertNil(result.docMissing)
        XCTAssertEqual(serverBranch(result.branch), result.head, "the documentation commit is on the server")
        let doc = "docs/vorhaben/\(claim.item.tag)-regenmesser.md"
        let last = lastServerCommit(result.branch)
        XCTAssertEqual(last.subject, "Doku zu \(claim.item.tag)")
        XCTAssertEqual(last.files, ["docs/features/\(feature.tag)-wetterdaten.md", doc],
                       "only the documentation of the item and the refreshed one of its feature")
        XCTAssertEqual(git(["--git-dir", remote.path, "log", "-1", "--format=%an", "refs/heads/\(result.branch)"], in: scratch.root),
                       "Relaybox-Dienst bauserver")
        let text = serverFile("refs/heads/\(result.branch)", doc)
        XCTAssertTrue(text.contains("- `regen.txt`"), "the files of the branch since its base: \(text)")
        XCTAssertTrue(text.contains("Regen messen (claude)"))
        XCTAssertTrue(text.contains("**Dokumentiert mit:** Claude Code"))
        XCTAssertTrue(notes(claim).contains(DocMarker.written(drive: .claude, model: nil, path: doc)))
        let body = try String(contentsOf: URL(fileURLWithPath: aiLog.path + ".pr-rumpf"), encoding: .utf8)
        XCTAssertFalse(body.contains("Doku fehlt"))

        // the reading call: claude without settings or MCP servers of the repository, tools that write forbidden
        let call = try XCTUnwrap(docCalls().first)
        XCTAssertEqual(call.program, "claude")
        let p = try XCTUnwrap(call.arguments.firstIndex(of: "-p"))
        XCTAssertEqual(Array(call.arguments[..<p]), ["--setting-sources", "user", "--strict-mcp-config"])
        XCTAssertEqual(Array(call.arguments[(p + 2)...]), ["--disallowedTools"] + AIRunner.readOnlyDeniedClaudeTools)
        XCTAssertEqual(buildCalls().count, 1)

        let journal = try XCTUnwrap(DienstRunJournal.load(folder: result.journal))
        XCTAssertEqual(journal.entry.dokuKI, "claude")
        XCTAssertEqual(journal.entry.doku, doc)
        XCTAssertEqual(journal.entry.dokuCommit, result.head)
        XCTAssertNotEqual(journal.entry.commit, result.head, "the build's own commit stays in the journal")
        XCTAssertTrue(FileManager.default.fileExists(atPath: result.journal.appendingPathComponent("dokumentieren.log").path))
        XCTAssertEqual(git(["status", "--porcelain"], in: work), "")
    }

    func testADocAIThatChangesCodeIsResetAndTheBranchGoesUpWithoutDocumentation() throws {
        try useGitHubAddress()
        stubEnvironment["KI_TEST_DATEI"] = "regen.txt"
        stubEnvironment["KI_TEST_DOKU_DATEI"] = "regen.txt"
        let claim = try claimed("Regenmesser")
        let result = try built(runner().run(claim))

        XCTAssertTrue(result.uploaded)
        let journal = try XCTUnwrap(DienstRunJournal.load(folder: result.journal))
        XCTAssertEqual(result.head, journal.entry.commit, "no documentation commit")
        XCTAssertEqual(serverBranch(result.branch), journal.entry.commit)
        XCTAssertEqual(serverFile("refs/heads/\(result.branch)", "regen.txt"), "von claude, Bau 1",
                       "the change of the documenting AI isn't uploaded")
        let sentence = DocFailure.changedFiles(["regen.txt"]).sentence
        XCTAssertEqual(result.docMissing, sentence)
        XCTAssertEqual(markers(claim), ["[dienst:start:bauserver]", "[entwickelt-mit:claude]", "[pruefung:ok:codex]",
                                        "[doku:fehler:claude]", "[dienst:fertig:bauserver]"])
        XCTAssertTrue(notes(claim).contains(DocMarker.failed(drive: .claude, sentence: sentence)))
        let body = try String(contentsOf: URL(fileURLWithPath: aiLog.path + ".pr-rumpf"), encoding: .utf8)
        XCTAssertTrue(body.contains("Doku fehlt: \(sentence)"), body)
        XCTAssertEqual(journal.entry.dokuFehler, sentence)
        XCTAssertEqual(journal.entry.schritte.map(\.phase), ["vorbereiten", "bauen", "pruefen", "dokumentieren", "hochladen"])
        XCTAssertEqual(git(["status", "--porcelain"], in: work), "")
    }

    func testAHangingDocAIRunsIntoItsTimeLimitAndTheRunGoesOn() throws {
        stubEnvironment["KI_TEST_DATEI"] = "regen.txt"
        stubEnvironment["KI_TEST_DOKU_SCHLAF"] = "20"
        let claim = try claimed("Regenmesser")
        let timeouts = CallBox()
        // the limit of the configuration (15 minutes) is named; the stub is ended after one second
        let short: DienstRun.AIRun = { executable, arguments, cwd, environment, log, timeout in
            if log.lastPathComponent == "dokumentieren.log" { timeouts.add([String(Int(timeout))]) }
            return DienstRun.loggedAIRun(executable, arguments, cwd, environment, log,
                                         log.lastPathComponent == "dokumentieren.log" ? 1 : timeout)
        }
        let started = Date()
        let result = try built(runner(aiRun: short).run(claim))
        XCTAssertLessThan(Date().timeIntervalSince(started), 15)
        XCTAssertEqual(timeouts.all, [["900"]], "ZEIT_DOKU_MIN, default 15")
        XCTAssertTrue(result.uploaded)
        let sentence = "Die Doku-KI hat nach 15 Minuten nicht geantwortet – der Lauf geht ohne Doku weiter."
        XCTAssertEqual(result.docMissing, sentence)
        XCTAssertTrue(notes(claim).contains(DocMarker.failed(drive: .claude, sentence: sentence)))
        XCTAssertEqual(notes(claim).last, DienstMarker.finished(dienst: "bauserver", branch: result.branch, proposal: nil))
    }

    func testTheTimeLimitOfTheDocumentationComesFromTheConfiguration() throws {
        configExtra += "\nZEIT_DOKU_MIN=\"3\""
        stubEnvironment["KI_TEST_DATEI"] = "regen.txt"
        let claim = try claimed("Regenmesser")
        let timeouts = CallBox()
        let watching: DienstRun.AIRun = { executable, arguments, cwd, environment, log, timeout in
            if log.lastPathComponent == "dokumentieren.log" { timeouts.add([String(Int(timeout))]) }
            return DienstRun.loggedAIRun(executable, arguments, cwd, environment, log, timeout)
        }
        _ = try built(runner(aiRun: watching).run(claim))
        XCTAssertEqual(timeouts.all, [["180"]])
    }

    func testSwitchedOffForTheDienstThereIsNoDocumentationPhase() throws {
        stubEnvironment["KI_TEST_DATEI"] = "regen.txt"
        let claim = try claimed("Regenmesser")
        try pool.updateDienstPermission(project: "wetterstation") { $0.documentEnabled = false }
        let result = try built(runner().run(claim))
        XCTAssertTrue(result.uploaded)
        XCTAssertEqual(docCalls().count, 0)
        XCTAssertFalse(markers(claim).contains { $0.hasPrefix("[doku:") })
        let journal = try XCTUnwrap(DienstRunJournal.load(folder: result.journal))
        XCTAssertEqual(journal.entry.schritte.map(\.phase), ["vorbereiten", "bauen", "pruefen", "hochladen"])
        XCTAssertEqual(serverBranch(result.branch), journal.entry.commit)
    }

    func testAPersonalNeverInThePoolDoesNotCountInTheDienst() throws {
        stubEnvironment["KI_TEST_DATEI"] = "regen.txt"
        try scratch.taskPool(machine: "buero-mac").setDocWhen(.nie, project: "wetterstation")
        let claim = try claimed("Regenmesser")
        _ = try built(runner().run(claim))
        XCTAssertEqual(docCalls().count, 1)
        XCTAssertTrue(markers(claim).contains("[doku:ok:claude]"))
    }

    func testNoDocumentationWithoutAPassedReview() throws {
        configExtra += "\nNACHBESSERN=\"0\""
        stubEnvironment["KI_TEST_DATEI"] = "regen.txt"
        stubEnvironment["KI_TEST_URTEILE"] = "ZURUECK Tests fehlen"
        let claim = try claimed("Regenmesser")
        _ = try built(runner().run(claim))
        XCTAssertEqual(docCalls().count, 0)
    }

    func testWhoDocumentsTheDienstTheProjectOrTheBuilder() throws {
        stubEnvironment["KI_TEST_DATEI"] = "regen.txt"
        // the dienst names its own
        var claim = try claimed("Regenmesser")
        try pool.updateDienstPermission(project: "wetterstation") { $0.documentDrive = "agy" }
        _ = try scratch.taskPool(machine: "buero-mac").setProjectDrive("codex", role: .doku, project: "wetterstation",
                                                                   installed: DriveKind.allCases)
        _ = try built(runner().run(claim))
        var call = try XCTUnwrap(docCalls().last)
        XCTAssertEqual(call.program, "agy")
        XCTAssertTrue(call.arguments.starts(with: ["--mode", "plan"]), "\(call.arguments)")
        XCTAssertTrue(markers(claim).contains("[doku:ok:agy]"))
        var record = try XCTUnwrap(DienstRunJournal.load(folder: try XCTUnwrap(lastJournal(claim))))
        XCTAssertEqual(record.entry.dokuKI, "agy")

        // without it: the project's documenting AI in the pool
        try pool.updateDienstPermission(project: "wetterstation") { $0.documentDrive = nil }
        stubEnvironment["KI_TEST_DATEI"] = "wind.txt"
        claim = try claimed("Windmesser")
        _ = try built(runner().run(claim))
        call = try XCTUnwrap(docCalls().last)
        XCTAssertEqual(call.program, "codex")
        XCTAssertEqual(Array(call.arguments.prefix(3)), ["exec", "-s", "read-only"])
        XCTAssertTrue(markers(claim).contains("[doku:ok:codex]"))
        record = try XCTUnwrap(DienstRunJournal.load(folder: try XCTUnwrap(lastJournal(claim))))
        XCTAssertEqual(record.entry.dokuKI, "codex")

        // without both: the builder of this run
        _ = try scratch.taskPool(machine: "buero-mac").setProjectDrive(nil, role: .doku, project: "wetterstation",
                                                                       installed: DriveKind.allCases)
        stubEnvironment["KI_TEST_DATEI"] = "sonne.txt"
        claim = try claimed("Sonnenmesser")
        _ = try built(runner().run(claim))
        XCTAssertEqual(docCalls().last?.program, "claude")
        XCTAssertTrue(markers(claim).contains("[doku:ok:claude]"))
    }

    /// The journal folder of the newest run of `claim`'s item.
    private func lastJournal(_ claim: DienstQueue.Claim) -> URL? {
        DienstRunJournal.all(data: scratch.data).filter { $0.entry.vorhaben == claim.item.id }.last?.folder
    }

    func testTheDocumentationModelOfTheDienstReachesTheCall() throws {
        stubEnvironment["KI_TEST_DATEI"] = "regen.txt"
        let claim = try claimed("Regenmesser")
        try pool.updateDienstPermission(project: "wetterstation") { _ = $0.setModel("haiku", role: .doku, drive: .claude) }
        _ = try built(runner().run(claim))
        let call = try XCTUnwrap(docCalls().first)
        XCTAssertEqual(Array(call.arguments.prefix(2)), ["--model", "haiku"])
        XCTAssertTrue(notes(claim).contains(DocMarker.written(drive: .claude, model: ModelName("haiku"),
                                                              path: "docs/vorhaben/\(claim.item.tag)-regenmesser.md")))
    }

    func testCopilotNeverDocumentsInTheDienst() throws {
        stubEnvironment["KI_TEST_DATEI"] = "regen.txt"
        let claim = try claimed("Regenmesser")
        try pool.updateDienstPermission(project: "wetterstation") { $0.documentDrive = "copilot" }
        let result = try built(runner().run(claim))
        XCTAssertTrue(result.uploaded)
        XCTAssertEqual(docCalls().count, 0)
        XCTAssertEqual(result.docMissing, DriveRules.documentProblem(.copilot))
        // no documenting AI could be chosen: a plain note, no marker of an AI that never ran
        XCTAssertTrue(notes(claim).contains("Doku fehlt: " + (DriveRules.documentProblem(.copilot) ?? "")), "\(notes(claim))")
    }

    func testTheReadingCallNeedsTheSwitchUntilItIsTried() throws {
        configExtra = ""
        // agy didn't hold in the real run (RF-99); claude and codex did and need no switch
        XCTAssertEqual(runner().documentReadiness(.agy),
                       .failure(DienstRunProblem("Der lesende Aufruf von Antigravity (Gemini) ist noch nicht im echten Lauf erprobt "
                                                 + "(freischalten: UNBELEGTE_KI=\"ja\").")))
        XCTAssertEqual(runner().documentReadiness(.claude), .success(bin.appendingPathComponent("claude").path))
        configExtra = "UNBELEGTE_KI=\"ja\""
        XCTAssertEqual(runner().documentReadiness(.claude), .success(bin.appendingPathComponent("claude").path))
        stubEnvironment["KI_TEST_ABGEMELDET"] = "claude"
        XCTAssertEqual(runner().documentReadiness(.claude),
                       .failure(DienstRunProblem(DienstRun.signedOutSentence(.claude, dienst: "bauserver"))))
    }

    func testAnInterruptedDocumentationIsDoneAgainFromTheReviewedState() throws {
        stubEnvironment["KI_TEST_DATEI"] = "regen.txt"
        let claim = try claimed("Regenmesser")
        let local = try built(runner().buildAndReview(claim))
        var record = try XCTUnwrap(try runRecord(claim))
        record.phaseValue = DienstRunRecord.Phase.dokumentieren.rawValue
        try pool.writeDienstRun(record, project: "wetterstation")
        // what a documenting run left half done
        try Data("halb\n".utf8).write(to: work.appendingPathComponent("halb.txt"))

        let result = try built(XCTUnwrap(runner().resume(project: "wetterstation", record: record)))
        XCTAssertTrue(result.uploaded)
        XCTAssertEqual(buildCalls().count, 1, "not built again")
        XCTAssertEqual(docCalls().count, 1)
        XCTAssertEqual(lastServerCommit(local.branch).subject, "Doku zu \(claim.item.tag)")
        XCTAssertEqual(git(["--git-dir", remote.path, "rev-parse", "refs/heads/\(local.branch)^"], in: scratch.root), local.head)
        XCTAssertTrue(serverFile("refs/heads/\(local.branch)", "halb.txt").isEmpty, "the leftover isn't uploaded")
        XCTAssertNil(try runRecord(claim))
    }

    func testAnInterruptedUploadAfterTheDocumentationUploadsAndDeploysItsCommit() throws {
        stubEnvironment["KI_TEST_DATEI"] = "regen.txt"
        deployCommand("git rev-parse HEAD > '\(deployMarker.path)'")
        let claim = try claimed("Regenmesser")
        try switchDeploy(true)
        let local = try built(deployRunner().buildAndReview(claim))
        guard case .proceed(let documented) = deployRunner().document(local, claim: claim) else { return XCTFail("documented") }
        XCTAssertNotEqual(documented.head, local.head, "the documentation commit")
        // the dienst ends before the upload
        var record = try XCTUnwrap(try runRecord(claim))
        record.phaseValue = DienstRunRecord.Phase.hochladen.rawValue
        try pool.writeDienstRun(record, project: "wetterstation")

        let result = try built(XCTUnwrap(deployRunner().resume(project: "wetterstation", record: record)))
        XCTAssertEqual(result.head, documented.head)
        XCTAssertEqual(serverBranch(local.branch), documented.head)
        XCTAssertEqual(notes(claim).last, DienstMarker.delivered(
            dienst: "bauserver", "Ausgeliefert vom Zweig \(local.branch) (noch nicht übernommen)."))
        XCTAssertEqual(try String(contentsOf: deployMarker, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines),
                       documented.head, "deployed from the documentation commit")
        XCTAssertEqual(docCalls().count, 1, "not documented again")
    }

    func testAnInterruptedUploadAfterAFailedDocumentationStillSaysItIsMissing() throws {
        try useGitHubAddress()
        stubEnvironment["KI_TEST_DATEI"] = "regen.txt"
        stubEnvironment["KI_TEST_DOKU_DATEI"] = "regen.txt"
        let claim = try claimed("Regenmesser")
        let local = try built(runner().buildAndReview(claim))
        guard case .proceed(let documented) = runner().document(local, claim: claim) else { return XCTFail("documented") }
        let sentence = try XCTUnwrap(documented.docMissing)
        var record = try XCTUnwrap(try runRecord(claim))
        record.phaseValue = DienstRunRecord.Phase.hochladen.rawValue
        try pool.writeDienstRun(record, project: "wetterstation")

        let result = try built(XCTUnwrap(runner().resume(project: "wetterstation", record: record)))
        XCTAssertTrue(result.uploaded)
        XCTAssertEqual(result.head, local.head)
        XCTAssertEqual(result.docMissing, sentence)
        let body = try String(contentsOf: URL(fileURLWithPath: aiLog.path + ".pr-rumpf"), encoding: .utf8)
        XCTAssertTrue(body.contains("Doku fehlt: \(sentence)"), body)
    }

    func testTheProposalSaysWhenTheDocumentationIsMissing() {
        let item = WorkItem(title: "Regenmesser")
        let body = DienstRun.proposalBody(item: item, dienst: "bauserver", drive: .claude, model: nil, reviewer: .codex,
                                          reviewModel: nil, summary: "gut", docMissing: "Die Doku-KI hat kein verwertbares Ergebnis geliefert.")
        XCTAssertTrue(body.contains("Doku fehlt: Die Doku-KI hat kein verwertbares Ergebnis geliefert."), body)
        XCTAssertFalse(DienstRun.proposalBody(item: item, dienst: "bauserver", drive: .claude, model: nil, reviewer: .codex,
                                              reviewModel: nil, summary: "gut").contains("Doku fehlt"))
    }
}

private final class CallBox: @unchecked Sendable {
    private let lock = NSLock()
    private var calls: [[String]] = []
    func add(_ call: [String]) { lock.lock(); calls.append(call); lock.unlock() }
    var all: [[String]] { lock.lock(); defer { lock.unlock() }; return calls }
}

private final class RunnerBox: @unchecked Sendable {
    var runner: DienstRun?
}
