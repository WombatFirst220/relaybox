import Foundation
import XCTest
import RelayboxCore
@testable import RelayboxDienst

/// Claim and queue of the dienst (RF-57): both sides of the permission, oldest release first, the waiting time against
/// a person or another dienst, and the daily limit – freely settable (default 10), read anew without a restart.
final class DienstQueueTests: XCTestCase {
    private var scratch: DienstScratch!
    private var now = Date(timeIntervalSince1970: 1_800_000_000)  // 2027-01-15, 08:00 UTC
    private var duringSettle: (() -> Void)?
    private var slept: [TimeInterval] = []
    private let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()

    override func setUpWithError() throws {
        scratch = try DienstScratch()
        let pool = scratch.taskPool()
        try pool.addProject(ProjectEntry(name: "wetterstation"))
        try pool.addProject(ProjectEntry(name: "garten"))
        try pool.updateDienstPermission(project: "wetterstation") {
            $0.allow("bauserver", by: "buero-mac")
            $0.allow("nachtbau", by: "buero-mac")
        }
        try writeLimit(nil)
    }

    override func tearDownWithError() throws {
        scratch = nil
        duringSettle = nil
    }

    private var pool: TaskPool { scratch.taskPool(machine: "bauserver") }

    private func writeLimit(_ value: String?, projects: String = "wetterstation,garten") throws {
        try scratch.writeConfig(scratch.basicConfig(projects: projects, extra: value.map { "LAEUFE_PRO_TAG=\"\($0)\"" } ?? ""))
    }

    private lazy var limit = DienstRunLimit(configURL: scratch.configURL,
                                            initial: DienstConfig.load(from: scratch.configURL, environment: [:])!)
    private lazy var journal = DienstJournal(data: scratch.data, calendar: utc)

    private func queue(_ name: String = "bauserver", projects: [String] = ["wetterstation", "garten"],
                       shared: Bool = false, carried: ((String) -> Void)? = nil,
                       ending: @escaping () -> Bool = { false }) -> DienstQueue {
        DienstQueue(name: name, projects: projects, pool: scratch.taskPool(machine: name), journal: journal, limit: limit,
                    settleSeconds: 30, clock: { [unowned self] in self.now },
                    sleep: { [unowned self] seconds in
                        self.slept.append(seconds)
                        self.now = self.now.addingTimeInterval(seconds)
                        // once per waiting time (it is slept in steps of a second)
                        let hook = self.duringSettle
                        self.duringSettle = nil
                        hook?()
                    },
                    isShared: { _ in shared }, carry: carried ?? { _ in }, ending: ending)
    }

    /// A new item in `project`, released for `dienst` by a person `minutesAgo` minutes ago.
    @discardableResult
    private func released(_ title: String, project: String = "wetterstation", dienst: String = "bauserver",
                          minutesAgo: Double = 10) throws -> WorkItem {
        let person = scratch.taskPool(machine: "buero-mac")
        let item = try person.createItem(project: project, title: title, stage: .ideas)
        let note = ItemNote(date: now.addingTimeInterval(-minutesAgo * 60), machine: "buero-mac", text: DienstMarker.release(dienst: dienst))
        return try XCTUnwrap(try person.update(id: item.id, project: project) { $0.notes.append(note) })
    }

    private func item(_ item: WorkItem) -> WorkItem { pool.loadItem(id: item.id, project: item.project)! }

    private func pauseNotes(_ item: WorkItem) -> [ItemNote] {
        self.item(item).notes.filter { if case .dienst(.pause, _) = $0.kind { return true } else { return false } }
    }

    /// Claims until nothing is left – each claim is then „being built“, so the next call takes the next item.
    private func claimAll(_ queue: DienstQueue, rounds: Int = 20) -> [String] {
        var titles: [String] = []
        for _ in 0..<rounds {
            if let claim = queue.next(now: now) { titles.append(claim.item.title) }
        }
        return titles
    }

