import XCTest
@testable import RelayboxCore

/// The markers of the Relaybox-Dienst and the state they add up to (`DienstMarker`, `NoteKind.dienst`, `DienstState`,
/// RF-51).
final class DienstStateTests: XCTestCase {
    private func note(_ text: String, at seconds: TimeInterval = 0) -> ItemNote {
        ItemNote(date: Date(timeIntervalSince1970: 1_800_000_000 + seconds), machine: "bauserver", text: text)
    }

    private func item(_ texts: [String]) -> WorkItem {
        WorkItem(number: 12, project: "wetterstation", title: "Messwerte glätten", stage: .build,
                 notes: texts.enumerated().map { note($0.element, at: TimeInterval($0.offset)) })
    }

    // MARK: Marker ↔ NoteKind ↔ displayText

    func testEveryMarkerHasItsKindAndEverydayText() {
        let cases: [(text: String, event: DienstEvent, display: String)] = [
            (DienstMarker.release(dienst: "bauserver"), .freigabe, "Zum Bauen freigegeben für bauserver"),
            (DienstMarker.withdraw(dienst: "bauserver"), .zurueck, "Freigabe zurückgenommen"),
            (DienstMarker.stop(dienst: "bauserver"), .stopp, "Abbruch angefordert"),
            (DienstMarker.start(dienst: "bauserver", drive: .claude), .start, "bauserver baut (Claude Code)"),
            (DienstMarker.finished(dienst: "bauserver", branch: "relaybox/dienst/V-12",
                                   proposal: "https://example.org/wetterstation/pull/7"), .fertig,
             "Fertig gebaut von bauserver – Zweig relaybox/dienst/V-12 hochgeladen. Vorschlag zum Übernehmen: https://example.org/wetterstation/pull/7"),
            (DienstMarker.delivered(dienst: "bauserver"), .ausgeliefert, "Ausgeliefert"),
            (DienstMarker.deliveryFailed(dienst: "bauserver", reason: "Der Befehl endete mit 2."), .ausliefernFehler,
             "Ausliefern fehlgeschlagen: Der Befehl endete mit 2."),
            (DienstMarker.failed(dienst: "bauserver", sentence: "Claude Code ist nicht angemeldet."), .fehler,
             "bauserver: Claude Code ist nicht angemeldet."),
            (DienstMarker.paused(dienst: "bauserver", runsToday: 10), .pause,
             "bauserver: Heute sind schon 10 Läufe gelaufen – weiter geht es morgen."),
            (DienstMarker.cancelled(dienst: "bauserver"), .abgebrochen, "Bauen abgebrochen"),
        ]
        XCTAssertEqual(Set(cases.map(\.event)), Set(DienstEvent.allCases), "every event has a factory")
        for c in cases {
            let n = note(c.text)
            XCTAssertTrue(c.text.hasPrefix("[dienst:\(c.event.rawValue):bauserver]"), c.text)
            XCTAssertEqual(n.kind, .dienst(c.event, dienst: "bauserver"), c.text)
            XCTAssertEqual(n.displayText, c.display, c.text)
        }
    }

    func testMarkerTextsAsInThePlan() {
        XCTAssertEqual(DienstMarker.release(dienst: "bauserver"), "[dienst:freigabe:bauserver] Zum Bauen freigegeben")
        XCTAssertEqual(DienstMarker.withdraw(dienst: "bauserver"), "[dienst:zurueck:bauserver] Freigabe zurückgenommen")
        XCTAssertEqual(DienstMarker.stop(dienst: "bauserver"), "[dienst:stopp:bauserver] Abbruch angefordert")
        XCTAssertEqual(DienstMarker.start(dienst: "bauserver", drive: .codex), "[dienst:start:bauserver] Bau gestartet (ChatGPT (Codex))")
        XCTAssertEqual(DienstMarker.start(dienst: "bauserver", drive: .claude, model: ModelName("opus")),
                       "[dienst:start:bauserver] Bau gestartet (Claude Code, Modell opus)")
        XCTAssertEqual(DienstMarker.start(dienst: "bauserver", drive: .claude, model: nil),
                       "[dienst:start:bauserver] Bau gestartet (Claude Code)")
        XCTAssertEqual(DienstMarker.finished(dienst: "bauserver", branch: "relaybox/dienst/V-12", proposal: nil),
                       "[dienst:fertig:bauserver] Zweig relaybox/dienst/V-12 hochgeladen.")
        XCTAssertEqual(DienstMarker.paused(dienst: "bauserver", runsToday: 1),
                       "[dienst:pause:bauserver] Heute ist schon 1 Lauf gelaufen – weiter geht es morgen.")
        XCTAssertEqual(DienstMarker.cancelled(dienst: "bauserver"),
                       "[dienst:abgebrochen:bauserver] Bauen abgebrochen. Der Zwischenstand ist gesichert.")
        // a sentence stays on one line
        XCTAssertEqual(DienstMarker.failed(dienst: "bauserver", sentence: "Erste Zeile\n  zweite Zeile\n"),
                       "[dienst:fehler:bauserver] Erste Zeile zweite Zeile")
    }

