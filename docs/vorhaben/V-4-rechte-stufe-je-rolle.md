<!-- relaybox-doku: vorhaben=FF91DD4E-0A45-41AA-9D81-75075F9D0FE6 stand=2026-12-20T19:42:00Z pruefsumme=4de5d0e06864adcb -->
# V-4 · Rechte-Stufe je Rolle

- **Feature:** –
- **Stand:** 20.12.2026 · Fertig · nicht geprüft
- **Dokumentiert mit:** Claude Code

## Ziel
Man soll je Rolle festlegen können, wie viel eine KI in einer interaktiven Sitzung ohne Rückfrage tun darf. Das funktioniert wie die Wahl des Modells je Rolle. Beispiele: Planen nur lesend, Bauen mit Änderungen ohne Rückfrage, volle Rechte nur auf ausdrücklichen Wunsch. Einstellen lässt sich das über `rb antriebe`. Relaybox setzt es über die Schalter der jeweiligen KI-CLI um. Die Idee stammt aus T3 Code.

## Fachliche Beschreibung
- **Vier Rechte-Stufen** (`RightsLevel`):
  - `standard` („wie in der KI eingestellt“): Relaybox gibt nichts mit. Das ist die Vorgabe.
  - `lesen` („nur lesen“): Die KI darf ansehen und planen, aber nichts verändern.
  - `aenderungen` („Änderungen ohne Rückfrage“): Die KI ändert Dateien ohne Rückfrage. Befehle laufen so, wie die KI selbst eingestellt ist.
  - `voll` („volle Rechte ohne Rückfrage“): Die KI tut alles ohne Rückfrage.
  
  Beim Setzen versteht `rb` auch andere Wörter, z. B. `nur-lesen`, `änderungen`, `full` oder `alles`.
- **Nur für drei Rollen:** `bauen`, `planen` und `design`. Nur diese starten eine Sitzung im Terminal. Prüfen und Dokumentieren laufen mit festen Rechten. Wer für diese Rollen eine Stufe setzen will, bekommt eine Fehlermeldung.
- **Einstellen im Terminal:** `rb antriebe rechte <bauen|planen|design> <standard|lesen|aenderungen|voll|wie-alle> [-p <Projekt>]`.
  - Ohne `-p` gilt die Stufe für alle Projekte, mit `-p` nur für das genannte Projekt.
  - `wie-alle` gibt es nur zusammen mit `-p`. Es löscht den Eintrag des Projekts, danach gilt wieder die Stufe für alle Projekte.
  - Wer `voll` setzt, bekommt eine Warnung: „Die KI führt dann alles ohne Rückfrage aus – nur in Projekten, denen du das zutraust.“
- **Welche Stufe gilt:** zuerst der Eintrag des Projekts, dann der Eintrag für alle Projekte, sonst `standard`.
- **Anzeige:** `rb antriebe [-p <Projekt>]` zeigt unter der Tabelle für jede Rolle mit abweichender Stufe eine gedimmte Zeile. Gilt die Stufe nur für das gewählte Projekt, steht „(nur dieses Projekt)“ dahinter. Ist nirgends etwas eingestellt, steht dort „Rechte: überall wie in der KI eingestellt“.
- **Beim Start einer Sitzung:** Ist eine andere Stufe als `standard` eingestellt, steht vor dem Start eine Zeile, z. B. „Rechte (Planen & Ausarbeiten): nur lesen – für P eingestellt.“ Bei `voll` ist die Zeile gelb, sonst gedimmt.
  - Kann die gewählte KI die Stufe nicht übernehmen (Copilot), meldet Relaybox das vor dem Start. Die Sitzung läuft dann so, wie die KI selbst eingestellt ist.
- **Welche Starts betroffen sind:** alle interaktiven Starts der drei Rollen. Das sind `rb start` (auch das Fortsetzen über `rb weiter`), `rb release` (Rolle bauen), `rb vorschlagen` und das Ausarbeiten eines Vorhabens (Rolle planen) sowie Design- und Asset-Sitzungen (Rolle design).
- **Mac-App:** Unter **Einstellungen › KI & Terminal** gibt es je Rolle eine Auswahl der Stufe für alle Projekte, mit dem Hinweis auf den Befehl im Terminal. Die App startet Sitzungen über das eingebettete `rb`. Deshalb gilt dort dieselbe Stufe.

