import Foundation
import XCTest
@testable import RelayboxCore

/// What rb, the cockpit and the app show and do about the Relaybox-Dienst (RF-63): badges, sentences, the list of
/// `rb dienst`, releasing/taking back/stopping, and setting the dienst's AI of a role.
final class DienstOverviewTests: XCTestCase {
    private var tmp: URL!
    private let env = TestEnvironment()
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    override func setUpWithError() throws {
        tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("relaybox-dienst-overview-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp.appendingPathComponent("pool"), withIntermediateDirectories: true)
        env.isolateState(at: tmp.appendingPathComponent("state-from-env"))
    }

    override func tearDownWithError() throws {
        env.restore()
        PoolFile.resetReaderForTests()
        try? FileManager.default.removeItem(at: tmp)
    }

    private var pool: TaskPool {
        TaskPool(poolPath: tmp.appendingPathComponent("pool").path, machineName: "buero-mac", stateDir: tmp.appendingPathComponent("state"))
    }

    private func item(_ texts: [String], stage: Stage = .ideas) -> WorkItem {
        WorkItem(number: 12, project: "wetterstation", title: "Messwerte glätten", stage: stage,
                 notes: texts.enumerated().map { ItemNote(date: now.addingTimeInterval(TimeInterval($0.offset)), machine: "bauserver", text: $0.element) })
    }

    // MARK: Badges and sentences

    func testBadgeIsAPureFunctionOfTheState() {
        let cases: [([String], DienstBadge?)] = [
            ([], nil),
            ([DienstMarker.release(dienst: "bauserver")], .released(dienst: "bauserver")),
            ([DienstMarker.release(dienst: "bauserver"), DienstMarker.paused(dienst: "bauserver", runsToday: 10)],
             .released(dienst: "bauserver")),
            ([DienstMarker.release(dienst: "bauserver"), DienstMarker.withdraw(dienst: "bauserver")], nil),
            ([DienstMarker.release(dienst: "bauserver"), DienstMarker.start(dienst: "bauserver", drive: .claude)],
             .building(dienst: "bauserver")),
            ([DienstMarker.start(dienst: "bauserver", drive: .claude), DienstMarker.failed(dienst: "bauserver", sentence: "Kaputt.")],
             .failed(dienst: "bauserver")),
            ([DienstMarker.start(dienst: "bauserver", drive: .claude),
              DienstMarker.finished(dienst: "bauserver", branch: "relaybox/dienst/V-12", proposal: nil)], nil),
            ([DienstMarker.start(dienst: "bauserver", drive: .claude), DienstMarker.cancelled(dienst: "bauserver")], nil),
        ]
        for (texts, badge) in cases {
            XCTAssertEqual(DienstState.of(item(texts)).badge, badge, "\(texts)")
        }
        XCTAssertEqual(DienstBadge.released(dienst: "bauserver").text, "freigegeben")
        XCTAssertEqual(DienstBadge.building(dienst: "bauserver").text, "Dienst baut")
        XCTAssertEqual(DienstBadge.failed(dienst: "bauserver").text, "Dienst: Fehler")
        XCTAssertEqual(DienstBadge.released(dienst: "bauserver").label, "Zum Bauen freigegeben")
        XCTAssertEqual(DienstBadge.building(dienst: "bauserver").label, "Wird von „bauserver“ gebaut")
        XCTAssertEqual(DienstBadge.failed(dienst: "bauserver").label, "Fehler beim Bauen")
        XCTAssertEqual(DienstBadge.failed(dienst: "bauserver").accessibilityLabel, "Fehler beim Bauen auf „bauserver“")
    }

    func testSummaryAndStartQuestion() {
        let released = DienstState.of(item([DienstMarker.release(dienst: "bauserver")]))
        XCTAssertEqual(released.summary, "Zum Bauen freigegeben für „bauserver“")
        XCTAssertNil(released.startAnywayQuestion(tag: "V-12"))
        let paused = DienstState.of(item([DienstMarker.release(dienst: "bauserver"), DienstMarker.paused(dienst: "bauserver", runsToday: 3)]))
        XCTAssertEqual(paused.summary, "Zum Bauen freigegeben für „bauserver“ – heute nicht mehr (Tagesgrenze)")
        let building = DienstState.of(item([DienstMarker.start(dienst: "bauserver", drive: .codex), DienstMarker.stop(dienst: "bauserver")]))
        XCTAssertEqual(building.summary, "Wird von „bauserver“ gebaut – Abbruch angefordert")
        XCTAssertEqual(building.startAnywayQuestion(tag: "V-12"), "V-12 wird gerade von „bauserver“ gebaut. Trotzdem hier starten?")
        let done = DienstState.of(item([DienstMarker.finished(dienst: "bauserver", branch: "relaybox/dienst/V-12",
                                                               proposal: "https://example.org/pull/7")]))
        XCTAssertEqual(done.summary, "Fertig gebaut von „bauserver“ – Vorschlag zum Übernehmen: https://example.org/pull/7")
        let failed = DienstState.of(item([DienstMarker.failed(dienst: "bauserver", sentence: "Claude Code ist nicht angemeldet.")]))
        XCTAssertEqual(failed.summary, "Fehler beim Bauen auf „bauserver“: Claude Code ist nicht angemeldet.")
        XCTAssertNil(DienstState.of(item([])).summary)
    }

    // MARK: The list of `rb dienst`

    private var utc: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }

