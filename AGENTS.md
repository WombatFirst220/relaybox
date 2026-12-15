# Relaybox – Hinweise für KI-Agenten

Relaybox ist ein schlankes Open-Source-Cockpit (MIT) für KI-Terminals (`claude`, `codex`, `agy`, `copilot`), Projekt-Backlogs und Multi-Rechner-Git-Sync unter **macOS & Linux**.

## Leitprinzipien

- **Kein autonomes Hintergrund-Bauen:** Relaybox startet keine Hintergrund-Agenten. Alle KI-Sitzungen laufen interaktiv und bewusst auf Auslösung des Nutzers.
- **Null Rechner-Kopplung:** Rechner kennen sich nicht untereinander (kein SSH, kein Tailscale, kein zentraler Server). Code reist über Git (`refs/relaybox/<Rechner>`), das Backlog über den eigenen Sync-Ordner (kDrive, Nextcloud, Syncthing, Dropbox oder iCloud Drive).
- **Mac-App = 1:1 Spiegel der CLI (`rb`):** Keine doppelte Logik. Die Mac-App (`App/Mac/`) nutzt `RelayboxCore` für Pool/Sync/Ansicht und startet KI-Workflows direkt über das eingebettete `rb`-Binary.
- **Harte Antriebsregeln (`Sources/RelayboxCore/DriveRules.swift`):**
  - **Kreuz-Prüfung:** Der Prüfer darf niemals aus derselben Herstellerfamilie stammen wie der Entwicklungs-Antrieb.
  - **Design & Assets:** Ausschließlich GPT (`codex`) oder Gemini (`agy`), niemals Claude.
- **Release per KI-Übergabe:** `rb release [Version]` übergibt den Release-Ablauf vollständig an die gewählte KI-Sitzung im Projektordner.

## Struktur

- `Sources/RelayboxCore/` – Plattformübergreifender Swift-6-Kern (macOS & Linux): `DriveRules`, `Models`, `TaskPool`, `PoolMigration`, `GitSync`, `AIRunner`, `GitHubUpdater`.
- `Sources/rb/` – Natives Terminal-Cockpit (`RBMain`, `TUI`, `WorkflowCommands`, `TerminalUI`).
- `App/Mac/` – Altlastenfreie SwiftUI-Mac-App (Menüleiste + 3 Spalten `Ideen | Bauen | Fertig` + Inspektor + 2 Einstellungs-Reiter).
- `Tests/RelayboxCoreTests/` – Unit-Tests für Antriebsregeln, Pool-CRUD, Prüf-Badges, Pool-Umzug und Update-Vergleich.

## Pflichtregeln für Änderungen

- **Öffentliches Open-Source-Repo (MIT):** Niemals Tokens, Schlüssel, Team-IDs, IPs, Hostnamen oder persönliche Pfade einchecken.
- **Sprache der Oberfläche:** Deutsch, klare Alltagssprache.
- **Vor jedem Commit prüfen:**
  - `swift test` muss grün sein.
  - Bei Änderungen an `App/Mac/`: `cd App && xcodegen generate && xcodebuild -project Relaybox.xcodeproj -scheme Relaybox build` muss grün sein.
- **Updates:** Kommen ausschließlich über öffentliche GitHub Releases (`GitHubUpdater.swift`).
