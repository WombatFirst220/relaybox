<!-- relaybox-doku: vorhaben=BB087847-E145-4930-8392-DDE678333348 stand=2026-12-20T19:40:00Z pruefsumme=d66bc16707dc0c63 -->
# V-2 · KI-Sitzung je Vorhaben fortsetzen

- **Feature:** –
- **Stand:** 20.12.2026 · Fertig · nicht geprüft
- **Dokumentiert mit:** Claude Code

## Ziel
Wer an einem Vorhaben weiterarbeitet, soll die letzte KI-Sitzung dazu wieder öffnen können, statt neu anzufangen. Die KI hat dann ihren bisherigen Verlauf noch vor sich. Dafür merkt sich Relaybox je Vorhaben, mit welcher KI und in welcher Sitzung zuletzt daran gearbeitet wurde. Die Idee stammt aus T3 Code.

## Fachliche Beschreibung
- **Merken:** Startet `rb` eine KI an einem Vorhaben, steht die ID der Sitzung in der Notiz „Sitzung gestartet“, und zwar im Notiz-Zusatz, z. B. `[entwickelt-mit:claude] Sitzung gestartet (Modell: opus · ab: 1a2b3c4 · Sitzung: <ID>)`.
  - Claude Code bekommt die ID schon beim Start von Relaybox.
  - Bei Codex und Antigravity (`agy`) liest `rb` die ID nach dem Ende der Sitzung aus deren eigenen Dateien.
  - GitHub Copilot wird nicht unterstützt.
- **Fortsetzen beim Start:** Hat die letzte Sitzung des Vorhabens auf diesem Rechner mit derselben KI gearbeitet, fragt `rb start V-…` (ebenso `rb claude|codex|agy V-…`) vorher: „Letzte Sitzung mit Claude Code (vor 2 Std.) fortsetzen?“
  - Die Vorgabe ist „ja“.
  - Kann niemand antworten (Ende der Eingabe), beginnt eine neue Sitzung.
  - Das Cockpit startet KIs über dieselbe Funktion (`WorkflowCommands.launchAI`), deshalb kommt die Frage auch dort.
- **`rb weiter <V-Nr> [--modell <Modell>]`:** Setzt die letzte Sitzung direkt fort, mit der KI, in der sie lief. Weitere Namen des Befehls sind `fortsetzen` und `resume`. Gibt es keine passende Sitzung, sagt `rb`: „Zu V-… gibt es auf diesem Rechner keine Sitzung, die sich fortsetzen lässt – `rb start V-…` beginnt eine neue.“
- **Mac-App:** Im Menü neben „Mit KI bearbeiten“ im Inspektor steht „Letzte Sitzung fortsetzen (<KI>, vor …)“. Der Eintrag ruft `rb weiter <V-Nr>` im Terminal auf.
- **Nur auf diesem Rechner:** Die KIs halten ihre Sitzungen lokal. Deshalb gilt nur eine Sitzung, deren Notiz den eigenen Rechnernamen trägt. Sitzungen anderer Rechner werden übergangen.
- **Ablauf beim Fortsetzen:** Eine fortgesetzte Sitzung bekommt keinen neuen Bau-Auftrag, denn sie kennt die Aufgabe schon. Die Kopfzeile lautet „Setze <KI> fort“ statt „Starte <KI>“. Wie bei jedem Start setzt Relaybox das Vorhaben auf „Bauen“ und legt eine neue Notiz „Sitzung gestartet“ mit derselben ID an. Danach folgen wie gewohnt der Commit-Vorschlag und „wie weiter?“.

