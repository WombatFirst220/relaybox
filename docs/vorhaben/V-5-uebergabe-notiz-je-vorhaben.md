<!-- relaybox-doku: vorhaben=E1569AF5-C274-456A-8D7E-2F57D531307A stand=2026-12-20T19:43:16Z pruefsumme=51c58bc3b6efc0d6 -->
# V-5 · Übergabe-Notiz je Vorhaben

- **Feature:** –
- **Stand:** 20.12.2026 · Fertig · nicht geprüft
- **Dokumentiert mit:** Claude Code

## Ziel
Jedes Vorhaben bekommt eine kurze Übergabe-Notiz mit Stand, offenen Punkten und nächsten Schritten. Sie geht an die nächste Sitzung mit, auch wenn eine andere KI übernimmt, und an die Prüf-KI eines anderen Herstellers. So muss die nächste Sitzung den Stand nicht neu erschließen. Die Notiz ergänzt die Doku je Vorhaben und ersetzt sie nicht. Die Idee stammt aus T3 Code.

## Fachliche Beschreibung
- **Festhalten:** `rb uebergabe <V-Nr> "Text"` legt am Vorhaben eine neue Übergabe an, zum Beispiel `rb uebergabe V-3 "CSV fertig · PDF offen · nächster Schritt: Tests"`. Der Befehl kennt auch die Schreibweisen `übergabe` und `handover`. Danach meldet `rb`: „Übergabe für V-3 festgehalten – die nächste Sitzung und die Prüfung bekommen sie mit.“
- **Zeigen:** `rb uebergabe <V-Nr>` ohne Text zeigt die neueste Übergabe mit Datum und Herkunft. Gibt es noch keine, nennt `rb` den Befehl zum Festhalten. Ohne Text gilt der Aufruf als reiner Lesebefehl und geht nicht ins Netz.
- **Die Bau-KI wird darum gebeten:** Der Bau-Auftrag einer Sitzung im Terminal enthält unter „Arbeitsweise“ die Bitte, vor dem Aufhören den Stand mit `rb uebergabe …` festzuhalten, kurz und ohne Geheimnisse. Ein Lauf des Relaybox-Dienstes ohne Zuschauer bekommt diese Bitte nicht.
- **Wo die Übergabe erscheint:**
  - in `rb show` als eigener Abschnitt „Übergabe“; im „Verlauf & Notizen“ steht sie dann nicht noch einmal,
  - im Inspektor der Mac-App als Block „ÜBERGABE“ mit Datum und Herkunft, nur zum Lesen,
  - im nächsten Bau-Auftrag als „Übergabe aus der letzten Sitzung“,
  - im Auftrag der Prüf-KI als „Übergabe der Bau-Sitzung (Angaben der Bau-KI, prüfe sie am Code)“. Für die Prüfung ist die Übergabe also eine Angabe, kein Beweis.
- Es zählt immer nur die **neueste** Übergabe. Ältere bleiben im Verlauf stehen.
- Eine Übergabe ändert den Prüfzustand nicht. Ein Vorhaben, das auf die Prüfung wartet, wartet weiter.

## Technische Umsetzung
- **Speicherung als Notiz mit Kennzeichen:** Eine Übergabe ist eine gewöhnliche `ItemNote` mit dem Text `[uebergabe] <Text>`. Ein neues Feld an `WorkItem` gibt es nicht. Deshalb reist die Übergabe wie jede andere Notiz über den Pool oder das gemeinsame Backlog, und private Vorhaben behalten ihr bisheriges Format.
- **Kennzeichen erkennen (`Models.swift`):**
  - Neue Art `NoteKind.handover`; `ItemNote.marker` erkennt `[uebergabe]`.
  - `displayText` zeigt „Übergabe: …“.
  - `reviewBadge` und `reviewBadgeNoteID` überspringen die Übergabe wie eine einfache Notiz. Deshalb ändert sie den Prüfzustand nicht.
- **Zugriff am Vorhaben:**
  - `WorkItem.handover` liefert die neueste Übergabe-Notiz.
  - `WorkItem.handoverText` liefert ihren Text ohne Kennzeichen, bei leerem Text `nil`.
  - `WorkItem.handoverNote(_:machine:)` baut die Notiz: Leerzeichen am Rand werden entfernt, leerer Text ergibt `nil`. Über `maxHandoverLength` (4000 Zeichen) wird mit „…“ abgeschnitten.
- **Aufträge:**
  - `BuildPrompt.text` fügt „Übergabe aus der letzten Sitzung“ ein. Bei `unattended == false` hängt es die Zeile aus `BuildPrompt.handoverRule(tag:)` an.
  - `ReviewRun.prompt` hängt über `handoverBlock` die Übergabe an Titel und Beschreibung des Vorhabens.