    func testNamesAreMadeSafe() {
        XCTAssertEqual(DienstMarker.validName(" bau server "), "bau-server")
        XCTAssertEqual(DienstMarker.validName("../x]"), "--x-")
        XCTAssertNil(DienstMarker.validName("..."))
        XCTAssertNil(DienstMarker.validName("  "))
        XCTAssertNil(DienstMarker.validName(".."))
        XCTAssertEqual(DienstMarker.release(dienst: "bau]server"), "[dienst:freigabe:bau-server] Zum Bauen freigegeben")
        XCTAssertEqual(DienstMarker.release(dienst: "..."), "[dienst:freigabe:dienst] Zum Bauen freigegeben")
    }

    func testUnknownOrUnsafeMarkersStayFreeText() {
        for text in ["[dienst:neu:bauserver] aus einer neueren Fassung",
                     "[dienst:freigabe:] ohne Namen",
                     "[dienst:freigabe:bau server] mit Leerzeichen",
                     "[dienst:freigabe:..] Punkte",
                     "[dienst:freigabe] ohne Dienst",
                     "[dienst:freigabe:bauserver ohne Klammer"] {
            let n = note(text)
            XCTAssertEqual(n.kind, .plain, text)
            XCTAssertEqual(n.displayText, text)
        }
    }

    func testStartWithoutTheUsualText() {
        XCTAssertEqual(note("[dienst:start:bauserver]").displayText, "bauserver baut")
        XCTAssertEqual(note("[dienst:start:bauserver] (Codex)").displayText, "bauserver baut (Codex)")
        XCTAssertEqual(note("[dienst:fehler:bauserver]").displayText, "bauserver: Fehler")
        XCTAssertEqual(note("[dienst:fertig:bauserver]").displayText, "Fertig gebaut von bauserver")
    }

    /// Dienst notes never change the review state: a verdict before them stays the newest.
    func testDienstNotesDontTouchTheReviewState() {
        var it = item([DienstMarker.release(dienst: "bauserver"), DienstMarker.start(dienst: "bauserver", drive: .claude),
                       "[entwickelt-mit:claude] Sitzung gestartet",
                       "[pruefung:ok:codex] alles gut",
                       DienstMarker.finished(dienst: "bauserver", branch: "relaybox/dienst/V-12", proposal: nil),
                       DienstMarker.delivered(dienst: "bauserver")])
        XCTAssertEqual(it.reviewBadge, .passed(reviewer: "codex", summary: "alles gut", model: nil))
        XCTAssertEqual(it.reviewBadgeNoteID, it.notes[3].id)
        XCTAssertEqual(it.developerDrives, [.claude])
        it.notes.removeAll()
        XCTAssertEqual(DienstState.of(it), DienstState(phase: .keine))
    }

    // MARK: DienstState.of

    func testStateOfEverySingleMarker() {
        let d = "bauserver"
        XCTAssertEqual(DienstState.of(item([])).phase, .keine)
        XCTAssertEqual(DienstState.of(item(["frei", "[ungeprueft] x"])).phase, .keine)
        XCTAssertEqual(DienstState.of(item([DienstMarker.release(dienst: d)])).phase, .freigegeben(d))
        XCTAssertEqual(DienstState.of(item([DienstMarker.release(dienst: d), DienstMarker.withdraw(dienst: d)])).phase, .keine)
        XCTAssertEqual(DienstState.of(item([DienstMarker.release(dienst: d), DienstMarker.start(dienst: d, drive: .claude)])).phase,
                       .baut(d))
        XCTAssertEqual(DienstState.of(item([DienstMarker.start(dienst: d, drive: .claude),
                                            DienstMarker.finished(dienst: d, branch: "b", proposal: "https://example.org/pull/7")])).phase,
                       .fertig(d, adresse: "https://example.org/pull/7"))
        XCTAssertEqual(DienstState.of(item([DienstMarker.finished(dienst: d, branch: "b", proposal: nil)])).phase,
                       .fertig(d, adresse: nil))
        XCTAssertEqual(DienstState.of(item([DienstMarker.start(dienst: d, drive: .claude),
                                            DienstMarker.failed(dienst: d, sentence: "Kein Netz.")])).phase,
                       .fehler(d, text: "Kein Netz."))
        XCTAssertEqual(DienstState.of(item([DienstMarker.start(dienst: d, drive: .claude), DienstMarker.stop(dienst: d),
                                            DienstMarker.cancelled(dienst: d)])),
                       DienstState(phase: .abgebrochen(d)))
    }