    func testStatusLines() {
        let ready = DienstStatus(name: "bauserver", heartbeat: now.addingTimeInterval(-60), runsToday: 3, runsPerDay: 10)
        XCTAssertEqual(ready.line(now: now, calendar: utc), "bauserver · bereit · heute 3 von 10 Läufen")
        let building = DienstStatus(name: "bauserver", heartbeat: now.addingTimeInterval(-60),
                                    running: .init(project: "wetterstation", item: "ID-1", phase: "bauen"), runsToday: 3, runsPerDay: 10)
        XCTAssertEqual(building.line(now: now, itemTag: "V-12", phaseSince: now.addingTimeInterval(-12 * 60), calendar: utc),
                       "bauserver · baut V-12 (wetterstation) seit 12 Minuten · heute 3 von 10 Läufen")
        XCTAssertEqual(building.line(now: now, calendar: utc), "bauserver · baut ID-1 (wetterstation) · heute 3 von 10 Läufen")
        var reviewing = building
        reviewing.running?.phase = "pruefen"
        reviewing.runsPerDay = 0
        XCTAssertEqual(reviewing.line(now: now, itemTag: "V-12", calendar: utc),
                       "bauserver · prüft V-12 (wetterstation) · heute 3 Läufe (keine Grenze)")
        var oneRun = ready
        oneRun.runsToday = 1
        oneRun.runsPerDay = 0
        XCTAssertEqual(oneRun.runsText, "heute 1 Lauf (keine Grenze)")
        var unknownLimit = ready
        unknownLimit.runsPerDay = nil
        XCTAssertEqual(unknownLimit.line(now: now, calendar: utc), "bauserver · bereit")

        // 1_800_000_000 is 2027-01-15 08:00 UTC
        let silent = DienstStatus(name: "bauserver", heartbeat: now.addingTimeInterval(-3600), runsPerDay: 10)
        XCTAssertEqual(silent.line(now: now, calendar: utc), "bauserver · meldet sich nicht mehr (zuletzt 07:00)")
        XCTAssertEqual(silent.silentNotice(now: now, calendar: utc), "„bauserver“ meldet sich nicht mehr (zuletzt 07:00).")
        let older = DienstStatus(name: "bauserver", heartbeat: now.addingTimeInterval(-26 * 3600))
        XCTAssertEqual(older.line(now: now, calendar: utc), "bauserver · meldet sich nicht mehr (zuletzt 14.01. 06:00)")
        XCTAssertEqual(DienstStatus(name: "bauserver").line(now: now), "bauserver · hat sich noch nicht gemeldet")
        XCTAssertNil(ready.silentNotice(now: now))
        XCTAssertEqual(DienstStatus(name: "bauserver", readProblem: "kein gültiges JSON").line(now: now),
                       "bauserver · Status nicht lesbar (kein gültiges JSON)")
    }