## Technische Umsetzung
- **Kern: `Sources/RelayboxCore/RightsLevel.swift`**
  - `RightsLevel` enthält:
    - die vier Stufen,
    - `fromCLI` für die Wörter und `cliWords` für Hilfe und Fehlermeldungen,
    - `label` für die deutschen Bezeichnungen,
    - `roles` (`.bauen`, `.planen`, `.design`) und `roleProblem` für den Satz bei anderen Rollen,
    - `notTakenMessage` für den Satz, wenn eine KI die Stufe nicht übernehmen kann.
  - `RightsLevel.arguments(for:level:)` bildet die Schalter je KI. Bei `standard` ist das Ergebnis `[]`, bei Copilot mit einer anderen Stufe `nil`.
    - claude: `--permission-mode plan|acceptEdits|bypassPermissions`
    - codex: `-s read-only`, `-s workspace-write`, `--dangerously-bypass-approvals-and-sandbox`
    - agy: `--mode plan`, `--mode accept-edits`, `--dangerously-skip-permissions`
  - `RightsSource` (`project`, `global`, `none`) sagt, woher eine Stufe kommt.
  - `RightsSettings` hält `global` und `perProject`:
    - `init(rawGlobal:rawPerProject:)` liest nachsichtig. Unbekannte Rollen und Wörter überspringt es, sie bleiben aber in der Datei.
    - `resolve(role:project:)` findet die geltende Stufe (Projekt → alle Projekte → `standard`).
    - `startLine` bildet die Zeile vor dem Start, `overviewLines` die Zeilen für `rb antriebe`.
- **Speicher:** `organize.json › rechte` (Rolle → Stufe) und `organize.json › rechteJeProjekt` (Projekt → Rolle → Stufe), Schlüssel `TaskPool.rightsKey`/`rightsPerProjectKey`.
  - `Organization.rights` (`Models.swift`) wird beim Laden mitgelesen, ist aber nur zum Lesen gedacht.
  - Geschrieben wird nur über `TaskPool.setRights(_:role:project:)`. Es prüft den Projektnamen und die Rolle (andere Rollen ergeben `PoolError.invalidDrive`, dann wird nichts geschrieben) und ändert über `updateOrganizationRaw`/`setNested` nur diesen einen Eintrag.
  - `nil` (`wie-alle`) löscht den Eintrag. Für alle Projekte löscht auch `standard` den Eintrag, weil `standard` die Vorgabe ist.
  - `resetProjectSettings` entfernt mit den Modellen und KIs eines Projekts auch dessen Eintrag in `rechteJeProjekt`.
- **`rb` (`Sources/rb/WorkflowCommands.swift`):**
  - `startExtras(ctx:role:drive:project:item:)` ist die gemeinsame Startstelle für interaktive Sitzungen. Sie löst die Stufe über `loadOrganization().rights.resolve` auf, gibt `startLine` bzw. `notTakenMessage` aus und hängt die Schalter aus `RightsLevel.arguments` an. Dazu kommen die Hooks für Meldungen aufs Handy (V-6).
  - Das Ergebnis geht als `extra` an `AIRunner.launchInteractive`. Aufgerufen wird `startExtras` in `launchAI`, `releaseWithAI`, `proposeIdeas`, `elaborateItem`, `runDesign` und `runAsset`.
  - `drivesCommand` leitet `rechte`/`rights` an `setRightsCommand` weiter. `printDrives` hängt die Zeilen von `overviewLines` an.
- **Hilfe und Doku:** Den Befehl beschreiben `CLIArguments` (Eintrag und Zusammenfassung von `rb antriebe`), `CLIHelp`, `DriveOverview` (Satz mit den möglichen Formen) und die README: Befehlsübersicht sowie der Abschnitt „Rechte je Rolle“ mit einer Tabelle der Schalter je KI.
- **Mac-App:** `RelayboxStore.setRights(role:level:)` ruft `pool.setRights(level, role:, project: nil)` über `inBackground` auf. `SettingsView` zeigt je Rolle aus `RightsLevel.roles` einen Picker über `RightsLevel.allCases`.
- **Tests** (`Tests/RelayboxCoreTests/RightsHandoverQuotaNoticeTests.swift`, Abschnitt V-4):
  - `testRightsWordsAndSwitches` prüft die Wörter, die Schalter je KI, dass Copilot nur `standard` übernimmt, und `roleProblem`.
  - `testRightsAreStoredPerRoleAndProjectAndResolved` prüft:
    - Speichern und Auflösen je Rolle und Projekt,
    - die Ablehnung für `pruefen`,
    - `wie-alle` und das Löschen bei `standard`,
    - das Entfernen über `resetProjectSettings`,
    - `overviewLines`.
  - `testRightsStartLine` prüft die Zeile vor dem Start.