- **CLI:**
  - `RBMain` leitet `uebergabe`/`übergabe`/`handover` an `WorkflowCommands.handoverCommand` weiter.
  - Dieser Befehl findet das Vorhaben über `resolveItem` und zeigt die Übergabe oder schreibt eine neue über `ctx.pool.update`. Danach frischt er den Backlog-Spiegel des Projekts auf (`syncBacklogFile`).
  - Der Befehl ist in `CLICommands` und in `CLIHelp` eingetragen.
  - `CLIArguments.isReadOnly` wertet `uebergabe` mit höchstens einem Wort als Lesebefehl.
  - `showItem` zeigt den Abschnitt „Übergabe“ und lässt diese Notiz im Verlauf weg.
- **Mac-App:** `ItemInspectorView` zeigt den Block „ÜBERGABE“, wenn `handoverText` gesetzt ist; für den Verlauf gibt es ein eigenes Symbol (`arrow.right.doc.on.clipboard`). Einen Weg, in der App eine Übergabe zu schreiben, gibt es nicht.
- **Tests:**
  - `RightsHandoverQuotaNoticeTests.testHandoverNoteAndPrompts` deckt ab: leerer Text, nur die neueste zählt, Rand-Leerzeichen, Anzeigetext, Prüfzustand bleibt gleich, Bau-Auftrag mit und ohne Zuschauer, Prüf-Auftrag, Kürzung auf 4000 Zeichen.
  - `BuildPromptTests` enthält die neue Zeile unter „Arbeitsweise“.

## Betroffene Dateien
Nicht sicher zuordenbar – die Arbeit an diesem Vorhaben begann, bevor Relaybox den Ausgangsstand vermerkt hat.

- `Sources/RelayboxCore/Models.swift` – Notiz-Art `handover`, Erkennung von `[uebergabe]`, `WorkItem.handover`/`handoverText`/`handoverNote`, Grenze von 4000 Zeichen.
- `Sources/RelayboxCore/BuildPrompt.swift` – Übergabe im Bau-Auftrag und die Bitte `handoverRule`, nur für Sitzungen im Terminal.
- `Sources/RelayboxCore/ReviewRun.swift` – Übergabe im Auftrag der Prüf-KI als Angabe, die am Code zu prüfen ist.
- `Sources/RelayboxCore/CLIArguments.swift` – Befehl `uebergabe` mit Schreibweisen; ohne Text ein Lesebefehl.
- `Sources/RelayboxCore/CLIHelp.swift` – Zeile zu `rb uebergabe` in `rb hilfe`.
- `Sources/rb/RBMain.swift` – leitet den Befehl an `handoverCommand` weiter.
- `Sources/rb/WorkflowCommands.swift` – `handoverCommand` (zeigen und festhalten) und der Abschnitt „Übergabe“ in `rb show`.
- `App/Mac/ItemInspectorView.swift` – Block „ÜBERGABE“ im Inspektor und Symbol im Verlauf.
- `README.md` – Abschnitt „Sitzungen fortsetzen und Übergabe“ und der Befehl in der Übersicht.
- `Tests/RelayboxCoreTests/RightsHandoverQuotaNoticeTests.swift` – Tests zu Notiz, Kürzung und Aufträgen.
- `Tests/RelayboxCoreTests/BuildPromptTests.swift` – erwarteter Bau-Auftrag mit der Bitte um eine Übergabe.

## Prüfergebnisse
Keine Prüfung vermerkt.

## Abnahmekriterien
Keine.

## Offene Punkte
- Es gibt keine Abnahmekriterien, keine Prüfergebnisse und keinen Verlauf. Mit welcher KI gebaut wurde, ist nicht vermerkt.
- In der Mac-App lässt sich eine Übergabe nur lesen, nicht schreiben. Ob das so gewollt ist, steht nirgends.
- Ob das Terminal-Cockpit (`TUI`) die Übergabe gesondert zeigt, ist im Code nicht zu erkennen. Wahrscheinlich steht sie dort nur als gewöhnliche Verlaufszeile „Übergabe: …“.
- Läufe des Relaybox-Dienstes werden nicht gebeten, eine Übergabe zu hinterlassen. Eine vorhandene Übergabe bekommen sie aber mit. Eine eigene Regel, ob der Dienst aus `FERTIG:`/`OFFEN:` eine Übergabe ableiten soll, gibt es nicht.
- „Ohne Geheimnisse“ ist nur eine Bitte im Auftrag. Relaybox prüft den Text nicht darauf.
- Die Doku je Vorhaben übernimmt die Übergabe nur als gewöhnliche Verlaufsnotiz. Eine eigene Auswertung dort gibt es nicht.
