# Eine Fassung veröffentlichen

So entsteht eine neue Fassung von Relaybox: die signierte und notarisierte Mac-App als ZIP auf den GitHub Releases, daneben `rb` für Windows als `Relaybox-windows-x64.zip` (gebaut und gepackt von der CI, nicht signiert). Unter Linux gibt es keinen Binär-Download – dort baut jeder aus dem Klon (`git pull && ./scripts/install-linux.sh`).

Veröffentlichen (Tag, Release, Push) nur mit Freigabe des Eigentümers. Signieren und Notarisieren nur, wenn jemand am Mac sitzt – der Schlüsselbund fragt nach.

## Voraussetzungen (einmalig)

- Xcode (passend zu `App/project.yml`) und XcodeGen (`brew install xcodegen`).
- Eine Signatur-Identität „Developer ID Application“ im Schlüsselbund (aus dem Apple-Developer-Konto). Ihren Namen zeigt `security find-identity -v -p codesigning`.
- Ein Profil für die Notarisierung: `xcrun notarytool store-credentials <Profilname>` (fragt nach Apple-Account, Team und app-spezifischem Kennwort und legt sie im Schlüsselbund ab).
- `gh` (GitHub CLI), angemeldet, für das Release.
- **Geforderte Prüfungen auf GitHub** (eine Einstellung des Eigentümers, steht nicht im Repo; eingerichtet als Ruleset „main: CI muss grün sein“ unter *Settings › Rules › Rulesets*): Auf `main` landet nur ein Stand, für den diese Prüfungen grün sind: `test-linux (swift:6.0-jammy)`, `test-linux (swift:6.2-noble)`, `test-macos`, `test-windows`, `dienst-image`. Dazu sind Löschen und Force-Push auf `main` gesperrt. Folge: Direkt auf `main` geht kein Commit – auch die Fassung (Schritt 1) wird im Branch des Pull Requests angehoben und kommt mit dem Merge. `test-windows` braucht rund 17 Minuten (RF-46).

Namen von Identität und Profil gehören nie ins Repo; das Skript liest sie aus der Umgebung.

## Ablauf

1. **Fassung anheben – an beiden Stellen:** `Sources/RelayboxCore/Version.swift` (`RelayboxVersion.current`) und `App/project.yml` (`MARKETING_VERSION`). `swift test` vergleicht beide. Die Änderungen der Fassung für die Release-Notizen festhalten und alles im Branch des Pull Requests committen; nach grüner CI mergen und `main` holen – Schritt 2 läuft auf dem gemergten Stand.
2. **Bauen, signieren, notarisieren, packen:**
   ```bash
   RELAYBOX_SIGN_IDENTITY="<Name der Identität>" RELAYBOX_NOTARY_PROFILE="<Profilname>" scripts/release-mac.sh
   ```
   Das Skript bricht ab, wenn die Versionsnummern nicht übereinstimmen, die Arbeitskopie geänderte Dateien hat, der Tag `v<Fassung>` schon existiert oder eine Variable fehlt. Dann: `swift test`, Release-Build der App, Signieren mit Hardened Runtime von innen nach außen (erst das eingebettete `rb`, dann die App), Packen nach `build/Relaybox-<Fassung>.zip`, Notarisieren, Ticket anheften (`stapler`), neu packen, Prüfung mit `spctl`.
3. **Tag und Release von Hand** – das Skript nennt am Ende genau diese Befehle. Beide unmittelbar nacheinander ausführen: `rb update` sieht die neue Fassung, sobald der Tag auf GitHub liegt (siehe unten).
   ```bash
   git tag v<Fassung> && git push origin v<Fassung>
   gh release create v<Fassung> build/Relaybox-<Fassung>.zip --title "Relaybox <Fassung>" --notes-file <Änderungen>
   ```
4. **Windows-Paket dazulegen.** Der Push des Tags startet die CI; ihr Job `test-windows` baut `rb` für Windows, packt `Relaybox-windows-x64.zip` (`scripts/paket-windows.ps1`: `rb.exe`, die DLLs der Swift-Laufzeit und der C/C++-Laufzeit, `LICENSE`, `HINWEISE-Swift-Laufzeit.txt`) und legt es als Artefakt `Relaybox-windows-x64` ab – nur, wenn jeder Schritt des Jobs grün war (Tests, Rauchtests, Installationsskript); bei einem roten Windows-Lauf gibt es das Artefakt nicht. Seit RF-46 ist der Job Pflicht: Ist er rot, ist der ganze Lauf rot. Vor dem Herunterladen trotzdem den Job selbst ansehen – `gh run view <Lauf-ID> --json jobs` muss für `test-windows` `"conclusion": "success"` zeigen.
   ```bash
   gh run list --workflow ci.yml --event push --commit "$(git rev-parse 'v<Fassung>^{commit}')"
   gh run view <Lauf-ID> --json jobs --jq '.jobs[] | select(.name == "test-windows") | .conclusion'   # muss „success“ sein
   gh run download <Lauf-ID> --name Relaybox-windows-x64 --dir build/windows
   gh release upload v<Fassung> build/windows/Relaybox-windows-x64.zip
   ```
   Die Windows-ZIP immer erst **nach** dem Anlegen des Releases hochladen, nie im selben `gh release create`: Die Mac-App nimmt den ersten Anhang, der auf `.zip` endet (siehe unten).
