# Relaybox – Hinweise für KI-Agenten

Relaybox ist ein schlankes Open-Source-Cockpit (MIT) für KI-Terminals (`claude`, `codex`, `agy`, `copilot`), Projekt-Backlogs und Multi-Rechner-Git-Sync unter **macOS & Linux**.

## Leitprinzipien

- **Kein autonomes Hintergrund-Bauen:** Relaybox startet keine Hintergrund-Agenten. Alle KI-Sitzungen laufen interaktiv und bewusst auf Auslösung des Nutzers.
- **Null Rechner-Kopplung:** Rechner kennen sich nicht untereinander (kein SSH, kein Tailscale, kein zentraler Server). Code reist über Git (`refs/relaybox/<Rechner>/<Branch>`; `rb sync` spult nur denselben Branch vor), das Backlog über den eigenen Sync-Ordner (kDrive, Nextcloud, Syncthing, Dropbox oder iCloud Drive).
- **Mac-App = 1:1 Spiegel der CLI (`rb`):** Keine doppelte Logik. Die Mac-App (`App/Mac/`) nutzt `RelayboxCore` für Pool/Sync/Ansicht und startet KI-Workflows direkt über das eingebettete `rb`-Binary.
- **Harte Antriebsregeln (`Sources/RelayboxCore/DriveRules.swift`):**
  - **Kreuz-Prüfung:** Der Prüfer darf niemals aus derselben Herstellerfamilie stammen wie der Entwicklungs-Antrieb. GitHub Copilot kann mit Modellen mehrerer Hersteller laufen, deren Wahl Relaybox nicht sieht: Copilot prüft deshalb nie, und für mit Copilot Gebautes verlangt `rb pruefen` die Angabe des Herstellers (`--entwickelt-mit claude|codex|agy`).
  - **Design & Assets:** Ausschließlich GPT (`codex`) oder Gemini (`agy`), niemals Claude.
- **Release per KI-Übergabe:** `rb release [Version]` übergibt den Release-Ablauf vollständig an die gewählte KI-Sitzung im Projektordner.

## Struktur

- `Sources/RelayboxCore/` – Plattformübergreifender Swift-6-Kern (macOS & Linux): `DriveRules`, `Models`, `TaskPool`, `PoolMigration`, `LegacyPoolImport`, `GitSync`, `AIRunner`, `GitHubUpdater`, `ProjectArchive` (+ `GitHubCLI`, `Trash`), `TerminalLaunch` (Terminal-Aufruf von `rb` aus der Mac-App: Shell-Quoting, AppleScript, `.command`-Datei), `SlowNotice` (Hinweis, wenn das Lesen des Pools länger dauert), `MachineRename` (Rechnername ändern; gesicherte Stände ziehen mit um).
- `Sources/rb/` – Natives Terminal-Cockpit (`RBMain`, `TUI`, `WorkflowCommands`, `ArchiveCommands`, `TerminalUI`).
- `App/Mac/` – Altlastenfreie SwiftUI-Mac-App (Menüleiste + 3 Spalten `Ideen | Bauen | Fertig` + Inspektor + 2 Einstellungs-Reiter).
- `Tests/RelayboxCoreTests/` – Unit-Tests für Antriebsregeln, Pool-CRUD, Prüf-Badges, Pool-Umzug und Update-Vergleich.

## Pflichtregeln für Änderungen

- **Öffentliches Open-Source-Repo (MIT):** Niemals Tokens, Schlüssel, Team-IDs, IPs, Hostnamen oder persönliche Pfade einchecken.
- **Sprache der Oberfläche:** Deutsch, klare Alltagssprache.
- **Vor jedem Commit prüfen:**
  - `swift test` muss grün sein.
  - Bei Änderungen an `App/Mac/`: `cd App && xcodegen generate && xcodebuild -project Relaybox.xcodeproj -scheme Relaybox build` muss grün sein.
