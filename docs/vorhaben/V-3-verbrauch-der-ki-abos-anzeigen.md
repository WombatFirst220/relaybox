<!-- relaybox-doku: vorhaben=6B162A4A-C544-4653-AC0C-D884FC5E5B0F stand=2026-12-20T19:41:09Z pruefsumme=90a8aa672fff824b -->
# V-3 · Verbrauch der KI-Abos anzeigen

- **Feature:** –
- **Stand:** 20.12.2026 · Fertig · nicht geprüft
- **Dokumentiert mit:** Claude Code

## Ziel
Bevor man eine KI-Sitzung startet, soll man sehen, wie viel vom Abo der einzelnen KIs (Claude, Codex, agy, Copilot) noch übrig ist: die Grenzen und wann sie wieder voll sind. So kann man beim Start die passende KI wählen. Die Idee stammt aus T3 Code.

## Fachliche Beschreibung
- **Neuer Befehl `rb verbrauch`** (andere Namen: `usage`, `kontingent`). Er zeigt für jede KI-CLI, die auf diesem Rechner installiert ist, was von ihrem Abo noch übrig ist. Die Angaben stammen von den KIs selbst. Relaybox fragt dafür keinen Server, speichert nichts und schreibt nichts in den Pool.
  - **Antigravity (`agy`):** Relaybox fragt agy direkt über `agy usage --json`. agy nennt den Verbrauch je Modellgruppe (z. B. „Gemini Models“), jeweils mit einer 5-Stunden- und einer Wochengrenze.
  - **Codex:** Relaybox liest den Stand, den Codex selbst in seine Sitzungsdateien geschrieben hat. Das ist der Stand am Ende der letzten Codex-Sitzung auf diesem Rechner, mit Zeitangabe („Stand …“).
  - **Claude Code und GitHub Copilot:** Sie geben den Verbrauch nicht außerhalb einer Sitzung heraus. Statt einer Zahl steht dort ein Satz: Claude zeigt ihn nur in der Sitzung (`/usage`), Copilot nur auf github.com.
  - Ein Beispiel für eine Zeile: „noch 71 % (Woche, voll ab 21.12. 17:50) · 100 % (5 Std.)“. Ist irgendwo weniger als 20 % übrig, erscheint die Zeile gelb. Ist keine KI-CLI installiert, meldet der Befehl einen Fehler.
- **Auswahl der KI in `rb start` (und in `rb release`):** Neben jeder KI steht kurz „noch NN %“. Gemeint ist der kleinste Rest über alle Grenzen dieser KI. Für diesen Hinweis startet Relaybox kein Programm, sondern liest nur Dateien. Deshalb erscheint er in der Praxis nur bei Codex; für agy muss man `rb verbrauch` aufrufen.
- `rb verbrauch` zählt zu den reinen Lese-Befehlen (`CLIArguments.isReadOnly`). Er überträgt also auch nichts, was in gemeinsamen Backlogs wartet.

## Technische Umsetzung
- **Kern: `Sources/RelayboxCore/QuotaUsage.swift`** (Typ `QuotaUsage`):
  - `Limit` beschreibt eine Grenze: Fensterbezeichnung, `percentLeft` (auf 0–100 begrenzt) und `resetsAt`. `Report` fasst alles zusammen, was eine KI meldet: KI, optional die Modellgruppe, die Grenzen, optional `asOf` und den kleinsten Rest `lowestLeft`.
  - **agy:** `agy(timeout:run:)` sucht das Programm über `AIRunner.findExecutable` und startet es über `Shell.run` im Home-Ordner. Die Standardeingabe ist dabei geschlossen, die Zeitgrenze beträgt 10 s. Der Runner lässt sich in Tests austauschen. `parseAgy` wertet `command.data.groups[].buckets[]` aus (`remaining_fraction`, `window` bzw. `name`, `reset_time`). Gruppen ohne Grenzen fallen weg, bei ungültigem JSON ist das Ergebnis leer.
  - **Codex:** `codex(home:environment:)` sucht unter `$CODEX_HOME/sessions` (Vorgabe `~/.codex/sessions`) bis zu drei Ebenen tief nach `.jsonl`-Dateien. Dafür nutzt es `SessionResume.newestFiles`. Es nimmt die fünf neuesten Dateien und liest jeweils nur die letzten 512 KB. `lastCodexLimits` sucht von hinten die letzte Zeile mit `rate_limits`, entweder unter `payload` oder ganz oben. Daraus liest es `primary`/`secondary` mit `used_percent`, `window_minutes` und `resets_at` (Unix-Zeit). Der Rest ist 100 minus `used_percent`. `asOf` kommt aus `timestamp`.
  - Die Fensterbezeichnungen entstehen in `windowLabel` (agy: `5h`/`five_hour` → „5 Std.“, `weekly`/`week`/`seven_day` → „Woche“) und `codexWindow` (300 Minuten → „5 Std.“, 10080 → „Woche“, sonst Tage, Stunden oder Minuten).
  - Die Texte bilden `line(_:now:)` (der Zeitpunkt „voll ab“ erscheint nur, wenn weniger als 100 % übrig sind und dieser Zeitpunkt in der Zukunft liegt), `pickerHint` („noch NN %“) und `unavailable(_:)` (der Satz je KI ohne Angabe). Datumsangaben haben das Format `dd.MM. HH:mm` mit deutschem Locale.
  - `all(installed:askPrograms:)` sammelt alles je KI. Mit `askPrograms: false` wird agy nicht gestartet, Codex wird immer gelesen.