    func testPhaseTexts() {
        func record(_ phase: DienstRunRecord.Phase?, since: Date? = nil) -> DienstRunRecord {
            DienstRunRecord(itemID: "ID-1", dienst: "bauserver", phase: phase, since: since)
        }
        XCTAssertEqual(record(.bauen, since: now.addingTimeInterval(-12 * 60)).phaseText(now: now), "baut seit 12 Minuten")
        XCTAssertEqual(record(.bauen, since: now.addingTimeInterval(-60)).phaseText(now: now), "baut seit 1 Minute")
        XCTAssertEqual(record(.bauen, since: now).phaseText(now: now), "baut seit weniger als einer Minute")
        XCTAssertEqual(record(.pruefen).phaseText(now: now), "wird geprüft")
        XCTAssertEqual(record(.wartet).phaseText(now: now), "beginnt gleich")
        XCTAssertEqual(record(nil).phaseText(now: now), "läuft")
    }

    // MARK: Releasing, taking back, stopping

    private func permission(allowing names: [String]) -> DienstPermission {
        var p = DienstPermission()
        for name in names { p.allow(name, by: "buero-mac", at: now) }
        return p
    }

    func testTargetOfARelease() {
        XCTAssertEqual(DienstActions.target(permission: permission(allowing: []), named: nil, project: "wetterstation", tag: "V-12"),
                       .failure(DienstSentence("Für wetterstation ist kein Relaybox-Dienst erlaubt. Erlauben: rb dienst erlauben <Name>")))
        XCTAssertEqual(DienstActions.target(permission: permission(allowing: ["bauserver"]), named: nil, project: "wetterstation", tag: "V-12"),
                       .success("bauserver"))
        XCTAssertEqual(DienstActions.target(permission: permission(allowing: ["bauserver", "nachtbau"]), named: nil,
                                            project: "wetterstation", tag: "V-12"),
                       .failure(DienstSentence("Für wetterstation sind mehrere Dienste erlaubt (bauserver, nachtbau). "
                           + "Bitte einen nennen: rb freigeben V-12 --dienst <Name>")))
        XCTAssertEqual(DienstActions.target(permission: permission(allowing: ["bauserver", "nachtbau"]), named: "nachtbau",
                                            project: "wetterstation", tag: "V-12"), .success("nachtbau"))
        XCTAssertEqual(DienstActions.target(permission: permission(allowing: ["bauserver"]), named: "fremd", project: "wetterstation", tag: "V-12"),
                       .failure(DienstSentence("Für wetterstation ist „fremd“ nicht erlaubt. Erlauben: rb dienst erlauben fremd")))
    }

    func testWhatFitsWhichState() {
        let open = item([])
        let released = item([DienstMarker.release(dienst: "bauserver")])
        let building = item([DienstMarker.start(dienst: "bauserver", drive: .claude)])
        let stopping = item([DienstMarker.start(dienst: "bauserver", drive: .claude), DienstMarker.stop(dienst: "bauserver")])
        let release = DienstItemAction.release(dienst: "bauserver")
        XCTAssertNil(DienstActions.problem(release, item: open))
        XCTAssertNil(DienstActions.problem(release, item: item([DienstMarker.failed(dienst: "bauserver", sentence: "x")])))
        XCTAssertEqual(DienstActions.problem(release, item: released), "V-12 ist schon zum Bauen freigegeben für „bauserver“.")
        XCTAssertEqual(DienstActions.problem(release, item: building), "V-12 wird gerade von „bauserver“ gebaut.")
        XCTAssertEqual(DienstActions.problem(release, item: item([], stage: .done)), "V-12 ist schon fertig.")
        XCTAssertNil(DienstActions.problem(.withdraw, item: released))
        XCTAssertEqual(DienstActions.problem(.withdraw, item: open), "V-12 ist nicht zum Bauen freigegeben.")
        XCTAssertEqual(DienstActions.problem(.withdraw, item: building), "V-12 wird schon gebaut – abbrechen: rb dienst abbrechen V-12")
        XCTAssertNil(DienstActions.problem(.stop, item: building))
        XCTAssertEqual(DienstActions.problem(.stop, item: stopping), "Der Abbruch von V-12 ist schon angefordert.")
        XCTAssertEqual(DienstActions.problem(.stop, item: released),
                       "V-12 wird noch nicht gebaut – Freigabe zurücknehmen: rb freigeben V-12 --zurueck")
        XCTAssertEqual(DienstActions.problem(.stop, item: open), "V-12 wird gerade nicht vom Relaybox-Dienst gebaut.")
        XCTAssertTrue(DienstActions.canRelease(open))
        XCTAssertFalse(DienstActions.canRelease(released))
        XCTAssertEqual(DienstActions.doneText(release, tag: "V-12", dienst: "bauserver"), "V-12 ist zum Bauen freigegeben für „bauserver“.")
        XCTAssertEqual(DienstActions.doneText(.stop, tag: "V-12", dienst: "bauserver"),
                       "Abbruch von V-12 ist angefordert – „bauserver“ sichert den Zwischenstand.")
    }