5. **Abbild des Relaybox-Dienstes aus dem Tag bauen und prüfen** (es wird nicht in eine Registry gestellt; das Release nennt nur den Bauweg):
   ```bash
   git checkout v<Fassung>
   docker build -f packaging/dienst/Dockerfile -t relaybox-dienst:v<Fassung> .
   docker run --rm relaybox-dienst:v<Fassung> --version
   git checkout -
   ```
   Erwartet: die neue Fassung. Der CI-Job `dienst-image` baut das Abbild bei jedem Lauf ebenso; dieser Schritt prüft den Stand des Tags auf dem eigenen Rechner.
6. **Homebrew-Cask nachziehen** (Tap `WombatFirst220/homebrew-relaybox`, Datei `Casks/relaybox.rb`): `version` auf die neue Fassung, `sha256` auf `shasum -a 256 build/Relaybox-<Fassung>.zip`, committen und pushen. Prüfen:
   ```bash
   brew update && brew audit --cask --online wombatfirst220/relaybox/relaybox && brew fetch --cask wombatfirst220/relaybox/relaybox
   ```
   `brew fetch` lädt die ZIP aus dem Release und vergleicht die Prüfsumme. Der Cask muss auf die ZIP **mit** angeheftetem Notar-Ticket zeigen – also die Datei, die im Release liegt.
7. **Windows-Installation gegen das veröffentlichte Release prüfen** – auf einem Windows-Rechner (eine VM genügt) in PowerShell:
   ```powershell
   irm https://raw.githubusercontent.com/WombatFirst220/relaybox/main/scripts/install-windows.ps1 | iex
   ```
   Erwartet: „Relaybox <Fassung> ist installiert. …“; danach in einem **neuen** Terminal `rb --version`.

Zum Probieren ohne Developer ID und ohne Apple: `RELAYBOX_SIGN_IDENTITY=- scripts/release-mac.sh --ohne-notar` (signiert nur ad hoc; so eine App startet nur auf diesem Mac und ist nicht zum Verteilen gedacht).

## Abmachung für die Update-Suche

Die App fragt GitHub nach dem neuesten Release, `rb update` nach den Tags (`Sources/RelayboxCore/GitHubUpdater.swift`). Damit beide eine Fassung finden:

- Tag `vX.Y.Z` (mit `v`, drei Zahlen).
- Anhang `Relaybox-X.Y.Z.zip`. Ab 1.1.1 nimmt die App genau diesen Anhang (sonst die erste ZIP/DMG, die nicht das Windows-Paket ist). Fassungen bis 1.1.0 nehmen den **ersten** Anhang, der auf `.zip` oder `.dmg` endet – und GitHub sortiert die Anhänge nach dem Namen, nicht nach dem Hochladen. Deshalb heißt das Windows-Paket `Relaybox-windows-x64.zip`: Es steht hinter `Relaybox-X.Y.Z.zip` (bis 1.1.0 hieß es `rb-windows-x64.zip` und stand davor). Nach dem Hochladen prüfen: `gh api repos/WombatFirst220/relaybox/releases/latest --jq '.assets[].name'` – die Mac-ZIP zuerst. Das Installationsskript für Windows lädt die ZIP über `releases/latest/download/Relaybox-windows-x64.zip` – der Name muss genau so bleiben.
- Das Release **nicht** als „Pre-release“ markieren – sonst sieht die App es nicht.
- `rb update` meldet jeden Tag `vX.Y.Z` sofort als neue Fassung, auch wenn das Release dazu noch fehlt oder als „Pre-release“ markiert ist (unter macOS schickt es dann auf eine Seite, auf der noch die alte ZIP liegt). Deshalb Tag und Release direkt nacheinander anlegen und eine Vorabfassung nie als `vX.Y.Z` taggen, sondern mit Zusatz (`vX.Y.Z-beta.1`): Solche Tags bietet weder `rb update` noch die App jemandem an, der eine fertige Fassung nutzt.