- **`rb`:**
  - `RBMain` leitet `verbrauch`/`usage`/`kontingent` an `WorkflowCommands.usageCommand` weiter. Dieser Befehl nutzt `AIRunner.installedDrives()` und `QuotaUsage.all` und gibt dann je KI und Gruppe eine Zeile aus.
  - `WorkflowCommands.pickDrive` (genutzt in `launchAI` und `releaseWithAI`) ruft `QuotaUsage.all(installed:askPrograms: false)` auf und hängt `pickerHint` gedimmt an.
- **Befehlsliste und Hilfe:** `CLIArguments` hat einen Eintrag `CLICommand(["verbrauch", "usage", "kontingent"], …)`, und `verbrauch` steht in `isReadOnly`. In `CLIHelp` gibt es eine Zeile „Was von den KI-Abos noch übrig ist (agy, codex; Claude: /usage)“.
- **Tests:** In `RightsHandoverQuotaNoticeTests` (Abschnitt V-3) prüft `testAgyUsageIsRead` das Auswerten des agy-JSON, die Fensterbezeichnungen, `lowestLeft`, `pickerHint`, ungültiges JSON und den Anfang von `line`. `testCodexUsageComesFromTheNewestSessionFile` prüft das Lesen einer erfundenen Codex-Sitzungsdatei in einem Temp-Home: Die letzte Zeile mit `rate_limits` gewinnt, dazu die Prozentwerte, Fenster und `asOf`.
- **README:** Der Befehl steht in der Befehlsübersicht. Dazu kommt der Abschnitt „Verbrauch der Abos und Meldungen aufs Handy“.

## Betroffene Dateien
Nicht sicher zuordenbar – die Arbeit an diesem Vorhaben begann, bevor Relaybox den Ausgangsstand vermerkt hat.

- `Sources/RelayboxCore/QuotaUsage.swift` – liest den Verbrauch von agy und Codex, wertet ihn aus und bildet die Sätze dazu.
- `Sources/rb/WorkflowCommands.swift` – `usageCommand` für `rb verbrauch` und der Hinweis „noch NN %“ in `pickDrive`.
- `Sources/rb/RBMain.swift` – leitet `verbrauch`/`usage`/`kontingent` an `usageCommand` weiter.
- `Sources/RelayboxCore/CLIArguments.swift` – Befehlseintrag und Einordnung von `verbrauch` als reiner Lese-Befehl.
- `Sources/RelayboxCore/CLIHelp.swift` – Zeile zu `rb verbrauch` im Text von `rb hilfe`.
- `Tests/RelayboxCoreTests/RightsHandoverQuotaNoticeTests.swift` – Tests zum Auswerten von agy und zum Lesen der Codex-Sitzungsdateien (Abschnitt V-3).
- `README.md` – Befehlsübersicht und Abschnitt „Verbrauch der Abos und Meldungen aufs Handy“.

## Prüfergebnisse
Keine Prüfung vermerkt.

## Abnahmekriterien
Keine.

## Offene Punkte
- Im Material sind weder Abnahmekriterien noch Prüfergebnisse noch die Bau-KI vermerkt. Ob das Vorhaben eine Kreuz-Prüfung bestanden hat, ist nicht belegt.
- Die Beschreibung verlangt die Anzeige „im Cockpit“. Im interaktiven Terminal-Cockpit (`TUI`) und in der Mac-App (`App/Mac`) gibt es keinen Hinweis auf `QuotaUsage`. Umgesetzt ist der Verbrauch nur im Befehl `rb verbrauch` und in der Auswahl der KI von `rb start`/`rb release`. Eine Anzeige im Cockpit und in der App fehlt. Laut Leitprinzip soll die App die CLI 1:1 spiegeln.
- Für Claude Code und Copilot gibt es keine Zahlen, nur einen Hinweissatz.
- Der Codex-Stand ist nur so aktuell wie die letzte Codex-Sitzung auf diesem Rechner. Sitzungen auf anderen Rechnern fließen nicht ein.
- Die Auswahl in `rb start` zeigt für agy keinen Wert, weil dort bewusst kein Programm gestartet wird.
- `QuotaUsage.codex` liest die Codex-Dateien direkt über `FileHandle` und `resourceValues`. Das ist kein Pool-Pfad und fällt deshalb nicht unter die `PoolFile`-Regel. Ein Verhalten bei Sitzungsordnern, die nur online liegen, ist nicht vorgesehen.
- Für `usageCommand` selbst und für den Weg `agy(...)` mit ausgetauschtem Runner gibt es keine eigenen Tests. Die Formen von `agy usage --json` und den Codex-`rate_limits` sind aus Beispieldaten in den Tests abgeleitet. Eine Beschreibung oder Quelle dieser Formen findet sich im Projekt nicht. Ein Test unter Windows (Pfad `.codex` unter `RelayboxPaths.home`) ist im Material nicht belegt.