    /// The web page of a dienst: only its own release or build, and no `rb` commands in the sentences.
    func testOnlyForOneDienstAndWithoutCommands() {
        let released = item([DienstMarker.release(dienst: "nachtbau")])
        let building = item([DienstMarker.start(dienst: "nachtbau", drive: .claude)])
        XCTAssertEqual(DienstActions.problem(.withdraw, item: released, onlyFor: "bauserver"),
                       "V-12 ist für „nachtbau“ zum Bauen freigegeben, nicht für „bauserver“.")
        XCTAssertNil(DienstActions.problem(.withdraw, item: released, onlyFor: "nachtbau"))
        XCTAssertEqual(DienstActions.problem(.stop, item: building, onlyFor: "bauserver"),
                       "V-12 wird von „nachtbau“ gebaut, nicht von „bauserver“.")
        XCTAssertNil(DienstActions.problem(.stop, item: building, onlyFor: "nachtbau"))
        XCTAssertEqual(DienstActions.problem(.withdraw, item: building, commands: false), "V-12 wird schon gebaut.")
        XCTAssertEqual(DienstActions.problem(.stop, item: released, commands: false), "V-12 wird noch nicht gebaut.")
    }

    func testActionsWriteOnlyTheMarkerAndNeverTheStage() throws {
        let person = pool
        try person.addProject(ProjectEntry(name: "wetterstation"))
        let created = try person.createItem(project: "wetterstation", title: "Regenmesser", stage: .ideas)

        let released = try XCTUnwrap(try person.applyDienstAction(.release(dienst: "bauserver"), id: created.id,
                                                                    project: "wetterstation", machine: "buero-mac"))
        XCTAssertEqual(released.dienst, "bauserver")
        XCTAssertEqual(released.item.stage, .ideas, "releasing never changes the stage")
        XCTAssertEqual(released.item.notes.last?.text, "[dienst:freigabe:bauserver] Zum Bauen freigegeben")
        XCTAssertEqual(released.item.notes.last?.machine, "buero-mac")
        XCTAssertThrowsError(try person.applyDienstAction(.release(dienst: "bauserver"), id: created.id, project: "wetterstation",
                                                          machine: "buero-mac")) { error in
            XCTAssertEqual(error as? DienstSentence, DienstSentence("V-1 ist schon zum Bauen freigegeben für „bauserver“."))
        }
        XCTAssertThrowsError(try person.applyDienstAction(.stop, id: created.id, project: "wetterstation", machine: "buero-mac"))

        let withdrawn = try XCTUnwrap(try person.applyDienstAction(.withdraw, id: created.id, project: "wetterstation", machine: "buero-mac"))
        XCTAssertEqual(withdrawn.item.notes.last?.text, "[dienst:zurueck:bauserver] Freigabe zurückgenommen")
        XCTAssertEqual(DienstState.of(withdrawn.item).phase, .keine)

        // the dienst started: only a stop fits, and it names the dienst that builds
        _ = try person.update(id: created.id, project: "wetterstation") {
            $0.notes.append(ItemNote(machine: "nachtbau", text: DienstMarker.start(dienst: "nachtbau", drive: .codex)))
        }
        let stopped = try XCTUnwrap(try person.applyDienstAction(.stop, id: created.id, project: "wetterstation", machine: "buero-mac"))
        XCTAssertEqual(stopped.dienst, "nachtbau")
        XCTAssertEqual(stopped.item.notes.last?.text, "[dienst:stopp:nachtbau] Abbruch angefordert")
        XCTAssertTrue(DienstState.of(stopped.item).stopRequested)
        XCTAssertEqual(stopped.item.stage, .ideas)

        XCTAssertNil(try person.applyDienstAction(.stop, id: "gibt-es-nicht", project: "wetterstation", machine: "buero-mac"))
    }

