# Eine Fassung veröffentlichen

So entsteht eine neue Fassung von Relaybox: die signierte und notarisierte Mac-App als ZIP auf den GitHub Releases. Unter Linux gibt es keinen Binär-Download – dort baut jeder aus dem Klon (`git pull && ./scripts/install-linux.sh`).

Veröffentlichen (Tag, Release, Push) nur mit Freigabe des Eigentümers. Signieren und Notarisieren nur, wenn jemand am Mac sitzt – der Schlüsselbund fragt nach.

## Voraussetzungen (einmalig)

- Xcode (passend zu `App/project.yml`) und XcodeGen (`brew install xcodegen`).
- Eine Signatur-Identität „Developer ID Application“ im Schlüsselbund (aus dem Apple-Developer-Konto). Ihren Namen zeigt `security find-identity -v -p codesigning`.
- Ein Profil für die Notarisierung: `xcrun notarytool store-credentials <Profilname>` (fragt nach Apple-Account, Team und app-spezifischem Kennwort und legt sie im Schlüsselbund ab).
- `gh` (GitHub CLI), angemeldet, für das Release.

Namen von Identität und Profil gehören nie ins Repo; das Skript liest sie aus der Umgebung.

## Ablauf

1. **Fassung anheben – an beiden Stellen:** `Sources/RelayboxCore/Version.swift` (`RelayboxVersion.current`) und `App/project.yml` (`MARKETING_VERSION`). `swift test` vergleicht beide. Die Änderungen der Fassung für die Release-Notizen festhalten und alles committen.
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

Zum Probieren ohne Developer ID und ohne Apple: `RELAYBOX_SIGN_IDENTITY=- scripts/release-mac.sh --ohne-notar` (signiert nur ad hoc; so eine App startet nur auf diesem Mac und ist nicht zum Verteilen gedacht).

## Abmachung für die Update-Suche

Die App fragt GitHub nach dem neuesten Release, `rb update` nach den Tags (`Sources/RelayboxCore/GitHubUpdater.swift`). Damit beide eine Fassung finden:

- Tag `vX.Y.Z` (mit `v`, drei Zahlen).
- Anhang `Relaybox-X.Y.Z.zip` (die App nimmt den ersten Anhang, der auf `.zip` oder `.dmg` endet).
- Das Release **nicht** als „Pre-release“ markieren – sonst sieht die App es nicht.
- `rb update` meldet jeden Tag `vX.Y.Z` sofort als neue Fassung, auch wenn das Release dazu noch fehlt oder als „Pre-release“ markiert ist (unter macOS schickt es dann auf eine Seite, auf der noch die alte ZIP liegt). Deshalb Tag und Release direkt nacheinander anlegen und eine Vorabfassung nie als `vX.Y.Z` taggen, sondern mit Zusatz (`vX.Y.Z-beta.1`): Solche Tags bietet weder `rb update` noch die App jemandem an, der eine fertige Fassung nutzt.
