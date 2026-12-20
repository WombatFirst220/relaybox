import XCTest
@testable import RelayboxCore

/// The build prompt as a pure function (`BuildPrompt`, RF-50): the text for `rb start` and for a run without anyone
/// watching, and the reading of the answer.
final class BuildPromptTests: XCTestCase {
    private let item = WorkItem(number: 12, project: "wetterstation", title: "Messwerte glätten",
                                details: "Ausreißer verwerfen.",
                                criteria: [Criterion(text: "Werte über 60 °C fallen weg"), Criterion(text: "Tests grün")])

    /// The text `rb start` built itself up to 1.0.1 – a copy, so the interactive prompt provably stays byte for byte –
    /// plus, since V-5, the line asking for a handover (`BuildPrompt.handoverRule`) under „Arbeitsweise“.
    private func textOf101(_ item: WorkItem) -> String {
        let backlogHint = "Das vollständige Projekt-Backlog findest du in `.relaybox/backlog.md` (oder per `rb ideen`)."
        var lines = ["Bearbeite Vorhaben \(item.tag): \(item.title)"]
        if !item.details.isEmpty { lines.append("\nBeschreibung:\n\(item.details)") }
        if !item.criteria.isEmpty {
            lines.append("\nAbnahmekriterien:\n" + item.criteria.map { "- \($0.text)" }.joined(separator: "\n"))
        }
        lines.append("\nArbeitsweise:\n- Committe deine fertige Umsetzung lokal (z. B. `\(item.tag): \(item.title)`), ohne zu pushen und ohne nach PR/Merge zu fragen – Prüfung und Übernahme steuert Relaybox danach."
            + "\n" + BuildPrompt.handoverRule(tag: item.tag))
        lines.append("\n\(backlogHint)")
        return lines.joined(separator: "\n")
    }

    // MARK: text

    func testInteractiveTextIsByteForByteTheOldOne() {
        let bare = WorkItem(number: 3, project: "wetterstation", title: "Nur ein Titel")
        let detailsOnly = WorkItem(number: 4, project: "wetterstation", title: "Mit Text", details: "Zeile 1\nZeile 2")
        let criteriaOnly = WorkItem(number: 5, project: "wetterstation", title: "Mit Kriterien", criteria: [Criterion(text: "a")])
        for candidate in [item, bare, detailsOnly, criteriaOnly] {
            XCTAssertEqual(Array(BuildPrompt.text(item: candidate, unattended: false).utf8), Array(textOf101(candidate).utf8),
                           candidate.title)
        }
    }

    func testInteractiveSnapshot() {
        let expected = """
        Bearbeite Vorhaben V-12: Messwerte glätten

        Beschreibung:
        Ausreißer verwerfen.

        Abnahmekriterien:
        - Werte über 60 °C fallen weg
        - Tests grün

        Arbeitsweise:
        - Committe deine fertige Umsetzung lokal (z. B. `V-12: Messwerte glätten`), ohne zu pushen und ohne nach PR/Merge zu fragen – Prüfung und Übernahme steuert Relaybox danach.
        - Bevor du aufhörst (oder wenn ich die Sitzung beenden will): halte den Stand für die nächste Sitzung fest – `rb uebergabe V-12 "<Stand · offen · nächste Schritte>"` (kurz, ohne Geheimnisse).

        Das vollständige Projekt-Backlog findest du in `.relaybox/backlog.md` (oder per `rb ideen`).
        """
        XCTAssertEqual(BuildPrompt.text(item: item, unattended: false), expected)
    }