    // MARK: Setting the dienst's AI of a role

    func testSettingTheBuilderChecksItsLocks() {
        var p = DienstPermission()
        XCTAssertEqual(p.setDrive(.bauen, to: "codex", projectBuild: .claude), .success(DienstDriveChange(drive: .codex)))
        XCTAssertEqual(p.buildDrive, "codex")
        XCTAssertEqual(p.setDrive(.bauen, to: "copilot", projectBuild: nil),
                       .failure(DienstSentence("GitHub Copilot kann der Dienst nicht einsetzen – der Hersteller des Modells ist nicht erkennbar.")))
        XCTAssertEqual(p.setDrive(.bauen, to: "claude-design", projectBuild: nil), .failure(DienstSentence(DienstChoice.claudeDesignNever)))
        XCTAssertEqual(p.setDrive(.bauen, to: "quatsch", projectBuild: nil),
                       .failure(DienstSentence("Unbekannte KI „quatsch“. Erlaubt: claude, codex, agy, copilot, standard.")))
        XCTAssertEqual(p.buildDrive, "codex", "a refusal changes nothing")
        XCTAssertEqual(p.setDrive(.bauen, to: "standard", projectBuild: nil), .success(DienstDriveChange(drive: nil)))
        XCTAssertNil(p.buildDrive)
        XCTAssertEqual(p.setDrive(.planen, to: "codex", projectBuild: nil),
                       .failure(DienstSentence("Für den Dienst gibt es nur die Rollen bauen, pruefen und doku.")))
    }

    func testSettingTheDocumentingAIOfTheDienst() throws {
        var p = DienstPermission()
        XCTAssertEqual(p.setDrive(.doku, to: "agy", projectBuild: .claude), .success(DienstDriveChange(drive: .agy)))
        XCTAssertEqual(p.documentDrive, "agy")
        XCTAssertEqual(p.setDrive(.doku, to: "claude", projectBuild: .claude), .success(DienstDriveChange(drive: .claude)),
                       "documenting knows no vendor rule")
        XCTAssertEqual(p.setDrive(.doku, to: "copilot", projectBuild: nil),
                       .failure(DienstSentence(DriveRules.documentProblem(.copilot) ?? "")))
        XCTAssertEqual(p.setDrive(.doku, to: "claude-design", projectBuild: nil), .failure(DienstSentence(DienstChoice.claudeDesignNever)))
        XCTAssertEqual(p.documentDrive, "claude")
        XCTAssertEqual(p.setDrive(.doku, to: "standard", projectBuild: nil), .success(DienstDriveChange(drive: nil)))
        XCTAssertNil(p.documentDrive)
        XCTAssertEqual(DienstChoice.driveSaved(project: "wetterstation", role: .doku, drive: .agy),
                       "wetterstation: Der Dienst dokumentiert mit Antigravity (Gemini).")
        XCTAssertEqual(DienstChoice.modelSaved(dienste: ["bauserver"], role: .doku, project: "wetterstation", model: ModelName("haiku")),
                       "Gespeichert: bauserver dokumentiert wetterstation mit dem Modell „haiku“.")
        XCTAssertEqual(DienstChoice.documentSaved(project: "wetterstation", on: true),
                       "wetterstation: Der Dienst schreibt nach bestandener Prüfung die Doku.")
        XCTAssertEqual(DienstChoice.documentSaved(project: "wetterstation", on: false), "wetterstation: Der Dienst schreibt keine Doku.")
    }