    // MARK: Who builds

    func testOnlyTheReleasedDienstClaims() throws {
        let v1 = try released("Regenmesser")
        XCTAssertNil(queue("nachtbau").next(now: now), "released for bauserver only")
        XCTAssertTrue(slept.isEmpty)

        let claim = try XCTUnwrap(queue().next(now: now))
        XCTAssertEqual(claim.item.id, v1.id)
        XCTAssertEqual(claim.drive, .claude, "the builder for all projects")
        XCTAssertEqual(slept, Array(repeating: 1, count: 30), "SETZZEIT_SEK, in steps of a second")
        let after = item(v1)
        XCTAssertEqual(after.stage, .build)
        XCTAssertEqual(DienstState.of(after).phase, .baut("bauserver"))
        let last = after.notes.suffix(2).map(\.text)
        XCTAssertEqual(last, ["[dienst:start:bauserver] Bau gestartet (Claude Code)", "[entwickelt-mit:claude] Sitzung gestartet"])
        XCTAssertEqual(after.notes.suffix(2).map(\.machine), ["bauserver", "bauserver"])
        XCTAssertEqual(after.lastDeveloperDrive, .claude, "the session counts for the cross review")
        let runs = try pool.dienstRuns(project: "wetterstation")
        XCTAssertEqual(runs.map(\.dienst), ["bauserver"])
        XCTAssertEqual(runs.first?.phase, .wartet)
        XCTAssertEqual(runs.first?.buildDrive, "claude")
        XCTAssertEqual(runs.first?.run?.hasSuffix("-\(v1.tag)"), true)
        XCTAssertEqual(journal.runsToday(now: now), 1)
        XCTAssertNil(queue().next(now: now), "one run at a time: the item is being built")
        XCTAssertNil(queue("nachtbau").next(now: now))
    }

    func testAnotherDienstsClaimWins() throws {
        let v1 = try released("Regenmesser")
        try pool.writeDienstRun(DienstRunRecord(itemID: v1.id, dienst: "nachtbau", phase: .wartet), project: "wetterstation")
        XCTAssertNil(queue().next(now: now))
        XCTAssertEqual(try pool.dienstRuns(project: "wetterstation").map(\.dienst), ["nachtbau"])

        // it appears during the waiting time
        let v2 = try released("Windfahne")
        try pool.removeDienstRun(itemID: v1.id, dienst: "nachtbau", project: "wetterstation")
        try pool.updateDienstPermission(project: "wetterstation") { $0.forbid("nachtbau") }
        let q = queue()
        duringSettle = { [unowned self] in
            try? self.pool.writeDienstRun(DienstRunRecord(itemID: v1.id, dienst: "nachtbau", phase: .wartet), project: "wetterstation")
            self.duringSettle = nil
        }
        let claim = try XCTUnwrap(q.next(now: now), "withdraws from V-1 and takes V-2")
        XCTAssertEqual(claim.item.id, v2.id)
        XCTAssertEqual(DienstState.of(item(v1)).phase, .freigegeben("bauserver"), "no note at the withdrawn item")
        XCTAssertEqual(item(v1).notes.count, 1)
    }

    func testPersonStartsDuringTheWaitingTime() throws {
        let v1 = try released("Regenmesser")
        duringSettle = { [unowned self] in
            let person = self.scratch.taskPool(machine: "buero-mac")
            let note = ItemNote(date: self.now, machine: "buero-mac", text: WorkItem.sessionNote(drive: .codex, machine: "buero-mac").text)
            _ = try? person.update(id: v1.id, project: "wetterstation") { $0.notes.append(note) }
        }
        XCTAssertNil(queue().next(now: now))
        let after = item(v1)
        XCTAssertFalse(after.notes.contains { if case .dienst(.start, _) = $0.kind { return true } else { return false } })
        XCTAssertEqual(try pool.dienstRuns(project: "wetterstation"), [], "the claim is withdrawn")
        duringSettle = nil
        XCTAssertNil(queue().next(now: now), "a person builds it – the dienst leaves it")
        XCTAssertEqual(journal.runsToday(now: now), 0)
    }