- **Oberfläche prüfen:** Fensterbilder macht `scripts/fensterbild.sh <bild.png>` (baut den Debug-Build, Test-Pool mit erfundenen Projekten, nimmt nur das Relaybox-Fenster auf; `--help`). Zustände ohne Klick: `RELAYBOX_DEBUG_*` (nur Debug-Build, siehe `App/Mac/DebugStart.swift`), z. B. `RELAYBOX_DEBUG_AUSWAHL=archiv scripts/fensterbild.sh archiv.png --gh-attrappe ok`. Tastendrücke und Klicks ohne Bedienungshilfen-Freigabe: `RELAYBOX_DEBUG_TASTEN` (z. B. `text:Titel,return`, `menue:Neuer Bug`, `runter`/`hoch` (Pfeiltasten), `klick:390x288` – Punkte ab oben links im Hauptfenster, wie im Fensterbild; gehen innerhalb der App an das vorderste Fenster), Menüleiste als Text: `RELAYBOX_DEBUG_MENUE=1`. Was VoiceOver vom Hauptfenster bekommt (Rolle, Name, Wert, Tooltip; Bedienelemente ohne Namen mit `OHNE NAMEN`; dazu jede VoiceOver-Ansage als `Ansage: …`): `RELAYBOX_DEBUG_BEDIENHILFEN=1`. Eine Meldung unten im Fenster ohne Klick: `RELAYBOX_DEBUG_MELDUNG=<Text>`. Hell/dunkel ohne den Mac umzustellen: `RELAYBOX_DEBUG_ERSCHEINUNG=hell|dunkel`. Knöpfe, die das Terminal öffnen, starten dort nichts, sondern melden den Befehl als `Terminal: …`: `RELAYBOX_DEBUG_TERMINAL=protokoll` (setzt `scripts/fensterbild.sh` von selbst). Langsames Lesen des Pools nachstellen („Lade Pool …“, „Lese Pool …“): `RELAYBOX_DEBUG_LESEPAUSE=<Sek>`. Die Update-Suche ohne GitHub beantworten: `RELAYBOX_DEBUG_UPDATE=aktuell|neu:<Fassung>|fehler|suche` (setzt `scripts/fensterbild.sh` von selbst auf `aktuell`; beim Start fragt ein Debug-Build nie). GitHub wird dabei nie gefragt (`scripts/pruef-attrappen/gh`). Der Debug-Build heißt `dev.relaybox.mac.debug` und teilt keine Einstellungen mit einer installierten Relaybox. Das Terminal braucht dafür die Freigabe „Bildschirmaufnahme“.
- **Linux im Blick:** Keine C-Globalen wie `stderr`, `stdout` oder `environ` direkt referenzieren (Swift 6 auf Glibc bricht ab) – `Console.writeError` / `Console.flush` nutzen. Home nie über `NSHomeDirectory()` direkt, immer `RelayboxPaths.home` (Konfigurationsordner: `RelayboxPaths.configDir`). Kein FoundationNetworking/URLSession im Kern außerhalb von `#if canImport(Darwin)` – sonst hängt das Linux-Binary an libcurl. Lokal prüfen: `docker run --rm -v "$PWD":/src:ro -w /src swift:6.0-jammy swift test --scratch-path /tmp/b`.
- **Nie die echte Konfiguration anfassen:** Tests und Abnahmen setzen `RELAYBOX_CONFIG` (absoluter Pfad zur Konfigurationsdatei, sonst `~/.config/relaybox/config`) sowie `RELAYBOX_POOL`/`RELAYBOX_PROJECTS` auf Temp-Ordner. In XCTest hilft `TestEnvironment.isolateConfig(at:)` (stellt die Umgebung im `tearDown` wieder her).
- **Projektpfade im Pool** immer portabel speichern (`ProjectEntry.portablePath`), nie absolut – Benutzernamen unterscheiden sich je Rechner.
- **Updates:** Kommen ausschließlich über öffentliche GitHub Releases (`GitHubUpdater.swift`).
- **Archivieren (`ProjectArchive.swift`):** GitHub nur über `gh` (`GitHubCLI`, Runner in Tests austauschbar – Tests nie gegen echtes GitHub). Reihenfolge ist Pflicht: erst privat schalten, dann archivieren (archivierte Repos ändern ihre Sichtbarkeit nicht mehr); beim Reaktivieren nie die Sichtbarkeit ändern. Vorher prüfen, dass lokal nichts verloren geht (auch in weiteren Arbeitskopien per `git worktree`; `origin` muss das GitHub-Repo sein; scheitert ein git-Aufruf, wird abgelehnt); Ordner nur in den Papierkorb (`Trash`), nie hart löschen; das Backlog bleibt im Pool, der Archiv-Eintrag liegt unter `archive/<Name>.json`. Meldungen haben `hint` fürs Terminal und `appHint`/`appProblems` für die App (ohne `rb`-/`git`-/`gh`-Befehle); wo `message` englischen `gh`-Text oder Terminal-Worte enthält, sagt `appMessage` es in App-Worten, und `kind` sagt der App, welchen Knopf sie anbietet (Anleitung, Anmeldung im Terminal). Tests leiten `https://github.com/…` per `GIT_CONFIG_*`-insteadOf auf lokale Bare-Repos um – nie echte Netzwerk-Klone.
