import Foundation
import XCTest
import RelayboxCore
@testable import RelayboxDienst

/// The dienst without a pool (RF-66): it knows its projects only from `PROJEKT.<Name>.REPO`, keeps the local pool
/// `DATEN/pool` and works at the shared backlog in the project's repository. Real git against a local bare repository
/// (code on `main`, the backlog on `relaybox/backlog`), the AI CLIs as stub scripts – the search path holds nothing but
/// the stubs and git. git sees only a test configuration (`GIT_CONFIG_GLOBAL`).
final class DienstWithoutPoolTests: XCTestCase {
    private var scratch: DienstScratch!
    private var remote: URL!
    private var bin: URL!
    private var aiLog: URL!
    private var stubEnvironment: [String: String] = [:]
    private var savedEnvironment: [String: String?] = [:]
    private var itemID = ""

    override func setUpWithError() throws {
        scratch = try DienstScratch()
        bin = scratch.root.appendingPathComponent("bin")
        aiLog = scratch.root.appendingPathComponent("ki-aufrufe.log")
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        for name in ["claude", "codex"] { try writeStub(name) }
        let gitConfig = scratch.root.appendingPathComponent("gitconfig")
        try "[user]\n\tname = Test\n\temail = test@example.invalid\n[init]\n\tdefaultBranch = main\n[commit]\n\tgpgsign = false\n"
            .write(to: gitConfig, atomically: true, encoding: .utf8)
        // SharedBacklog runs git in this process: it gets the test configuration too
        for (key, value) in ["GIT_CONFIG_GLOBAL": gitConfig.path, "GIT_CONFIG_NOSYSTEM": "1", "GIT_TERMINAL_PROMPT": "0"] {
            savedEnvironment[key] = ProcessInfo.processInfo.environment[key]
            setenv(key, value, 1)
        }
        stubEnvironment = ["GIT_CONFIG_GLOBAL": gitConfig.path, "GIT_CONFIG_NOSYSTEM": "1", "KI_TEST_LOG": aiLog.path]

        // the project's repository: main with one commit
        let seed = scratch.root.appendingPathComponent("vorlage")
        try FileManager.default.createDirectory(at: seed, withIntermediateDirectories: true)
        DienstScratch.git(["init", "-q", "-b", "main"], in: seed)
        try Data("Wetterstation\n".utf8).write(to: seed.appendingPathComponent("README.md"))
        DienstScratch.git(["add", "-A"], in: seed)
        DienstScratch.git(["commit", "-q", "-m", "Anfang"], in: seed)
        remote = scratch.root.appendingPathComponent("wetterstation.git")
        DienstScratch.git(["clone", "-q", "--bare", seed.path, remote.path], in: scratch.root)

        // a person makes the shared backlog, allows both dienste and releases one item for „bauserver“
        let person = personPool
        try person.addProject(ProjectEntry(name: "wetterstation", remote: remote.path))
        try person.setBacklogSetting(BacklogSetting(isShared: true), for: "wetterstation")
        let created = SharedBacklog.create(remote: remote.path, into: personCopy, items: [], features: [], attachments: [],
                                           project: "wetterstation")
        XCTAssertTrue(created.ok, created.message)
        person.forgetBacklogPlaces()
        let item = try person.createItem(project: "wetterstation", title: "Regenmesser anbinden", stage: .ideas)
        itemID = item.id
        let release = ItemNote(date: Date().addingTimeInterval(-60), machine: "buero-mac", text: DienstMarker.release(dienst: "bauserver"))
        _ = try person.update(id: item.id, project: "wetterstation") { $0.notes.append(release) }
        try person.updateDienstPermission(project: "wetterstation") { permission in
            _ = permission.allow("bauserver", by: "buero-mac")
            _ = permission.allow("nachtschicht", by: "buero-mac")
            permission.buildDrive = "claude"
            permission.reviewDrive = "codex"
        }
        XCTAssertTrue(personSync().ok)
    }

    override func tearDownWithError() throws {
        for (key, value) in savedEnvironment {
            if let value { setenv(key, value, 1) } else { unsetenv(key) }
        }
        scratch = nil
    }