    func testUnattendedSnapshot() {
        let expected = """
        Bearbeite Vorhaben V-12: Messwerte glätten

        Beschreibung:
        Ausreißer verwerfen.

        Abnahmekriterien:
        - Werte über 60 °C fallen weg
        - Tests grün

        Arbeitsweise:
        - Committe deine fertige Umsetzung lokal (z. B. `V-12: Messwerte glätten`), ohne zu pushen und ohne nach PR/Merge zu fragen – Prüfung und Übernahme steuert Relaybox danach.

        Das vollständige Projekt-Backlog findest du in `.relaybox/backlog.md` (oder per `rb ideen`).

        Arbeite ohne Rückfragen. Committe lokal, pushe nicht. Antworte am Ende mit `ORDNER: <absoluter Pfad des Arbeitsordners>` und `FERTIG: <Zusammenfassung>` oder `OFFEN: <was fehlt>`.
        """
        XCTAssertEqual(BuildPrompt.text(item: item, unattended: true), expected)
    }

    func testReworkSaysWhyTheReviewGaveItBack() {
        let text = BuildPrompt.text(item: item, unattended: true, reviewFeedback: "  Test für leere Liste fehlt.\n")
        XCTAssertTrue(text.contains("\n\nDie Prüfung hat das Ergebnis zurückgegeben: Test für leere Liste fehlt. Behebe das.\n\nArbeitsweise:"),
                      text)
        XCTAssertTrue(text.hasSuffix(BuildPrompt.unattendedRules))
        // no reason → no sentence; the interactive text stays the old one
        XCTAssertEqual(BuildPrompt.text(item: item, unattended: false, reviewFeedback: " \n "), textOf101(item))
        XCTAssertEqual(BuildPrompt.text(item: item, unattended: false, reviewFeedback: "..."), textOf101(item))
        XCTAssertEqual(BuildPrompt.feedbackReason("Grund..."), "Grund")
        XCTAssertNil(BuildPrompt.feedbackReason(nil))
    }

    func testFreeText() {
        XCTAssertEqual(BuildPrompt.freeText("Mach die Tests schneller"),
                       "Mach die Tests schneller\n\nDas vollständige Projekt-Backlog findest du in `.relaybox/backlog.md` (oder per `rb ideen`).")
    }

    // MARK: parseResult

    func testParseFinished() {
        let output = """
        Ich habe die Glättung eingebaut.
        **ORDNER:** `/daten/arbeit/wetterstation`
        **FERTIG:** Ausreißer werden verworfen, 4 neue Tests.
        """
        XCTAssertEqual(BuildPrompt.parseResult(output),
                       BuildPrompt.Result(folder: "/daten/arbeit/wetterstation", done: "Ausreißer werden verworfen, 4 neue Tests."))
    }

    func testParseOpen() {
        let output = "ORDNER: /daten/arbeit/wetterstation\n- OFFEN: Zugangsdaten für den Sensor fehlen\n"
        XCTAssertEqual(BuildPrompt.parseResult(output),
                       BuildPrompt.Result(folder: "/daten/arbeit/wetterstation", open: "Zugangsdaten für den Sensor fehlen"))
    }

    func testParseTakesTheLastLineOfEachWord() {
        let output = """
        FERTIG: <Zusammenfassung>
        ORDNER: /falsch
        fertig: erste Fassung
        ORDNER: /richtig
        FERTIG: zweite Fassung
        """
        XCTAssertEqual(BuildPrompt.parseResult(output), BuildPrompt.Result(folder: "/richtig", done: "zweite Fassung"))
    }

    func testParseReportsBothWhenBothStandThere() {
        let result = BuildPrompt.parseResult("FERTIG: das meiste\nOFFEN: die Doku")
        XCTAssertEqual(result, BuildPrompt.Result(done: "das meiste", open: "die Doku"))
    }

    func testParseNothingOrEmpty() {
        XCTAssertEqual(BuildPrompt.parseResult(""), BuildPrompt.Result())
        XCTAssertEqual(BuildPrompt.parseResult("ORDNER:\nFERTIG:   \nOFFEN: **"), BuildPrompt.Result())
        // the echoed instruction is one line starting with „Arbeite“ – it never counts as an answer
        XCTAssertEqual(BuildPrompt.parseResult(BuildPrompt.unattendedRules), BuildPrompt.Result())
    }
}