    /// SIGTERM during the waiting time: the wait ends at once, the claim is withdrawn – no start note, no run counted
    /// for the day, the item stays released for the next start (Stapel-D-Nachprüfung).
    func testTheEndOfTheDienstDuringTheWaitingTimeWithdrawsTheClaim() throws {
        let v1 = try released("Regenmesser")
        let ending = LineBox()
        duringSettle = { ending.add("SIGTERM") }
        XCTAssertNil(queue(ending: { !ending.all.isEmpty }).next(now: now))
        XCTAssertEqual(slept, [1], "the wait ended after the step in which the dienst was ended")
        XCTAssertEqual(try pool.dienstRuns(project: "wetterstation"), [], "the claim is withdrawn")
        XCTAssertEqual(DienstState.of(item(v1)).phase, .freigegeben("bauserver"))
        XCTAssertEqual(item(v1).notes.count, 1, "no start note")
        XCTAssertEqual(item(v1).stage, .ideas)
        XCTAssertEqual(journal.runsToday(now: now), 0)
        // the next start claims it
        XCTAssertEqual(try XCTUnwrap(queue().next(now: now)).item.id, v1.id)
    }

    func testReleaseTakenBackOrStopDuringTheWaitingTime() throws {
        let v1 = try released("Regenmesser")
        duringSettle = { [unowned self] in
            let note = ItemNote(date: self.now, machine: "buero-mac", text: DienstMarker.withdraw(dienst: "bauserver"))
            _ = try? self.scratch.taskPool(machine: "buero-mac").update(id: v1.id, project: "wetterstation") { $0.notes.append(note) }
        }
        XCTAssertNil(queue().next(now: now))
        XCTAssertEqual(try pool.dienstRuns(project: "wetterstation"), [])
        XCTAssertEqual(DienstState.of(item(v1)).phase, .keine)

        let v2 = try released("Windfahne")
        duringSettle = { [unowned self] in
            let note = ItemNote(date: self.now, machine: "buero-mac", text: DienstMarker.stop(dienst: "bauserver"))
            _ = try? self.scratch.taskPool(machine: "buero-mac").update(id: v2.id, project: "wetterstation") { $0.notes.append(note) }
        }
        XCTAssertNil(queue().next(now: now))
        XCTAssertEqual(try pool.dienstRuns(project: "wetterstation"), [])
    }

    func testBothSidesOfThePermission() throws {
        // garten: on the server's list, but the project doesn't allow it
        let g = try released("Beet", project: "garten")
        XCTAssertNil(queue().next(now: now))
        XCTAssertEqual(item(g).notes.count, 1, "untouched")
        XCTAssertFalse(FileManager.default.fileExists(atPath: scratch.pool.appendingPathComponent("projects/garten/dienst-laeufe").path))
        // wetterstation: allowed by the project, but not on the server's list
        try released("Regenmesser")
        XCTAssertNil(queue(projects: ["garten"]).next(now: now))
        XCTAssertTrue(slept.isEmpty)
        XCTAssertEqual(try pool.dienstRuns(project: "wetterstation"), [])
    }

    func testOldestReleaseFirst() throws {
        try released("zweite", minutesAgo: 20)
        try released("dritte", minutesAgo: 5)
        try released("erste", minutesAgo: 30)
        try pool.updateDienstPermission(project: "garten") { $0.allow("bauserver", by: "buero-mac") }
        try released("im Garten", project: "garten", minutesAgo: 25)
        XCTAssertEqual(claimAll(queue()), ["erste", "im Garten", "zweite", "dritte"])
    }