    // MARK: Setting

    private var personState: URL { scratch.root.appendingPathComponent("person-state") }
    private var personPool: TaskPool { TaskPool(poolPath: scratch.pool.path, machineName: "buero-mac", stateDir: personState) }
    private var personCopy: URL { SharedBacklog.copyDir(project: "wetterstation", stateDir: personState) }

    @discardableResult
    private func personSync() -> BacklogSyncResult {
        let pool = personPool
        return SharedBacklog.sync(project: "wetterstation", in: personCopy, pool: pool)
    }

    /// A stub of an AI CLI (as in `DienstRunTests`, only what a whole run needs): status calls answer with exit 0; a
    /// review call (its prompt asks for `ERGEBNIS: OK`) answers `ORDNER: <Ordner>` and `ERGEBNIS: OK`; a build call
    /// (`-p`, `exec`) writes `regen.txt`, sleeps `KI_TEST_SCHLAF` seconds, commits and answers like claude.
    private func writeStub(_ name: String) throws {
        let script = """
        #!/bin/bash
        NAME=${0##*/}
        { printf -- '--- %s\\n' "$NAME"; for a in "$@"; do printf '%s\\0' "$a"; done; printf '\\n'; } >> "$KI_TEST_LOG"
        build=no
        review=no
        for a in "$@"; do case "$a" in -p|exec) build=yes ;; *"ERGEBNIS: OK"*) review=yes ;; esac; done
        if [ "$build" = no ]; then echo "0.0.0 ($NAME-Testattrappe)"; exit 0; fi
        if [ "$review" = yes ]; then printf 'ORDNER: %s\\nERGEBNIS: OK alles gut\\n' "$PWD"; exit 0; fi
        printf 'von %s\\n' "$NAME" > regen.txt
        if [ -n "$KI_TEST_SCHLAF" ]; then sleep "$KI_TEST_SCHLAF"; fi
        git add -A && git commit -q -m "KI: Regenmesser" || exit 9
        case "$NAME" in
          claude) printf '{"type":"result","subtype":"success","is_error":false,"result":"ORDNER: %s\\\\nFERTIG: erledigt"}\\n' "$PWD" ;;
          *) printf 'ORDNER: %s\\nFERTIG: erledigt\\n' "$PWD" ;;
        esac
        exit 0
        """
        let url = bin.appendingPathComponent(name)
        try Data(script.utf8).write(to: url)
        try PrivateFiles.setRights(0o755, of: url)
    }

    private var programs: DienstPrograms {
        DienstPrograms(searchPaths: [bin.path] + DienstScratch.searchPaths.filter { !$0.contains("pruef-attrappen") },
                       environment: stubEnvironment)
    }

    /// `dienst.conf` of the dienst `name` without a pool.
    private func configURL(_ name: String) throws -> URL {
        let url = scratch.configDir.appendingPathComponent("\(name).conf")
        let text = """
        NAME="\(name)"
        POOL=""
        DATEN="\(scratch.root.appendingPathComponent("daten-\(name)").path)"
        PROJEKTE="wetterstation"
        PROJEKT.wetterstation.REPO="\(remote.path)"
        GIT_NAME="Relaybox-Dienst \(name)"
        GIT_EMAIL="\(name)@users.noreply.example"
        SETZZEIT_SEK="0"
        UNBELEGTE_KI="ja"
        LAUSCHT="127.0.0.1:0"
        """
        try Data(text.utf8).write(to: url)
        try PrivateFiles.setRights(0o600, of: url)
        return url
    }

    private func daemon(_ name: String) throws -> DienstDaemon {
        let url = try configURL(name)
        let config = try XCTUnwrap(DienstConfig.load(from: url, environment: [:]))
        XCTAssertTrue(config.withoutPool)
        switch DienstDaemon.prepare(configURL: url, config: config, programs: programs,
                                    stateDir: scratch.root.appendingPathComponent("state-\(name)"), now: Date(),
                                    environment: ["PATH": "/usr/bin:/bin", "HOME": scratch.root.path]) {
        case .success(let daemon): return daemon
        case .failure(let problem):
            XCTFail(problem.message)
            throw problem
        }
    }