    func testTheDocumentSwitchAndAIInDienstJson() throws {
        var p = try DienstPermission(data: Data(#"{"version": 1, "eigenes": 7, "bauen": "codex"}"#.utf8))
        XCTAssertTrue(p.documentEnabled, "on unless switched off")
        XCTAssertNil(p.documentDriveKind)
        p.documentEnabled = false
        p.documentDrive = "agy"
        let raw = try XCTUnwrap(try JSONSerialization.jsonObject(with: p.encoded()) as? [String: Any])
        XCTAssertEqual(raw["doku"] as? Bool, false)
        XCTAssertEqual(raw["dokumentieren"] as? String, "agy")
        XCTAssertEqual(raw["eigenes"] as? Int, 7, "unknown keys stay")
        XCTAssertEqual(raw["bauen"] as? String, "codex")
        let again = try DienstPermission(data: p.encoded())
        XCTAssertFalse(again.documentEnabled)
        XCTAssertEqual(again.documentDriveKind, .agy)
        XCTAssertEqual(again, p)
        // nothing changed: neither key is written
        let untouched = try DienstPermission(data: Data(#"{"version": 1}"#.utf8))
        let plain = try XCTUnwrap(try JSONSerialization.jsonObject(with: untouched.encoded()) as? [String: Any])
        XCTAssertNil(plain["doku"])
        XCTAssertNil(plain["dokumentieren"])
    }

    func testWhoDocumentsInTheDienst() throws {
        let pool = EffectiveDrives(project: "wetterstation", config: CLIDriveConfig(develop: .claude, document: .codex), sources: [.doku: .global])
        var p = DienstPermission()
        var resolved = DienstChoice.resolve(project: "wetterstation", permission: p, poolDrives: pool)
        XCTAssertEqual(resolved.document, .success(.codex))
        p.documentDrive = "agy"
        resolved = DienstChoice.resolve(project: "wetterstation", permission: p, poolDrives: pool)
        XCTAssertEqual(resolved.document, .success(.agy))
        XCTAssertEqual(resolved.sources[.doku], .dienst)
        p.documentDrive = "copilot"
        XCTAssertEqual(DienstChoice.resolve(project: "wetterstation", permission: p, poolDrives: pool).document,
                       .failure(DienstSentence(DriveRules.documentProblem(.copilot) ?? "")))
        p.documentDrive = "quatsch"
        XCTAssertEqual(DienstChoice.resolve(project: "wetterstation", permission: p, poolDrives: nil).document,
                       .failure(DienstChoice.invalidDrive(.doku, project: "wetterstation")))
    }

    func testReviewerOfTheBuildersVendorIsRefused() {
        var p = DienstPermission()
        _ = p.setDrive(.bauen, to: "claude", projectBuild: nil)
        XCTAssertEqual(p.setDrive(.pruefen, to: "claude", projectBuild: .codex),
                       .failure(DienstSentence("Prüfen muss eine KI eines anderen Herstellers als Claude Code sein.")),
                       "the dienst's own builder counts first")
        XCTAssertNil(p.reviewDrive)
        XCTAssertEqual(p.setDrive(.pruefen, to: "codex", projectBuild: .codex), .success(DienstDriveChange(drive: .codex)))
        XCTAssertEqual(p.setDrive(.pruefen, to: "copilot", projectBuild: nil), .failure(DienstSentence(DriveRules.copilotCannotReview)))

        // without a builder of its own the project's builder counts
        var q = DienstPermission()
        XCTAssertEqual(q.setDrive(.pruefen, to: "codex", projectBuild: .codex),
                       .failure(DienstSentence("Prüfen muss eine KI eines anderen Herstellers als ChatGPT (Codex) sein.")))
        XCTAssertEqual(q.setDrive(.pruefen, to: "agy", projectBuild: .codex), .success(DienstDriveChange(drive: .agy)))
        XCTAssertEqual(q.setDrive(.pruefen, to: "standard", projectBuild: .codex), .success(DienstDriveChange(drive: nil)))
        XCTAssertNil(q.reviewDrive)
    }

    func testNewBuilderSwitchesAReviewerOfItsVendor() throws {
        var p = try DienstPermission(data: Data(#"{"version":1,"pruefen":"agy","zukunft":{"a":1},"dienste":{}}"#.utf8))
        let change = try p.setDrive(.bauen, to: "agy", projectBuild: nil).get()
        XCTAssertEqual(change.drive, .agy)
        XCTAssertEqual(change.switchedReviewer?.old, .agy)
        XCTAssertEqual(change.switchedReviewer?.new, .codex)
        XCTAssertEqual(p.reviewDrive, "codex")
        let written = try XCTUnwrap(try JSONSerialization.jsonObject(with: p.encoded()) as? [String: Any])
        XCTAssertEqual(written["bauen"] as? String, "agy")
        XCTAssertEqual(written["pruefen"] as? String, "codex")
        XCTAssertEqual((written["zukunft"] as? [String: Int])?["a"], 1, "unknown keys stay")
        XCTAssertEqual(DienstChoice.reviewerSwitched(from: .agy, to: .codex, build: .agy),
                       "Prüfen im Dienst auf ChatGPT (Codex) umgestellt – Antigravity (Gemini) darf Arbeit von Antigravity (Gemini) nicht prüfen.")
    }

    func testAnswers() {
        XCTAssertEqual(DienstChoice.driveSaved(project: "wetterstation", role: .bauen, drive: .claude),
                       "wetterstation: Der Dienst baut mit Claude Code.")
        XCTAssertEqual(DienstChoice.driveSaved(project: "wetterstation", role: .pruefen, drive: .codex),
                       "wetterstation: Der Dienst prüft mit ChatGPT (Codex).")
        XCTAssertEqual(DienstChoice.driveSaved(project: "wetterstation", role: .bauen, drive: nil),
                       "wetterstation: Der Dienst nimmt die KI, die in rb antriebe für wetterstation gilt.")
        XCTAssertEqual(DienstChoice.modelSaved(dienste: ["bauserver"], role: .bauen, project: "wetterstation", model: ModelName("opus")),
                       "Gespeichert: bauserver baut wetterstation mit dem Modell „opus“.")
        XCTAssertEqual(DienstChoice.modelSaved(dienste: ["bauserver", "nachtbau"], role: .pruefen, project: "wetterstation", model: nil),
                       "Gespeichert: bauserver und nachtbau prüfen wetterstation mit dem Modell, das in rb antriebe für wetterstation gilt.")
        XCTAssertEqual(DienstChoice.modelSaved(dienste: [], role: .bauen, project: "wetterstation", model: ModelName("opus")),
                       "Gespeichert: Der Dienst baut wetterstation mit dem Modell „opus“.")
    }

    func testOriginTexts() {
        XCTAssertEqual(DienstDriveSource.dienst.text(project: "wetterstation"), "für den Dienst eingestellt")
        XCTAssertEqual(DienstDriveSource.pool(.global).text(project: "wetterstation"), "aus den KI-Rollen von wetterstation")
        XCTAssertEqual(DienstChoice.line(role: .bauen, drive: .claude, model: ModelName("opus")), "Bauen: Claude Code · Modell opus")
    }

    // MARK: rb status

    func testStatusWords() {
        XCTAssertNil(StatusRow.dienstWords([item([])]))
        let items = [
            item([DienstMarker.start(dienst: "bauserver", drive: .claude)]),
            item([DienstMarker.release(dienst: "bauserver")]),
            item([DienstMarker.release(dienst: "bauserver")]),
            item([DienstMarker.failed(dienst: "bauserver", sentence: "x")]),
            item([DienstMarker.release(dienst: "bauserver")], stage: .done),
        ]
        XCTAssertEqual(StatusRow.dienstWords(items), "Dienst baut, 2 freigegeben, 1 Fehler beim Bauen")
    }
}