## Betroffene Dateien
Nicht sicher zuordenbar – die Arbeit an diesem Vorhaben begann, bevor Relaybox den Ausgangsstand vermerkt hat.

- `Sources/RelayboxCore/RightsLevel.swift` – Rechte-Stufen, Schalter je KI, Auflösen je Rolle und Projekt sowie die Sätze für Start und Übersicht.
- `Sources/RelayboxCore/TaskPool.swift` – Schlüssel `rechte`/`rechteJeProjekt`, `setRights` und das Entfernen in `resetProjectSettings`.
- `Sources/RelayboxCore/Models.swift` – `Organization.rights`, beim Laden aus `organize.json` gelesen.
- `Sources/rb/WorkflowCommands.swift` – `startExtras` an allen interaktiven Startstellen, `rb antriebe rechte` (`setRightsCommand`) und die Zeilen in `printDrives`.
- `Sources/RelayboxCore/CLIArguments.swift` – Befehlsform und Zusammenfassung von `rb antriebe` mit der Rechte-Stufe.
- `Sources/RelayboxCore/CLIHelp.swift` – Zeile `rb antriebe rechte <Rolle> <Stufe>` in `rb hilfe`.
- `Sources/RelayboxCore/DriveOverview.swift` – nennt `rb antriebe rechte …` unter den möglichen Formen.
- `App/Mac/RelayboxStore.swift` – `setRights(role:level:)` für alle Projekte, im Hintergrund.
- `App/Mac/SettingsView.swift` – Auswahl der Stufe je Rolle unter „KI & Terminal“.
- `Tests/RelayboxCoreTests/RightsHandoverQuotaNoticeTests.swift` – Tests zu Wörtern, Schaltern, Speichern, Auflösen und Startzeile (Abschnitt V-4).
- `README.md` – Befehlsübersicht und Abschnitt „Rechte je Rolle“ mit Tabelle der Schalter.

## Prüfergebnisse
Keine Prüfung vermerkt.

## Abnahmekriterien
Keine.

## Offene Punkte
- Im Material sind weder Abnahmekriterien noch Prüfergebnisse noch die Bau-KI vermerkt. Ob das Vorhaben eine Kreuz-Prüfung bestanden hat, ist nicht belegt.
- Die Mac-App kann die Stufe nur für alle Projekte setzen. Eine Einstellung je Projekt (`rechteJeProjekt`, im Terminal mit `-p`) gibt es in der App nicht, auch nicht im Blatt „KI und Modelle für dieses Projekt …“. Das weicht vom Grundsatz ab, dass die App die CLI 1:1 spiegelt.
- Ob das Terminal-Cockpit (`TUI`) die Stufe anzeigt oder setzen lässt, ist im Projekt nicht zu sehen. Gefunden wurde nur, dass Starts über die Befehle von `rb` laufen.
- Copilot lässt sich auf keine Stufe außer `standard` stellen. Relaybox meldet das nur, die Sitzung startet trotzdem.
- Bei `aenderungen` sind die Schalter der KIs nicht gleich streng: Codex `-s workspace-write` ist eine Sandbox, Claude `acceptEdits` und agy `--mode accept-edits` erlauben Änderungen ohne Rückfrage. Die genaue Wirkung hängt von der jeweiligen CLI ab und ist im Projekt nicht weiter belegt. Woher die Schalternamen stammen (Hersteller-Doku, Fassung der CLIs), ist im Projekt nicht vermerkt.
- `startExtras` liegt in `Sources/rb` und hat keine eigenen Tests. Ob die Schalter an den echten Startstellen ankommen, prüft laut Material kein Test. Ob `scripts/pruefe-modelle.sh` das abdeckt, ist nicht belegt.
- Wie sich die Stufe beim Fortsetzen einer Sitzung (`--resume`) mit den Einstellungen der fortgesetzten Sitzung verträgt, ist nicht beschrieben.