    /// The files of the backlog branch on the server.
    private func serverFiles() -> [String] {
        DienstScratch.git(["--git-dir", remote.path, "ls-tree", "-r", "--name-only", "relaybox/backlog"], in: scratch.root)
            .split(separator: "\n").map(String.init)
    }

    private func serverHead() -> String {
        DienstScratch.git(["--git-dir", remote.path, "rev-parse", "relaybox/backlog"], in: scratch.root)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func runFile(_ dienst: String) -> String { "dienst-laeufe/\(itemID).\(dienst).json" }

    private func aiBuilds() -> Int {
        let text = (try? String(contentsOf: aiLog, encoding: .utf8)) ?? ""
        return text.components(separatedBy: "\0-p\0").count - 1
    }

    // MARK: Tests

    func testStartWithoutAnyRepositoryAddressIsRefused() throws {
        let url = scratch.configDir.appendingPathComponent("leer.conf")
        try Data("NAME=\"bauserver\"\nPOOL=\"\"\nDATEN=\"\(scratch.data.path)\"\nPROJEKTE=\"wetterstation\"\n".utf8).write(to: url)
        let config = try XCTUnwrap(DienstConfig.load(from: url, environment: [:]))
        guard case .failure(let problem) = DienstDaemon.prepare(configURL: url, config: config, programs: programs,
                                                                 stateDir: scratch.state, now: Date()) else {
            return XCTFail("started without any repository address")
        }
        XCTAssertEqual(problem, .noRepositoryWithoutPool)
        XCTAssertTrue(problem.message.contains("PROJEKT.<Name>.REPO"), problem.message)
    }

    func testTheLocalPoolKnowsTheProjectAndItsBacklogIsShared() throws {
        let dienst = try daemon("bauserver")
        XCTAssertEqual(dienst.pool.rootURL.standardizedFileURL.path,
                       DienstWithoutPool.poolFolder(data: dienst.data).standardizedFileURL.path)
        XCTAssertEqual(dienst.pool.loadProjects().map(\.remote), [remote.path])
        XCTAssertEqual(try dienst.pool.backlogSetting(of: "wetterstation"), BacklogSetting(isShared: true))
        var said: [String] = []
        dienst.syncSharedBacklogs(now: Date(), log: { said.append($0) })
        XCTAssertEqual(said, [])
        XCTAssertEqual(dienst.pool.loadItem(id: itemID, project: "wetterstation")?.title, "Regenmesser anbinden")
        XCTAssertTrue(try dienst.pool.dienstPermission(project: "wetterstation").isAllowed("bauserver"))
        // the AI roles come only from dienst.json – no pool behind them
        let resolved = DienstDrives.resolve(project: "wetterstation", permission: try dienst.pool.dienstPermission(project: "wetterstation"),
                                            poolDrives: DienstDrives.poolDrives(dienst.pool, project: "wetterstation", withoutPool: dienst.withoutPool))
        XCTAssertEqual(try resolved.build.get(), .claude)
        XCTAssertEqual(try resolved.review.get(), .codex)
        XCTAssertNil(DienstDrives.poolDrives(dienst.pool, project: "wetterstation", withoutPool: dienst.withoutPool))
        XCTAssertEqual(resolved.sources[.bauen], .dienst)
    }

    func testTwoDiensteOneReleaseExactlyOneBuilds() throws {
        let bauserver = try daemon("bauserver")
        let nachtschicht = try daemon("nachtschicht")
        for dienst in [nachtschicht, bauserver] { dienst.syncSharedBacklogs(now: Date(), log: { _ in }) }

        XCTAssertNil(nachtschicht.queue(clock: Date.init, sleep: { _ in }).next(now: Date()))
        let claim = try XCTUnwrap(bauserver.queue(clock: Date.init, sleep: { _ in }).next(now: Date()))
        XCTAssertEqual(claim.item.id, itemID)
        XCTAssertNil(nachtschicht.queue(clock: Date.init, sleep: { _ in }).next(now: Date().addingTimeInterval(61)))

        // the claim is a commit on the backlog branch: the server has bauserver's run file and start note, nothing else
        let files = serverFiles()
        XCTAssertTrue(files.contains(runFile("bauserver")), files.joined(separator: "\n"))
        XCTAssertFalse(files.contains(runFile("nachtschicht")))
        XCTAssertTrue(personSync().ok)
        let notes = personPool.loadItem(id: itemID, project: "wetterstation")?.notes.map(\.text) ?? []
        XCTAssertEqual(notes.filter { $0.hasPrefix("[dienst:start:") }, ["[dienst:start:bauserver] Bau gestartet (Claude Code)"])
        XCTAssertFalse(notes.contains { $0.contains("nachtschicht") })
    }

    func testWithoutNetworkNoRunAndNoNote() throws {
        let dienst = try daemon("bauserver")
        dienst.syncSharedBacklogs(now: Date(), log: { _ in })
        XCTAssertEqual(DienstQueue.released(pool: dienst.pool, name: "bauserver", projects: ["wetterstation"]).count, 1)
        let notesBefore = dienst.pool.loadItem(id: itemID, project: "wetterstation")?.notes.map(\.text) ?? []
        let headBefore = serverHead()

        // the server goes away (VPN off)
        let away = scratch.root.appendingPathComponent("weg.git")
        try FileManager.default.moveItem(at: remote, to: away)
        var said: [String] = []
        dienst.syncSharedBacklogs(now: Date().addingTimeInterval(61), log: { said.append($0) })
        XCTAssertEqual(said.count, 1, said.joined(separator: "\n"))
        XCTAssertNil(dienst.queue(clock: Date.init, sleep: { _ in }).next(now: Date()))
        let ran = dienst.work(queue: dienst.queue(clock: Date.init, sleep: { _ in }), runner: dienst.runner(clock: Date.init),
                              now: Date.init, log: { said.append($0) })
        XCTAssertFalse(ran)
        XCTAssertEqual(aiBuilds(), 0)
        XCTAssertEqual(dienst.pool.loadItem(id: itemID, project: "wetterstation")?.notes.map(\.text), notesBefore)
        XCTAssertEqual(try dienst.pool.dienstRuns(project: "wetterstation"), [])

        // back again: nothing reached the server, no failure note anywhere
        try FileManager.default.moveItem(at: away, to: remote)
        XCTAssertEqual(serverHead(), headBefore)
        XCTAssertFalse(serverFiles().contains(runFile("bauserver")))
        XCTAssertTrue(personSync().ok)
        let notes = personPool.loadItem(id: itemID, project: "wetterstation")?.notes.map(\.text) ?? []
        XCTAssertFalse(notes.contains { $0.hasPrefix("[dienst:fehler:") || $0.hasPrefix("[dienst:start:") }, notes.joined(separator: "\n"))
        var back: [String] = []
        dienst.syncSharedBacklogs(now: Date().addingTimeInterval(200), log: { back.append($0) })
        XCTAssertEqual(back, ["wetterstation: Das gemeinsame Backlog ist wieder abgeglichen."])
    }

    /// A whole run (claim, prepare, build, review, upload, end) while the clock moves on by three minutes at every look –
    /// more than 40 minutes in all – and the watcher looks every 50 ms: the run file reaches the backlog branch only at
    /// a change of phase, never for its sign of life.
    func testAWholeRunCommitsTheRunFileOnlyAtPhaseChanges() throws {
        let dienst = try daemon("bauserver")
        dienst.syncSharedBacklogs(now: Date(), log: { _ in })
        let start = Date()
        let ticks = Counter()
        let clock: @Sendable () -> Date = { start.addingTimeInterval(180 * Double(ticks.next())) }
        let headBefore = serverHead()

        let claim = try XCTUnwrap(dienst.queue(clock: clock, sleep: { _ in }).next(now: clock()))
        var environment = stubEnvironment
        environment["KI_TEST_SCHLAF"] = "1"
        let runner = DienstRun(name: "bauserver", config: dienst.config, pool: dienst.pool, data: dienst.data,
                               programs: DienstPrograms(searchPaths: programs.searchPaths, environment: environment), clock: clock,
                               environment: ["PATH": "/usr/bin:/bin", "HOME": scratch.root.path], watchInterval: 0.05)
        let outcome = runner.run(claim)
        guard case .built(let built) = outcome else { return XCTFail("\(outcome)") }
        XCTAssertEqual(built.branch, "relaybox/dienst/\(claim.item.tag)")
        XCTAssertGreaterThan(ticks.value * 3, 40, "the clock moved on by more than 40 minutes")

        // every commit since the claim that touched the run file, with the phase it wrote (nil: removed)
        let commits = DienstScratch.git(["--git-dir", remote.path, "rev-list", "--reverse", "--no-merges", "\(headBefore)..relaybox/backlog"],
                                        in: scratch.root).split(separator: "\n").map(String.init)
        var phases: [String?] = []
        for commit in commits {
            let changed = DienstScratch.git(["--git-dir", remote.path, "diff-tree", "--no-commit-id", "--name-only", "-r", commit],
                                            in: scratch.root)
            guard changed.split(separator: "\n").contains(where: { $0 == runFile("bauserver") }) else { continue }
            let shown = Shell.run(executable: AIRunner.findExecutable("git", searchPaths: DienstScratch.searchPaths) ?? "/usr/bin/git",
                                  arguments: ["--git-dir", remote.path, "show", "\(commit):\(runFile("bauserver"))"],
                                  cwd: scratch.root.path, timeout: 30, stdin: .closed)
            guard shown.ok, let object = try? JSONSerialization.jsonObject(with: Data(shown.stdout.utf8)) as? [String: Any] else {
                phases.append(nil)
                continue
            }
            phases.append(object["phase"] as? String)
        }
        XCTAssertGreaterThanOrEqual(phases.count, 4, "\(phases)")
        XCTAssertLessThanOrEqual(phases.count, 7, "at most one commit per change of phase: \(phases)")
        for (before, after) in zip(phases, phases.dropFirst()) {
            XCTAssertNotEqual(before, after, "two commits of the run file without a change of phase: \(phases)")
        }
        XCTAssertEqual(phases.first, "wartet")
        XCTAssertEqual(phases.last, .some(nil), "the run file is gone at the end")
        XCTAssertTrue(DienstScratch.git(["--git-dir", remote.path, "branch", "--list", built.branch], in: scratch.root)
            .contains(built.branch))
    }

    func testCheckWithoutPoolNamesTheRepositoryAndTheBranch() throws {
        let url = try configURL("bauserver")
        let config = try XCTUnwrap(DienstConfig.load(from: url, environment: [:]))
        let lines = DienstCheck.projectsWithoutPool(config, programs: programs, stateDir: scratch.root.appendingPathComponent("state-pruefen"))
        let texts = lines.map(\.text)
        XCTAssertTrue(texts.contains("wetterstation: Zugriff auf das Repo klappt."), texts.joined(separator: "\n"))
        XCTAssertTrue(texts.contains("wetterstation: Das gemeinsame Backlog (Zweig relaybox/backlog) liegt auf dem Server."))
        XCTAssertTrue(texts.contains { $0.contains("sobald er das Backlog beim Start geholt hat") })

        let missing = DienstConfig.parse("NAME=\"bauserver\"\nPOOL=\"\"\nPROJEKTE=\"wetterstation,garten\"\n"
            + "PROJEKT.wetterstation.REPO=\"\(remote.path)\"\nPROJEKT.wetterstation.ZWEIG=\"ein zweig\"\n")
        XCTAssertEqual(DienstWithoutPool.configProblem(project: "garten", config: missing),
                       "Für garten ist keine Repo-Adresse eingetragen (PROJEKT.garten.REPO in dienst.conf).")
        XCTAssertEqual(DienstWithoutPool.configProblem(project: "wetterstation", config: missing),
                       "„ein zweig“ kann kein Zweig sein (PROJEKT.wetterstation.ZWEIG).")
    }
}

/// A counter several threads may count on (the run's clock is asked from the watcher too).
private final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    var value: Int {
        lock.lock()
        defer { lock.unlock() }
        return count
    }

    func next() -> Int {
        lock.lock()
        defer { lock.unlock() }
        count += 1
        return count
    }
}