## Technische Umsetzung
- **`Sources/RelayboxCore/SessionResume.swift`** (neu):
  - `Start`: `.fresh` (neue Sitzung), `.preset(ID)` (neu mit vorgegebener ID, nur `claude`) und `.resume(ID)`. Die Wahl für eine neue Sitzung trifft `freshStart(for:)`: Für `claude` erzeugt sie eine kleingeschriebene UUID, sonst `.fresh`.
  - `isSessionID`: 8–80 Zeichen, nur ASCII-Buchstaben, Ziffern und `-`. Die ID stammt aus dem Pool und wird als Argument weitergegeben, deshalb nie etwas, das eine Shell oder `cmd.exe` deuten würde.
  - `canResume`: alle KIs außer Copilot.
  - `last(of:machine:)`: Sucht von hinten nach der neuesten Notiz `.sessionStarted` dieses Rechners mit gültiger ID und fortsetzbarer KI. Das Ergebnis ist `Resumable` (KI, ID, Modell, Datum).
  - Die Sätze `question`, `ago` („gerade eben“, „vor 12 Min.“, „vor 3 Std.“, „vor 2 Tagen“) und `nothingToResume`.
  - `discover(drive:cwd:since:)` liest die ID nachträglich:
    - **Codex:** die neueste `.jsonl` unter `$CODEX_HOME/sessions` (sonst `~/.codex/sessions`, bis zu drei Ordner-Ebenen, je Ebene die drei neuesten). Die erste Zeile muss `session_meta` sein, `cwd` gleich dem Projektordner (`samePath`, löst `..` und symbolische Links auf) und der Beginn nicht vor dem Start (5 s Spielraum).
    - **agy:** die eine `<ID>.db` unter `~/.gemini/antigravity-cli/conversations`, die sich seit dem Start geändert hat. Haben sich mehrere geändert, gibt es keine ID.
  - Gelesen werden nur Dateien der KIs auf diesem Rechner, nie Pool-Dateien.
  - Erweiterung `ItemNote`: `sessionKey = "Sitzung"`, `sessionID` aus `suffixValues` und `addingSessionID`. Letzteres hängt `· Sitzung: <ID>` an einen vorhandenen Zusatz oder legt einen neuen an. Eine ungültige oder eine zweite ID ändert nichts.
- **`Sources/RelayboxCore/Models.swift`:**
  - `Sitzung` ist unter den bekannten Zusatz-Schlüsseln (`knownSuffixKeys`) und wird beim Lesen mit `isSessionID` geprüft.
  - `sessionNoteText` und `WorkItem.sessionNote(…, sessionID:)` schreiben die ID nach `Modell` und `ab`, eine ungültige nie.
  - Das Format der Notiz bleibt Freitext im Zusatz. `WorkItem` bekommt kein neues JSON-Feld.
- **`Sources/RelayboxCore/AIRunner.swift`:** `interactiveArguments(for:prompt:model:session:extra:)` bildet die Startargumente:
  - **Fortsetzen:**
    - `claude … --resume <ID>`
    - `codex resume … <ID>` (Unterbefehl vorn)
    - `agy … --conversation <ID>`
  - **Neu:** `claude … --session-id <ID>`.
  - Copilot startet immer neu. Eine ungültige ID wird nie übergeben.
  - `launchInteractive` reicht `session:` durch.
- **`Sources/rb/WorkflowCommands.swift`:**
  - `launchAI` hat den neuen Parameter `resumeID`. Es fragt nach dem Fortsetzen, schreibt die bekannte ID (`knownID`) in die Sitzungsnotiz und lässt bei `.resume` den Bau-Auftrag weg.
  - Nach einer neuen Sitzung (`.fresh`, also Codex/agy) ermittelt es die ID per `discover` und ergänzt die Notiz über `pool.update`. Scheitert das, wird es still übergangen (`try?`).
  - `resumeAI` ist `rb weiter`: Es sucht die letzte Sitzung und ruft `launchAI` mit deren KI und ID auf.
- **Befehl:** `Sources/RelayboxCore/CLIArguments.swift` und `Sources/RelayboxCore/CLIHelp.swift` beschreiben den Befehl, `Sources/rb/RBMain.swift` verteilt ihn.
- **Mac-App:** `App/Mac/ItemInspectorView.swift` zeigt den Menüeintrag über `SessionResume.last` und `store.runRB(…, ["weiter", tag])`. Die App enthält keine eigene Logik zum Fortsetzen.
- **Tests:** `Tests/RelayboxCoreTests/SessionResumeTests.swift` deckt ab:
  - Form der ID, Notiztext mit ID, nachträgliches Ergänzen.
  - Neueste Sitzung je Rechner.
  - Argumente für neue und fortgesetzte Sitzungen.
  - Codex-Suche nach Ordner und Zeit, einschließlich `CODEX_HOME`.
  - agy nur bei genau einer geänderten Datei.
  - Wortlaut der Frage.