    func testABuilderThatCantBuildHereGetsAnErrorNote() throws {
        try pool.updateDienstPermission(project: "wetterstation") { $0.buildDrive = "copilot" }
        let v1 = try released("Regenmesser")
        XCTAssertNil(queue().next(now: now))
        let note = try XCTUnwrap(item(v1).notes.last)
        XCTAssertEqual(note.text, "[dienst:fehler:bauserver] GitHub Copilot kann der Dienst nicht einsetzen – der Hersteller des Modells ist nicht erkennbar.")
        XCTAssertEqual(journal.runsToday(now: now), 0)
        XCTAssertNil(queue().next(now: now), "no loop: the item now says „Fehler“")
        XCTAssertEqual(item(v1).notes.count, 2)

        try pool.updateDienstPermission(project: "wetterstation") { $0.buildDrive = "codex" }
        let v2 = try released("Windfahne")
        XCTAssertEqual(queue().next(now: now)?.drive, .codex, "dienst.json › bauen first")
        XCTAssertEqual(item(v2).notes.last?.text, "[entwickelt-mit:codex] Sitzung gestartet")
    }

    func testSharedBacklogCarriesInsteadOfWaiting() throws {
        try released("Regenmesser")
        var carried: [String] = []
        let claim = queue(shared: true, carried: { carried.append($0) }).next(now: now)
        XCTAssertNotNil(claim)
        XCTAssertTrue(slept.isEmpty, "no waiting time on a shared backlog")
        XCTAssertEqual(carried, ["wetterstation", "wetterstation", "wetterstation"], "before, after the claim, after the notes")
    }

    // MARK: Daily limit

    func testLimitTwoThreeReleasesTwoRunsOnePauseNote() throws {
        try writeLimit("2")
        let first = try released("eins", minutesAgo: 30)
        try released("zwei", minutesAgo: 20)
        let third = try released("drei", minutesAgo: 10)
        XCTAssertEqual(claimAll(queue(), rounds: 12), ["eins", "zwei"], "two runs, then ten rounds without one")
        let pauses = pauseNotes(third)
        XCTAssertEqual(pauses.map(\.text), ["[dienst:pause:bauserver] Heute sind schon 2 Läufe gelaufen – weiter geht es morgen."])
        XCTAssertEqual(DienstState.of(item(third)).phase, .freigegeben("bauserver"), "the release stays")
        XCTAssertNotNil(DienstState.of(item(third)).pausedNote)
        XCTAssertTrue(pauseNotes(first).isEmpty)

        now = now.addingTimeInterval(24 * 60 * 60)
        XCTAssertEqual(claimAll(queue(), rounds: 3), ["drei"], "the next day without a new release")
        XCTAssertEqual(journal.runsToday(now: now), 1)
    }

    func testZeroIsNoLimit() throws {
        try writeLimit("0")
        for n in 1...12 { try released("Vorhaben \(n)", minutesAgo: Double(100 - n)) }
        XCTAssertEqual(claimAll(queue(), rounds: 15).count, 12)
    }

    func testMissingOrInvalidLineIsTen() throws {
        for value in [nil, "abc"] as [String?] {
            try setUpWithError()
            limit = DienstRunLimit(configURL: scratch.configURL, initial: DienstConfig.load(from: scratch.configURL, environment: [:])!)
            journal = DienstJournal(data: scratch.data, calendar: utc)
            try writeLimit(value)
            for n in 1...11 { try released("Vorhaben \(n)", minutesAgo: Double(100 - n)) }
            XCTAssertEqual(claimAll(queue(), rounds: 13).count, 10, value ?? "missing")
        }
        try writeLimit("250")
        XCTAssertEqual(limit.current().limit, 250)
    }