    func testStopAfterStartKeepsBuildingWithTheRequest() {
        let d = "bauserver"
        let state = DienstState.of(item([DienstMarker.release(dienst: d), DienstMarker.start(dienst: d, drive: .claude),
                                         DienstMarker.stop(dienst: d)]))
        XCTAssertEqual(state.phase, .baut(d))
        XCTAssertTrue(state.stopRequested)
        XCTAssertEqual(state.dienst, d)
        // a stop before the release, or after the end, asks nothing
        XCTAssertFalse(DienstState.of(item([DienstMarker.stop(dienst: d), DienstMarker.release(dienst: d)])).stopRequested)
        XCTAssertFalse(DienstState.of(item([DienstMarker.cancelled(dienst: d), DienstMarker.stop(dienst: d)])).stopRequested)
        // released but not started: the dienst must not begin
        XCTAssertTrue(DienstState.of(item([DienstMarker.release(dienst: d), DienstMarker.stop(dienst: d)])).stopRequested)
        // a new start clears an old request
        XCTAssertFalse(DienstState.of(item([DienstMarker.start(dienst: d, drive: .claude), DienstMarker.stop(dienst: d),
                                            DienstMarker.start(dienst: d, drive: .claude)])).stopRequested)
    }

    /// The local rescue of an old state is written as a `fehler` note, but the run goes on: the item stays „baut“, a
    /// stop may be asked for, and a new release is refused. Without a running build it is an ordinary failure.
    func testALocalRescueDuringTheBuildKeepsBuilding() {
        let d = "bauserver"
        let rescue = DienstMarker.rescuedLocally(dienst: d, branch: "relaybox/dienst/rettung-20261217-101500")
        XCTAssertEqual(rescue, "[dienst:fehler:bauserver] Im Arbeitsordner lag ein alter Zwischenstand; er liegt auf dem Server "
            + "unter dem lokalen Zweig relaybox/dienst/rettung-20261217-101500 (nicht hochgeladen).")
        let building = item([DienstMarker.release(dienst: d), DienstMarker.start(dienst: d, drive: .claude), rescue])
        XCTAssertEqual(DienstState.of(building).phase, .baut(d))
        XCTAssertNil(DienstActions.problem(.stop, item: building))
        XCTAssertNotNil(DienstActions.problem(.release(dienst: d), item: building))
        let stopped = item([DienstMarker.start(dienst: d, drive: .claude), rescue, DienstMarker.stop(dienst: d)])
        XCTAssertTrue(DienstState.of(stopped).stopRequested)
        // a real failure afterwards ends it; the same note of another dienst, or without a start, is a failure
        XCTAssertEqual(DienstState.of(item([DienstMarker.start(dienst: d, drive: .claude), rescue,
                                            DienstMarker.failed(dienst: d, sentence: "Die KI hat nichts geändert.")])).phase,
                       .fehler(d, text: "Die KI hat nichts geändert."))
        let other = DienstMarker.rescuedLocally(dienst: "nachtbau", branch: "relaybox/dienst/rettung-20261217-101500")
        XCTAssertEqual(DienstState.of(item([DienstMarker.start(dienst: d, drive: .claude), other])).dienst, "nachtbau")
        XCTAssertEqual(DienstState.of(item([DienstMarker.release(dienst: d), rescue])).dienst, d)
        if case .fehler = DienstState.of(item([DienstMarker.release(dienst: d), rescue])).phase {} else {
            XCTFail("without a running build the note is a failure")
        }
    }

    func testPauseAfterReleaseStaysReleased() {
        let d = "bauserver"
        let it = item([DienstMarker.release(dienst: d), DienstMarker.paused(dienst: d, runsToday: 10),
                       "eine freie Notiz dazwischen"])
        let state = DienstState.of(it)
        XCTAssertEqual(state.phase, .freigegeben(d))
        XCTAssertEqual(state.pausedNote?.id, it.notes[1].id)
        XCTAssertFalse(state.stopRequested)
        // the next day it starts: the pause is history
        let started = item([DienstMarker.release(dienst: d), DienstMarker.paused(dienst: d, runsToday: 10),
                            DienstMarker.start(dienst: d, drive: .codex)])
        XCTAssertEqual(DienstState.of(started), DienstState(phase: .baut(d)))
        // a pause without a release says nothing
        XCTAssertEqual(DienstState.of(item([DienstMarker.paused(dienst: d, runsToday: 3)])), DienstState(phase: .keine))
    }