## Betroffene Dateien
Nicht sicher zuordenbar – die Arbeit an diesem Vorhaben begann, bevor Relaybox den Ausgangsstand vermerkt hat.

- `Sources/RelayboxCore/SessionResume.swift` – Kern des Vorhabens: Sitzungs-ID prüfen, letzte Sitzung finden, ID von Codex/agy nachträglich lesen, Sätze und `ItemNote.sessionID`/`addingSessionID`.
- `Sources/RelayboxCore/Models.swift` – Zusatz-Schlüssel `Sitzung` und `sessionID` in `sessionNoteText`/`WorkItem.sessionNote`.
- `Sources/RelayboxCore/AIRunner.swift` – `interactiveArguments` und `launchInteractive` mit `session:` für `--session-id`, `--resume`, `codex resume` und `--conversation`.
- `Sources/rb/WorkflowCommands.swift` – Frage zum Fortsetzen und nachträgliches Ergänzen der ID in `launchAI`, neuer Befehl `resumeAI` (`rb weiter`).
- `Sources/rb/RBMain.swift` – verteilt `weiter`/`fortsetzen`/`resume` an `resumeAI`.
- `Sources/RelayboxCore/CLIArguments.swift` – Eintrag des Befehls `rb weiter` mit `--modell`.
- `Sources/RelayboxCore/CLIHelp.swift` – Zeile zu `rb weiter` in der Hilfe.
- `App/Mac/ItemInspectorView.swift` – Menüeintrag „Letzte Sitzung fortsetzen“, ruft `rb weiter` auf.
- `README.md` – Abschnitt „Sitzungen fortsetzen und Übergabe“ und Befehlsliste.
- `Tests/RelayboxCoreTests/SessionResumeTests.swift` – Tests zu ID, Notiz, Auswahl, Argumenten und Suche in den Dateien von Codex und agy.

## Prüfergebnisse
Keine Prüfung vermerkt.

## Abnahmekriterien
Keine.

## Offene Punkte
- Ob die Aufrufe `codex resume <ID>`, `agy --conversation <ID>` und `claude --session-id`/`--resume` mit den echten KI-CLIs funktionieren, ist im Projekt nicht als echter Lauf belegt. Anders als beim Bau- und Lese-Aufruf (`buildVerified`, `readOnlyVerified`) gibt es dafür keinen Vermerk. Die Tests prüfen nur die Argumente.
- Die Speicherorte und Formate der Sitzungsdateien von Codex (`session_meta`, `payload.id`/`cwd`/`timestamp`) und agy (`~/.gemini/antigravity-cli/conversations/<ID>.db`) sind Annahmen über fremde Programme. Ändern diese ihr Format, findet `discover` nichts, und die nächste Sitzung beginnt neu.
- agy: Laufen zwei Sitzungen gleichzeitig, wird keine ID gemerkt.
- Wie sich die Pfadsuche (`~/.codex`, `~/.gemini/…`) unter Windows verhält, ist nicht vermerkt. `discover` verwendet `RelayboxPaths.home`, aber ob die KIs dort ablegen, ist nicht geprüft.
- Wird die ID nachträglich ergänzt und schlägt das Schreiben fehl, wird das still übergangen. Es gibt keinen Hinweis.
- Fürs Vorhaben sind weder Abnahmekriterien noch Prüfergebnisse noch die Bau-KI vermerkt.
- Im Cockpit gibt es keinen eigenen Eintrag „Weiterarbeiten“. Nur die Frage beim Start greift dort. Ob das so gewollt ist, ist nicht dokumentiert.