    func testLimitChangedWhileRunning() throws {
        try writeLimit("2")
        try released("eins", minutesAgo: 40)
        try released("zwei", minutesAgo: 30)
        let third = try released("drei", minutesAgo: 20)
        try released("vier", minutesAgo: 10)
        let q = queue()
        XCTAssertEqual(claimAll(q, rounds: 4), ["eins", "zwei"])
        XCTAssertEqual(pauseNotes(third).count, 1)

        // raised from 2 to 3 – no restart, no new release
        try writeLimit("3")
        XCTAssertEqual(claimAll(q, rounds: 3), ["drei"])
        XCTAssertEqual(pauseNotes(third).count, 1, "the pause note stays as history")
        // the next item gets a note with the new number
        XCTAssertEqual(pauseNotes(pool.loadItems(project: "wetterstation").first { $0.title == "vier" }!).map(\.text),
                       ["[dienst:pause:bauserver] Heute sind schon 3 Läufe gelaufen – weiter geht es morgen."])

        // lifted
        try writeLimit("0")
        try released("fünf", minutesAgo: 5)
        XCTAssertEqual(claimAll(q, rounds: 3), ["vier", "fünf"])
        XCTAssertEqual(journal.runsToday(now: now), 5)
    }

    func testLimitLoweredBelowTodaysRuns() throws {
        try writeLimit("5")
        try released("eins", minutesAgo: 40)
        try released("zwei", minutesAgo: 30)
        let q = queue()
        XCTAssertEqual(claimAll(q, rounds: 2), ["eins", "zwei"])
        let third = try released("drei", minutesAgo: 20)
        try released("vier", minutesAgo: 10)
        try writeLimit("1")
        XCTAssertEqual(claimAll(q, rounds: 5), [])
        XCTAssertEqual(pauseNotes(third).map(\.text), ["[dienst:pause:bauserver] Heute sind schon 2 Läufe gelaufen – weiter geht es morgen."])
        XCTAssertEqual(pool.loadItems(project: "wetterstation").flatMap { pauseNotes($0) }.count, 1, "exactly one pause note")
    }

    func testCounterInLaeufeAndStatusJson() throws {
        try writeLimit("2")
        try released("eins", minutesAgo: 30)
        try released("zwei", minutesAgo: 20)
        try released("drei", minutesAgo: 10)
        let daemon = try DienstDaemon.prepare(configURL: scratch.configURL,
                                              config: DienstConfig.load(from: scratch.configURL, environment: [:])!,
                                              programs: scratch.programs, stateDir: scratch.state, now: now).get()
        defer { daemon.stop() }
        func check(_ today: Int, _ perDay: Int, waiting: Int, file: StaticString = #filePath, line: UInt = #line) throws {
            daemon.heartbeat(now: now)
            let status = try XCTUnwrap(try pool.dienstStatuses().first, file: file, line: line)
            XCTAssertEqual(status.runsToday, today, file: file, line: line)
            XCTAssertEqual(status.runsPerDay, perDay, file: file, line: line)
            XCTAssertEqual(status.waiting, waiting, file: file, line: line)
            scratch.run("laeufe", now: now)
            let words = perDay == 0 ? "keine Grenze" : "höchstens \(perDay)"
            XCTAssertEqual(scratch.lines.first, "Läufe je Tag: \(words) (heute begonnen: \(today)).", file: file, line: line)
            scratch.run("status", now: now)
            XCTAssertTrue(scratch.output.contains("Läufe je Tag: \(words) (heute begonnen: \(today))."), scratch.output,
                          file: file, line: line)
        }
        let q = DienstQueue(name: "bauserver", projects: ["wetterstation"], pool: daemon.pool, journal: daemon.journal,
                            limit: daemon.limit, settleSeconds: 0, clock: { [unowned self] in self.now }, sleep: { _ in })
        try check(0, 2, waiting: 3)
        XCTAssertNotNil(q.next(now: now))
        try check(1, 2, waiting: 2)
        XCTAssertNotNil(q.next(now: now))
        XCTAssertNil(q.next(now: now))
        try check(2, 2, waiting: 1)
        XCTAssertEqual(scratch.run("laeufe", "0", now: now), 0)
        try check(2, 0, waiting: 1)
        XCTAssertNotNil(q.next(now: now))
        try check(3, 0, waiting: 0)
    }
}