    func testDeliveryKeepsTheFinishedState() {
        let d = "bauserver"
        for last in [DienstMarker.delivered(dienst: d), DienstMarker.deliveryFailed(dienst: d, reason: "Exit 1")] {
            let state = DienstState.of(item([DienstMarker.start(dienst: d, drive: .claude),
                                             DienstMarker.finished(dienst: d, branch: "b", proposal: "https://example.org/pull/7"),
                                             last]))
            XCTAssertEqual(state, DienstState(phase: .fertig(d, adresse: "https://example.org/pull/7")), last)
        }
    }

    func testSeveralDienste() {
        // the newest marker that sets a state decides, whichever dienst wrote it
        let both = item([DienstMarker.release(dienst: "bauserver"), DienstMarker.release(dienst: "nachtbau")])
        XCTAssertEqual(DienstState.of(both).phase, .freigegeben("nachtbau"))
        // stop and pause of another dienst say nothing about this one
        let other = item([DienstMarker.start(dienst: "bauserver", drive: .claude), DienstMarker.stop(dienst: "nachtbau")])
        XCTAssertEqual(DienstState.of(other), DienstState(phase: .baut("bauserver")))
        let otherPause = item([DienstMarker.release(dienst: "bauserver"), DienstMarker.paused(dienst: "nachtbau", runsToday: 2)])
        XCTAssertNil(DienstState.of(otherPause).pausedNote)
        // withdrawing works for any of them
        let withdrawn = item([DienstMarker.release(dienst: "bauserver"), DienstMarker.withdraw(dienst: "bauserver"),
                              DienstMarker.release(dienst: "nachtbau")])
        XCTAssertEqual(DienstState.of(withdrawn).phase, .freigegeben("nachtbau"))
    }

    // MARK: Older versions keep the notes

    /// The item as Relaybox 1.0.1 decoded and wrote it (copied here: synthesised `Codable`, the fields of 1.0.1, no
    /// `createdBy`/`author`).
    private struct ItemOf101: Codable {
        struct Criterion: Codable { var id: String; var text: String; var checked: Bool }
        struct Note: Codable { var id: String; var date: Date; var machine: String; var text: String }
        var id: String
        var number: Int?
        var project: String?
        var title: String
        var details: String
        var stage: String
        var isBug: Bool
        var featureID: String?
        var criteria: [Criterion]
        var notes: [Note]
        var attachments: [String]
        var created: Date
        var updated: Date
        var isDiscarded: Bool
    }

    func testNotesSurviveTheDecoderOf101() throws {
        let d = "bauserver"
        let original = item([DienstMarker.release(dienst: d), DienstMarker.start(dienst: d, drive: .claude),
                             "[entwickelt-mit:claude] Sitzung gestartet (Modell: opus)",
                             DienstMarker.paused(dienst: d, runsToday: 10), DienstMarker.stop(dienst: d)])
        let written = try TaskPool.encoder.encode(original)
        let old = try TaskPool.decoder.decode(ItemOf101.self, from: written)
        XCTAssertEqual(old.notes.map(\.text), original.notes.map(\.text))
        // 1.0.1 saves it again (e.g. after moving it), this version reads it back
        let rewritten = try TaskPool.encoder.encode(old)
        let back = try TaskPool.decoder.decode(WorkItem.self, from: rewritten)
        XCTAssertEqual(back.notes.map(\.text), original.notes.map(\.text))
        XCTAssertEqual(back.notes.map(\.id), original.notes.map(\.id))
        XCTAssertEqual(DienstState.of(back), DienstState.of(original))
        XCTAssertEqual(DienstState.of(back).phase, .baut(d))
        XCTAssertTrue(DienstState.of(back).stopRequested)
    }

    func testNotesSurviveMerging() {
        let d = "bauserver"
        let base = item([DienstMarker.release(dienst: d)])
        var a = base
        a.notes.append(note(DienstMarker.start(dienst: d, drive: .claude), at: 10))
        var b = base
        b.notes.append(note("Anna: bitte auch die Doku", at: 5))
        let merged = TaskPool.mergeAll([a, b])
        XCTAssertEqual(merged.notes.count, 3)
        XCTAssertEqual(DienstState.of(merged).phase, .baut(d))
    }
}
