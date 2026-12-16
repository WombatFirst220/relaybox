# Relaybox – Featureplan (Team-Backlog, Windows, Relaybox-Dienst, Claude Design, Sync-Platzhalter)

**Stand:** Commit `ac04b2c` (Branch `plan/features-2` = `main` + „Archiv: Stand holen räumt Ordner archivierter Projekte auch auf den anderen Rechnern in den Papierkorb“) · erstellt am 16.12.2026 · Relaybox 1.0.1

## Zusammenfassung

Fünf Wünsche wurden aus vier Blickwinkeln analysiert (Code gelesen, Hersteller-Doku und Quelltexte recherchiert, nichts am Repo geändert, keine KI-CLI mit Auftrag gestartet) und hier zu 67 Umsetzungskarten in vier Stapeln aufbereitet:

- **Sync-Platzhalter (Stapel A):** kDrive „Lite Sync“ hält beim **Öffnen** eines Platzhalters den ganzen Prozess an (`SIGSTOP`, ohne Zeitgrenze) – deshalb blieb `rb` stumm stehen, und der Hinweis-Timer aus RB-121 stand mit. Abhilfe ist „erst ansehen, dann öffnen“: Der Status steht in einem Datei-Attribut, das sich lesen lässt, ohne die Datei zu öffnen. iCloud und andere Dienste blockieren nur den lesenden Thread; dort hilft eine Zeitgrenze. Unter Linux verschwinden Nextcloud-Platzhalter (`….json.nextcloud`) heute still, eine Platzhalter-`projects.conf` gilt als leere Projektliste.
- **Claude Design (Stapel A):** `/design` ist ein mitgelieferter Befehl von Claude Code (ab 2.1.265), kein eigenes Programm; der Entwurf erscheint als Seite bei claude.ai, nicht als Datei im Projekt. Die Design-Rolle bekommt einen eigenen Typ mit drei Fällen (codex, agy, claude-design) – Claude Code selbst bleibt schon vom Typ her gesperrt.
- **Team-Backlog (Stapel B):** Alle rund 70 Aufrufstellen gehen über `TaskPool` mit `project:`. Eine Weiche dort (Pool-Ordner oder kleine eigene Kopie des Zweigs `relaybox/backlog`) erreicht `rb`, Cockpit und App ohne Umbau der Aufrufer. Zusammengeführt wird je Vorhaben mit der vorhandenen Logik `TaskPool.mergeAll`, hochgeladen nie mit `--force`.
- **Windows (Stapel C):** Hart POSIX sind sechs Dateien; Tasten-Decoder, Pool und Git-Logik bleiben. Nötig sind eine kleine Plattform-Schicht, Pfadregeln für zwei Welten und ein zweiter Terminal-Treiber. Auf Windows wurde nichts ausgeführt – der Stapel beginnt nach drei Karten für alle Systeme mit einem Spike in der CI.
- **Relaybox-Dienst (Stapel D):** eigenes Programm `rb-dienst` im selben Paket, ohne fremde Pakete (auch der kleine Web-Server). Der Zustand reist als Verlaufs-Marker `[dienst:…]` im Vorhaben. `rb` und die App starten nie einen Bau.

Die Analyse-Notizen lagen in einem flüchtigen Ordner; alles Wesentliche (Datenformate, Texte, Quellen) steht deshalb in diesem Plan.

## Hinweise für die Umsetzung

- Stapel für Stapel, Karten in der angegebenen Reihenfolge, **je Karte ein Commit** (`RF-<Nr>: …`). Keine parallelen Agenten auf denselben Dateien. Jeder Stapel ist für sich auslieferbar; innerhalb von Stapel C sind RF-32 – RF-34 (alle Systeme) auch ohne den Rest auslieferbar.
- Nach jeder Karte: `swift test` (macOS) und `docker run --rm -v "$PWD":/src:ro -w /src swift:6.0-jammy swift test --scratch-path /tmp/b` (Linux); bei Änderungen an `App/Mac`: `cd App && xcodegen generate && xcodebuild -project Relaybox.xcodeproj -scheme Relaybox build`.
- **Windows:** Lokal (macOS/Linux) prüfbar ist alles, was als reine Funktion mit `style: .windows` bzw. eingespritzten Abfragen geschrieben ist (`PathRules`, `findBinary`, Startentscheidung, `WindowsConsoleInput`, `sameFolder`, Farberkennung). **Nur in der CI** (Job `test-windows`) prüfbar: Bauen, `swift test`, `Shell` mit Job-Objekt, Papierkorb, Paket-Rauchtest. **Nur von Hand** am echten Windows: Cockpit, KI-Start, Zwischenablage, Platzhalter (RF-47). Ein Windows-Lauf dauert geschätzt 15–25 Minuten – vor jedem Push die reinen Tests lokal grün haben.
- **Nie am echten Pool und nie an der echten Konfiguration prüfen:** `RELAYBOX_POOL`, `RELAYBOX_PROJECTS`, `RELAYBOX_CONFIG` und (ab RF-14) `RELAYBOX_STATE` auf Temp-Ordner mit erfundenen Projekten; für den Dienst zusätzlich `RELAYBOX_DIENST_CONFIG`. Cockpit im Pseudo-Terminal (Python `pty`); Mac-App nur über `scripts/fensterbild.sh`.
- **Nie in einem echten Sync-Ordner prüfen.** Platzhalter werden über `RELAYBOX_DEBUG_NUR_ONLINE` und `RELAYBOX_DEBUG_LESEPAUSE` nachgestellt (RF-1, RF-3). Die Wirklichkeitsprobe in einem Wegwerf-Ordner eines kDrive-/iCloud-Ordners macht nur die Hauptsitzung mit ausdrücklicher Freigabe.
- **KI-CLIs nur als Attrappen:** kleines Skript namens `claude`/`codex`/`agy`/`gh` vorn im `PATH`, das Argumente protokolliert und eine vorgegebene Ausgabe/Exit-Code liefert (`scripts/pruef-attrappen/`). Achtung: `AIRunner.findBinary` sucht zusätzlich in festen Ordnern. **Keine echten KI-CLI-Läufe mit Auftrag** – nur `--help`/`--version`. Die drei Probelauf-Karten (RF-13, RF-31, RF-67) sind gesperrt, bis der Eigentümer sie freigibt, und laufen dann nur in einem Wegwerf-Repo.
- Git-Tests nur gegen lokale Bare-Repos in Temp-Ordnern (`GIT_CONFIG_*`-insteadOf wie in `ProjectArchiveTests`), nie echte Netzwerk-Klone; `GIT_CONFIG_GLOBAL` auf eine Testdatei.
- Zeilennummern beziehen sich auf den Stand oben; maßgeblich ist der genannte Funktions-/Textanker.
- Alles frei von persönlichen Werten: Beispiele heißen `wetterstation`, `bauserver`, `buero-mac`, „Anna“/„Ben“, `example.ts.net`, `<VPN-Adresse>`.
- Version (`Version.swift` und `App/project.yml`) erst beim Veröffentlichen eines Stapels ändern. **Push, Pull Request und Release nur mit Freigabe des Eigentümers.**

## Entscheidungen des Eigentümers (fest)

1. **Team-Backlog:** je Projekt die Einstellung „Backlog: privat im Pool | gemeinsam im Projekt-Repo“. Gemeinsam = die Vorhaben liegen als Dateien auf einem eigenen Zweig des Projekt-Repos und reisen mit git über den Server des Projekts (GitHub oder ein Firmen-TFS/Azure DevOps Server, der nur per VPN erreichbar ist). Mehrere Personen arbeiten daran. Eine Datei je Vorhaben.
2. **Windows:** natives `rb` + Cockpit, eigener Build, CI-Job auf Windows. Keine Windows-App.
3. **Relaybox-Dienst (`rb-dienst`):** freiwillig, eigenes Programm – nicht Teil von `rb`. Läuft, wo man ihn startet (z. B. LXC/Docker unter Linux), ist ein weiterer Rechner am Pool und darf je Projekt nur mit ausdrücklicher Erlaubnis bauen. Er nimmt freigegebene Vorhaben, baut in eigener Arbeitskopie mit einer KI-CLI, lässt eine KI eines anderen Herstellers prüfen, lädt einen Zweig / Vorschlag zum Übernehmen hoch, führt auf Wunsch einen eingestellten Auslieferungs-Befehl aus und schreibt Notizen ins Vorhaben. Aufträge vom Handy über eine kleine Web-Seite des Dienstes, nur per VPN/Tailscale erreichbar und mit Zugangscode geschützt. Die KI-CLIs werden einmal im Container vom Nutzer angemeldet; von einem Mac wird nichts durchgereicht.
4. **Claude Design:** neue wählbare Design-KI = der Befehl `/design` von Claude Code. Claude Code ohne `/design` bleibt für Design gesperrt.
5. **Sync-Platzhalter:** `rb` und App dürfen nie still hängen: erkennen, Lesen zeitlich begrenzen, sagen, dass der Pool-Ordner „immer lokal“ sein muss – für kDrive, iCloud, OneDrive, Dropbox und ähnliche.

## Entscheidungen des Planers (mit Grund)

**Allgemein**

1. **Reihenfolge A → B → C → D.** A ist klein und behebt einen beobachteten Hänger. B vor D, weil der Dienst Vorhaben dann von Anfang an über dieselbe Weiche liest (kein Umbau). C vor D, weil D die Umbauten an `Shell` (Umgebung je Aufruf, Gruppen-Ende) aus C braucht.
2. **Neuer Zustandsordner je Rechner** `RelayboxPaths.stateDir` (`~/.local/state/relaybox`, Linux `$XDG_STATE_HOME/relaybox`, Windows `%LOCALAPPDATA%\Relaybox\state`; Umleitung `RELAYBOX_STATE`). Grund: Die Backlog-Kopie ist ein git-Repo und darf weder im Sync-Ordner noch im Projektordner liegen.

**Sync-Platzhalter**

3. **Erst ansehen, dann öffnen; die Zeitgrenze ist nur das zweite Netz.** Grund: Bei kDrive steht der ganze Prozess, jeder Wächter im selben Prozess steht mit. Damit ist Entscheidung 7 des Verbesserungsplans („iCloud-Platzhalter werden nicht eigens erkannt“) **abgelöst**.
4. **Zeitgrenze 5 Sekunden je Pool-Datei, ein dauerhafter Lese-Thread mit Auftragsschlange** (nicht ein Thread je Datei). Nach der ersten überschrittenen Grenze öffnet der Lauf keine Pool-Datei mehr und meldet den Rest sofort. Grund: sonst wartet `rb` n × 5 s; ein Thread je Datei kostet bei großen Pools messbar.
5. **`IOPOL_MATERIALIZE_DATALESS_FILES_OFF` wird nicht benutzt.** Grund: Wirkung und Fehlernummer sind unbelegt; Erkennung über `SF_DATALESS` plus Zeitgrenze reichen.
6. **Nur-online-Vorhaben werden nicht angezeigt, aber gezählt und gemeldet;** Schreiben auf ein solches Vorhaben wird abgelehnt. Grund: Anzeigen hieße öffnen.
7. **`rb pool laden` kommt als P3-Karte, ein Knopf „Jetzt laden“ in der App nicht.** Grund: „immer lokal“ ist die Dauerlösung; die App soll nichts im Hintergrund laden.
8. **Finder-Wortlaut für iCloud:** „Download behalten“. Der Text steht an genau einer Stelle (`PoolPresenceNotice`); die Hauptsitzung sieht ihn bei der Abnahme auf einem deutschen macOS nach.

**Claude Design**

9. **Eigener Typ `DesignDrive`** statt eines fünften `DriveKind`. Grund: `DriveKind.allCases` speist Bau-, Plan- und Prüf-Listen; ein vergessener Filter machte Claude Design zur Bau- oder Prüf-KI.
10. **`rb bild` läuft auch mit Claude Design** – mit dem Hinweis, dass keine Bilddatei im Projekt landet. Grund: Der Eigentümer hat Claude Design für Design-Aufgaben erlaubt; ein stilles Ausweichen auf eine andere KI wäre überraschend.
11. **Jede Design-Sitzung an einem Vorhaben zählt für die Kreuz-Prüfung** (`[entwickelt-mit:<cli>] Design-Sitzung gestartet`, für Claude Design `claude`). Grund: In derselben Sitzung kann die KI den Entwurf umsetzen. Folge, bewusst hingenommen: Haben drei Hersteller an einem Vorhaben gearbeitet, bleibt kein Prüfer (bestehende Regel).
12. **Aufruf `claude "/design <Auftrag>"`**, gebildet an einer Stelle (`DesignDrive.firstPrompt`). Für den interaktiven Erstauftrag ist das nicht wörtlich belegt → Probelauf RF-13 mit Freigabe; der Ausweichtext ohne Schrägstrich ist dort vorbereitet.
13. **Geprüft wird nur die Version von Claude Code (≥ 2.1.265).** Plan, Anmeldeart und Organisations-Schalter sagt Claude Code selbst in der Sitzung.
14. **Claude Design gibt es nie im Dienst** (läuft nicht ohne Dialog).

**Team-Backlog**

15. **Ablage: eigene kleine Kopie nur des Backlog-Zweigs** (`<Zustandsordner>/backlogs/<Projekt>/`, `git clone --single-branch`). Verworfen: weitere Arbeitskopie im Projekt (sichtbar in `git branch`, stört die Archiv-Prüfungen) und Plumbing im Projekt-Repo (ein Fehler träfe das Repo des Nutzers; `merge-tree --write-tree` fehlt in git 2.34). Grund: Der Projektordner bleibt völlig unberührt, und es geht auch ohne geklontes Projekt.
16. **Zweig `relaybox/backlog`, ohne gemeinsame Geschichte mit dem Code**; anderer Name nur als Ausweg (`--zweig`). Lokaler Zustand liegt **nie** unter `refs/relaybox/` (das `fetch --prune` in `GitSync.sync` löscht dort Refs, die es nur lokal gibt – nachgestellt).
17. **Einstellung im Pool** unter `organize.json › backlogs` (ältere Fassungen erhalten unbekannte Schlüssel). Kolleginnen mit eigenem Pool erfahren es aus `refs/remotes/origin/relaybox/backlog` im Projektordner – ohne Netz.
18. **`TaskPool` ruft nie git auf.** Übertragen wird an festen Momenten (nach ändernden `rb`-Befehlen, bei „Stand holen“/„Stand sichern“, in der App 2 s nach der letzten Änderung). **Reine Lese-Befehle gehen nie ins Netz**; ist der letzte Abgleich älter als eine Stunde, sagt eine Zeile das. Grund: `rb ideen` darf ohne VPN nicht warten. Das ist Abgleich, kein Bauen – „kein Hintergrund-Bauen“ bleibt unberührt.
19. **Zusammenführen je Vorhaben mit `TaskPool.mergeAll`, nie git-Textmerge, nie `--force`,** höchstens 3 Runden, Netz-Zeitgrenze 20 s (fest). Die ungesicherte Backlog-Kopie ist die Warteschlange für „ohne VPN“.
20. **Nummern:** Was auf dem Server liegt, bleibt. Nur lokal neue, noch nicht übertragene Vorhaben werden umnummeriert (Kennzeichen „wartet“). `renumberDuplicates` („das ältere behält“) gilt nur noch für private Projekte. Grund: Uhren verschiedener Personen; übertragene Nummern stehen schon in Commit-Texten.
21. **Person** aus `git config user.name` (kein Eingabefeld, keine E-Mail in den JSON-Dateien). Die Kreuz-Prüfung gilt damit über Personen hinweg.
22. **Features** bekommen ein optionales Feld `updated`; die neuere Fassung gewinnt, ohne Datum die des Servers.
23. **`rb vorschlagen` im gemeinsamen Backlog fragt vor dem Übertragen** („… ins gemeinsame Backlog übertragen? [J/n]“, Dateiende = nein). Grund: KI-Ideen landen sonst ungefragt bei allen.
24. **Kein Hinweis-Vorhaben für ältere Fassungen.** Stattdessen meldet die neue Fassung „<n> Vorhaben liegen noch privat im Pool“ und bietet die Übernahme an; die Doku sagt, dass alle eigenen Rechner zuerst aktualisiert werden. Grund: Ein künstliches Vorhaben verschmutzt das Backlog.
25. **Anhänge im gemeinsamen Backlog höchstens 2 MB je Datei** (fest). Grund: git vergisst nichts.
26. **Fremde Git-Server:** Der Ausweich für fehlendes `git push --atomic` wird gebaut (belegt). Ob TFS/Azure DevOps Server eigene Refs `refs/relaybox/*` annimmt, ist nirgends dokumentiert → Probelauf RF-31 mit Freigabe; der Ausweichweg „Stand sichern als Zweig“ wird **nur** gebaut, wenn der Probelauf eine Ablehnung zeigt. Das gemeinsame Backlog ist davon unabhängig (normaler Zweig).
27. **Archivieren bleibt GitHub-only;** wartende Änderungen am gemeinsamen Backlog blockieren es.
28. **Sperre** je Projekt (`flock`, unter Windows `LockFileEx`) um jeden Schreibweg in ein gemeinsames Projekt und um das Übertragen, mit 10 s Zeitgrenze. Grund: Ein `git reset` im Übertragen verlöre sonst eine gleichzeitig geschriebene Datei.

**Windows**

29. **Mindestsystem Windows 11 und Windows 10 22H2, nur x64.** ARM64 später (x64 läuft dort in der Emulation).
30. **Ordner:** Konfiguration `%LOCALAPPDATA%\Relaybox` (nicht Roaming: die Datei enthält Rechnername und Pfade dieses einen Rechners); Projekte-Ordner `%USERPROFILE%\Developer` wie auf Mac/Linux (eine Doku für alle; änderbar mit `rb pool projekte`).
31. **Paket: ZIP mit `rb.exe` und Laufzeit-DLLs, Installation per PowerShell-Skript.** Kein statisches Linken (in stabilen Toolchains unbelegt), keine Signatur und kein winget in der ersten Fassung. Grund: Ein Zertifikat kostet Geld und gehört nicht ins Repo; das Skript umgeht die Browser-Warnung.
32. **`.cmd`/`.bat`-Verknüpfungen werden nie mit freiem Text gestartet** (klare Ablehnung mit Hinweis); `.exe` hat Vorrang. Das Auflösen von npm-Verknüpfungen kommt nicht in diese Runde. Grund: Auftragstexte stammen aus dem geteilten Pool; über `cmd.exe` wäre Befehlseinschleusung möglich.
33. **Pfadregeln für zwei Welten gelten auf allen Systemen** und werden vor der ersten Windows-Fassung ausgeliefert. Grund: Ein Eintrag `C:\…` im Pool würde auf einem Mac heute als relativer Ordner geklont.
34. **Erst Spike, dann Umsetzung;** der CI-Job darf anfangs `continue-on-error` haben. **Ohne Abnahme von Hand (RF-47) erscheint keine Windows-Fassung.**
35. **`rb-dienst` gibt es nicht für Windows** (im Manifest ausgenommen).
36. **Papierkorb unter Windows:** Ist nicht sicher, dass der Ordner wirklich im Papierkorb landet, bleibt er liegen.

**Relaybox-Dienst**

37. **Eigener kleiner HTTP/1.1-Server, keine fremden Pakete.** Grund: Jede Abhängigkeit träfe auch `rb`, die App und `install-linux.sh` (Vapor 26, Hummingbird 15 Paket-Einträge; FlyingFox verlangt ab 0.28 Swift-Tools 6.2, die CI prüft 6.0).
38. **Zustand als Verlaufs-Marker `[dienst:…]`, keine neuen Felder am Vorhaben.** Grund: Ältere Fassungen werfen unbekannte Felder beim Speichern weg; Notizen überleben Speichern und Zusammenführen.
39. **Erlaubnis ist zweiseitig:** Das Projekt erlaubt den Dienst (`dienst.json` beim Projekt), **und** der Dienst führt das Projekt in seiner lokalen Liste `PROJEKTE=`. Grund: Beim gemeinsamen Backlog kann jeder mit Schreibrecht die Projekt-Seite setzen.
40. **Eine Freigabe nennt immer den Dienst.** Die Belegung (Lauf-Datei + 30 s Setzzeit) schützt gegen Neustart und gegen einen Menschen, der dasselbe Vorhaben gerade baut.
41. **Der Auslieferungs-Befehl steht nur in der lokalen Konfiguration des Servers, nie im Pool oder Repo.** Ausgeliefert wird nach bestandener Prüfung vom **nicht übernommenen** Zweig (gedacht für Test-/Vorschau-Umgebungen), nie ohne Prüfung, nie von selbst wiederholt; Standard aus.
42. **Der Dienst übernimmt nie selbst.** Er lädt einen Zweig hoch und legt – auf GitHub – einen Vorschlag zum Übernehmen an; „Fertig“ setzt ein Mensch.
43. **Eine Nachbesser-Runde** nach „Zurückgegeben“ als Standard; ein Lauf zur selben Zeit.
44. **Copilot ist als Bau-KI des Dienstes gesperrt** (Hersteller des Modells nicht erkennbar).
45. **Unbelegte KI-Aufrufe bleiben gesperrt:** Je KI steht im Code, ob der Bau-Aufruf im echten Lauf belegt ist (anfangs keiner). Unbelegte startet der Dienst nur mit `UNBELEGTE_KI="ja"` in seiner Konfiguration. Belegt wird in RF-67.
46. **Pool auf dem Server:** Der Dienst arbeitet mit jedem Ordner, den ein Sync-Programm ohne Bildschirm abgleicht (Syncthing, Nextcloud); für kDrive ist das unbelegt und wird nicht zugesagt. Für Projekte mit gemeinsamem Backlog geht es ganz ohne Pool (RF-66).
47. **Anmeldung:** Die Anleitung gibt die Empfehlung der Hersteller wieder (Server: API-Schlüssel; Abo-Anmeldung ist für die eigene, einzelne Nutzung gedacht; mehrere Personen über einen Dienst: API-Schlüssel) – mit Links, ohne eigene Auslegung.
48. **Leitsatz neu gefasst:** „Kein Hintergrund-Bauen in `rb` und der App“ – selbstständiges Bauen gibt es nur im getrennten Programm `rb-dienst`.

## Offene Risiken

- **Nichts hiervon ist im echten Lauf belegt:** kDrive-Verhalten (aus dem Quelltext des Clients gelesen), `claude "/design …"` als Erstauftrag, alle Windows-Annahmen, die Bau-Aufrufe der KI-CLIs ohne Rückfragen (nur `--help` und Hersteller-Doku: claude 2.1.349, codex 0.178.0, agy 1.5.32), eigene Refs auf TFS. Dafür gibt es die gesperrten Probelauf-Karten RF-13, RF-31, RF-67 und die Abnahme RF-47.
- **kDrive-Interna** (Attributname, Werte, Ausnahme für `O_NONBLOCK`) sind keine zugesicherte Schnittstelle. Fällt die Erkennung aus, bleibt das alte Verhalten – darum zusätzlich der README-Absatz.
- **Gemeinsames Backlog:** Einstellungen zur Anmeldung, die nur in `.git/config` des Projekts stehen, müssen in die Backlog-Kopie übernommen werden (RF-18), sonst scheitert genau das Firmen-Szenario. Regeln auf dem Server („nur per Pull-Request“, TF402455) blockieren den Zweig – das kann nur die Repo-Verwaltung lösen. Ältere Relaybox-Fassungen auf einem zweiten eigenen Rechner schreiben weiter in den Pool (nur gemildert). Bei einem öffentlichen Repo ist das Backlog öffentlich. „Limited Refs“ auf alten TFS-Servern kann den Zweig vor Kolleginnen verbergen.
- **Windows:** Befehlseinschleusung über `.cmd`; Papierkorb, der endgültig löscht; Sync-Client oder Virenscanner sperrt Dateien beim Ersetzen; unsignierte `rb.exe` (SmartScreen); kein Windows-Rechner beim Bauen.
- **Dienst:** Wer ein Vorhaben schreiben darf, führt Code auf dem Server aus (beim Team-Backlog alle mit Schreibrecht aufs Repo); die Anmeldungen der KI-CLIs liegen im selben Container. Hooks und MCP-Server aus dem Projekt-Repo laufen bei `claude -p` ohne Rückfrage. `agy` endet bei abgelehnten Aktionen mit Exit 0; `claude` meldet eine fehlende Anmeldung teils auf stdout – Erfolg nie am Exit-Code allein festmachen. Schalter der CLIs ändern sich (`codex --full-auto` entfiel). Eine claude.ai-Anmeldung läuft ab und verlängert sich nicht durch Benutzung. Anbieter-Bedingungen: mehrere Personen über die Abo-Anmeldung einer Person sind nicht gedeckt.
- **Claude Design** ist jung (Vorschau seit Woche 34/2026, seither umgebaut): Name und Voraussetzungen können sich ändern.

## Stapel-Übersicht

| Stapel | Karten | P1 | P2 | P3 | Summe |
|---|---|---:|---:|---:|---:|
| A – Sync-Platzhalter & Claude Design | RF-1 – RF-13 | 4 | 7 | 2 | 13 |
| B – Team-Backlog im Projekt-Repo | RF-14 – RF-31 | 7 | 9 | 2 | 18 |
| C – Windows (`rb` + Cockpit) | RF-32 – RF-47 | 11 | 4 | 1 | 16 |
| D – Relaybox-Dienst | RF-48 – RF-67 | 14 | 6 | 0 | 20 |
| **Gesamt** | RF-1 – RF-67 | 36 | 26 | 5 | 67 |

Prioritäten gelten innerhalb des Features (P1 = ohne diese Karte ist das Feature nicht benutzbar oder unsicher). Gesperrte Karten (Probeläufe mit Freigabe): RF-13, RF-31, RF-47, RF-67.

---

## Stapel A – Sync-Platzhalter & Claude Design

### RF-1 · Kern: Pool-Dateien erst ansehen (`PoolFile.presence`)
- **Priorität:** P1 · **Bereich:** Kern
- **Ziel:** Relaybox erkennt, ob eine Pool-Datei nur online liegt, **ohne sie zu öffnen**.
- **Ist-Zustand:** Jede Pool-Datei wird direkt mit `Data(contentsOf:)`/`String(contentsOf:)` geöffnet (`TaskPool.readText` :133, `loadOrganization` :276, `scanItems` :368 …). kDrive „Lite Sync“ hält dabei den ganzen Prozess an: Die Erweiterung des Clients fängt das Öffnen ab und schickt `SIGSTOP`, bis die kDrive-App „geladen“ meldet – ohne Zeitgrenze (gelesen im Quelltext des Clients, `extensions/MacOSX/kDriveLiteSync/Extension/main.m`, `xpcService.m`). Status-Attribut `com.infomaniak.drive.desktopclient.litesync.status`: `F` lokal, `O` nur online, `H<n>` lädt gerade (`fileAttributes.h`). iCloud und andere File-Provider-Ordner: `st_flags & SF_DATALESS` aus `lstat`. Nextcloud unter Linux: Platzhalter mit Endung `.nextcloud` (ownCloud `.owncloud`).
- **Soll:** Neue Datei `Sources/RelayboxCore/PoolFile.swift`:
  ```swift
  public enum OnDemandService: String, Sendable, Equatable { case kDrive, iCloud, fileProvider, nextcloudSuffix, windowsCloud }
  public enum FilePresence: Equatable, Sendable { case local, onlineOnly(OnDemandService), loading(OnDemandService) }
  public enum PoolFile {
      public static func presence(of url: URL) -> FilePresence
      static func kDrivePresence(status: String?) -> FilePresence?   // "O" → onlineOnly, "H…" → loading, "F"/""/nil → nil
      nonisolated(unsafe) static var presenceOverride: (@Sendable (URL) -> FilePresence?)?   // nur Tests
  }
  ```
  Reihenfolge in `presence`: (0) Override bzw. `RELAYBOX_DEBUG_NUR_ONLINE=<Teil des Dateinamens>` → `.onlineOnly(.kDrive)`; (1) macOS: `getxattr(path, "com.infomaniak.drive.desktopclient.litesync.status", …, XATTR_NOFOLLOW)`; (2) macOS: `lstat`, `SF_DATALESS` (`0x40000000`) → `.iCloud`, wenn der Pfad unter `~/Library/Mobile Documents/` liegt, sonst `.fileProvider`; (3) alle Systeme: Name endet auf `.nextcloud`/`.owncloud` → `.nextcloudSuffix`; (4) `.local`. Plattformteile hinter `#if canImport(Darwin)`. `TaskPool.PoolError` bekommt `case notLocal(String, OnDemandService)` und `case timedOut(String)` (Texte in RF-4). Noch kein Aufrufer wird umgestellt.
- **Dateien:** `Sources/RelayboxCore/PoolFile.swift` (neu), `TaskPool.swift` (`PoolError`), `AGENTS.md` (`RELAYBOX_DEBUG_NUR_ONLINE` bei den Debug-Variablen).
- **Tests:** `Tests/RelayboxCoreTests/PoolFileTests.swift` (neu): `kDrivePresence` für `"O"`, `"H30"`, `"H"`, `"F"`, `""`, `nil`; macOS: Temp-Datei mit `setxattr(…, "O")` → `.onlineOnly(.kDrive)` (das Attribut außerhalb eines kDrive-Ordners zu setzen ist gefahrlos), mit `"F"` → `.local`; Endung `.nextcloud`; Override.
- **Abnahme:** `swift test` macOS + Linux grün (Linux: nur Endungs-Regel und Override).
- **Abhängigkeiten:** keine. Grundlage für RF-2 – RF-5, RF-41.

### RF-2 · Kern: alle Pool-Lesestellen über `PoolFile.read` – Platzhalter werden nie geöffnet
- **Priorität:** P1 · **Bereich:** Kern
- **Ziel:** Keine Stelle im Kern öffnet einen Platzhalter; nichts wird wegen eines Platzhalters mit leeren Daten überschrieben.
- **Ist-Zustand:** Lesestellen: `TaskPool.readText` (:133, `projects.conf` und Konfliktkopien), `loadOrganization` (:276, heute `try?` → still Standardwerte), `readOrganizationRaw` (:286), `scanItems` (:368; filtert auf `pathExtension == "json"` → `V.json.nextcloud` fehlt still), `removeConflictCopies` (:497), `loadFeatures` (:673), `PoolMigration.movedMarker`, Archiv-Einträge in `ProjectArchive`, `LegacyPoolImport`, Anhänge (`attachmentURL`). Liegt statt `projects.conf` nur `projects.conf.nextcloud` da, gilt die Projektliste als leer; das nächste Speichern legt eine neue an.
- **Soll:**
  1. `PoolFile.read(_ url: URL) throws -> Data`: `presence != .local` → `throw PoolError.notLocal(Dateiname, Dienst)` ohne zu öffnen; sonst `open(path, O_RDONLY | O_NONBLOCK | O_CLOEXEC)` + Leseschleife (zweite Sicherung: Öffnungen mit `O_NONBLOCK` übergeht die kDrive-Erweiterung; ein FIFO im Pool hängt nicht). Keine reguläre Datei → `PoolError.unreadable`.
  2. Alle Lesestellen oben rufen `PoolFile.read`. `notLocal`/`timedOut` zählen überall als „vorhanden, aber nicht lesbar“ (die Schutzlogik aus RB-6/7/8 greift): `readProjects` wirft, `saveProjects` verweigert danach; `loadOrganization` nur online → `updateOrganization` schreibt nicht; `update(id:project:_:)` (:596) auf ein Nur-online-Vorhaben wirft `notLocal`, Datei unverändert.
  3. `ItemScan` (:360) bekommt `public var notLocal: [String]` (Dateinamen) und `public var service: OnDemandService?`; solche Dateien stehen nicht in `unreadable`. In der Verzeichnisliste zählen `*.json.nextcloud`/`*.json.owncloud` als `notLocal`.
  4. `readProjects`: existiert `projects.conf` nicht, aber `projects.conf.nextcloud`/`.owncloud` → `PoolError.notLocal("projects.conf", .nextcloudSuffix)` statt `[]`. Gleiches für `organize.json`.
  5. `PoolMigration` (Umziehen) und `LegacyPoolImport` sehen den Quellordner **vor** dem Kopieren durch; liegt etwas nur online, wird abgelehnt (Text RF-4), das Ziel bleibt leer.
  6. `TaskPool.availability() -> PoolAvailability` (`notLocalCount`, `loadingCount`, `service`, bis zu 3 Beispielnamen): nur Verzeichnislisten + `presence`, öffnet nichts; Tiefe: Pool-Wurzel, `inbox/`, `projects/*/tasks`, `projects/*/features`, `archive/`.
  7. Ist der Pool-Ordner selbst datenlos (`lstat` am Ordner) → `availability` meldet „Pool nur online“, es wird nicht aufgelistet.
- **Dateien:** `PoolFile.swift`, `TaskPool.swift`, `PoolMigration.swift`, `ProjectArchive.swift`, `LegacyPoolImport.swift`.
- **Tests:** `PoolFileTests`: Datei mit Attribut `O` und Modus 000 → `read` meldet `notLocal`, nicht „keine Leserechte“ (Beleg: nicht geöffnet); FIFO (`mkfifo`) → kehrt zurück. `PoolAndSyncTests`: drei Vorhaben, eines per Override nur online → `items.count == 2`, `notLocal == ["<id>.json"]`, `unreadable.isEmpty`; `update` darauf wirft; `projects.conf` nur online → wirft, `saveProjects` verweigert; nur `projects.conf.nextcloud` → wirft; `organize.json` nur online → kein Schreiben; `availability()` zählt; Umzug mit einer Nur-online-Datei → abgelehnt, Ziel leer.
- **Abnahme:** `grep -n 'Data(contentsOf:\|String(contentsOf:' Sources/RelayboxCore` zeigt Pool-Pfade nur noch in `PoolFile.swift` (ausgenommen: Konfigurationsdatei, Dateien im Projektordner); alle bestehenden Tests unverändert grün.
- **Abhängigkeiten:** RF-1.

### RF-3 · Kern: Zeitgrenze fürs Lesen einer Pool-Datei
- **Priorität:** P2 · **Bereich:** Kern
- **Ziel:** Blockiert das Öffnen oder Auflisten (iCloud/File Provider, Netzlaufwerk, unbekannter Dienst), wartet Relaybox höchstens 5 Sekunden – einmal je Lauf.
- **Ist-Zustand:** Keine Grenze; `SlowNotice` (RB-121) sagt nur, dass gelesen wird. Bei File-Provider-Diensten blockiert der Thread im Kern (nicht der Prozess), ein zweiter Thread läuft also weiter.
- **Soll:** `PoolFile.read(_:limit: TimeInterval = 5)` und `PoolFile.list(_ dir: URL, limit:)` laufen über **einen** dauerhaften Lese-Thread mit Auftragsschlange (`PoolFile.reader`); der Aufrufer wartet per Semaphor höchstens `limit`. Überschritten → `PoolError.timedOut(Dateiname)`, der Lese-Thread wird aufgegeben, der prozessweite Schalter `PoolFile.stalled` gesetzt: Jeder weitere `read`/`list` dieses Laufs wirft sofort `timedOut`, ohne zu öffnen. `PoolFile.resetStall()` setzt zurück und startet einen neuen Lese-Thread (ruft die App bei „Neu einlesen“ und das Cockpit bei `r`; höchstens 8 aufgegebene Threads je Prozess, danach bleibt `stalled`). `RELAYBOX_DEBUG_LESEPAUSE=<Sek>` wirkt jetzt auch in `PoolFile.read` (stellt das Blockieren nach). `TaskPool`-Auflistungen (`contentsOfDirectory` in `scanItems`, `loadFeatures`, `availability`) gehen über `PoolFile.list`.
- **Dateien:** `PoolFile.swift`, `TaskPool.swift`, `App/Mac/RelayboxStore.swift` (`reloadPool`: `resetStall`), `Sources/rb/TUI.swift` (Neuladen).
- **Tests:** `read(limit: 0.2)` mit Lesepause 2 s → `timedOut` in < 1 s; der zweite Aufruf kehrt sofort zurück; nach `resetStall` wird wieder gelesen. Messung im Commit-Text: `rb status` auf einem Test-Pool mit 30 000 erfundenen Vorhaben vorher/nachher (Mehrzeit unter 10 %, sonst Aufträge bündeln).
- **Abnahme:** Temp-Pool, `RELAYBOX_DEBUG_LESEPAUSE=30 rb status` endet nach rund 5 s mit der Meldung aus RF-4 und Exit 1.
- **Abhängigkeiten:** RF-2.

### RF-4 · `rb` und Cockpit sagen, was nur online liegt und wie man den Ordner lokal hält
- **Priorität:** P1 · **Bereich:** CLI
- **Ziel:** Statt zu hängen meldet `rb` sofort Anzahl, Dienst und Abhilfe.
- **Ist-Zustand:** `UI.whilePoolLoads` (`Sources/rb/TerminalUI.swift:109`, Cockpit `TUI.swift:768`) zeigt nach 2 s `PoolLoadNotice.first` (`SlowNotice.swift:44`, nennt nur iCloud); `projectsProblem()` (`TaskPool.swift:121`) fragt „Ist der Sync-Ordner fertig geladen?“.
- **Soll:** Neuer Baustein `public enum PoolPresenceNotice` in `Sources/RelayboxCore/SlowNotice.swift` (reine Funktionen, dieselben Sätze für `rb`, Cockpit, App):
  - `serviceName`: „kDrive Lite Sync“ · „iCloud Drive“ · „der Sync-Dienst“ (fileProvider) · „Nextcloud (virtuelle Dateien)“ · „der Sync-Dienst“ (windowsCloud).
  - `howToKeepLocal(service:)`:
    - kDrive: `Im Finder: Rechtsklick auf den Pool-Ordner › kDrive › „Immer lokal verfügbar machen“.`
    - iCloud: `Im Finder: Rechtsklick auf den Pool-Ordner › „Download behalten“.`
    - fileProvider: `Im Finder: Rechtsklick auf den Pool-Ordner und ihn dauerhaft auf diesen Mac laden („Immer auf diesem Gerät behalten“).`
    - nextcloudSuffix: `Im Nextcloud-Programm für den Pool-Ordner „Immer lokal verfügbar“ wählen oder die virtuellen Dateien abschalten.`
    - windowsCloud: `Im Explorer: Rechtsklick auf den Pool-Ordner › „Immer auf diesem Gerät behalten“.`
    - allgemein: `Stelle im Sync-Programm ein, dass der Pool-Ordner immer vollständig auf diesem Rechner liegt.`
  - Warnblock von `rb` (stderr, einmal je Aufruf, aus `CLIContext.load` über `pool.availability()`):
    ```
    ! 12 Dateien im Pool liegen nur online (kDrive Lite Sync) und sind auf diesem Rechner noch nicht geladen.
    • Relaybox öffnet sie nicht, sonst bliebe rb stehen, bis der Sync-Dienst sie geladen hat.
    • Ordner: ~/kDrive/Relaybox-Pool
    • Im Finder: Rechtsklick auf den Pool-Ordner › kDrive › „Immer lokal verfügbar machen“. Danach den Befehl wiederholen.
    ```
    Einzahl: `1 Datei im Pool liegt nur online (…) und ist auf diesem Rechner noch nicht geladen.` · lädt gerade: `3 Dateien im Pool werden gerade geladen (kDrive Lite Sync) – gleich nochmal versuchen.`
  - Projektliste oder Einstellungen betroffen (Exit 1): `✗ Die Projektliste im Pool liegt nur online (<Dienst>) – rb kann sie nicht lesen, ohne stehen zu bleiben.` + Anleitungszeile. `projectsProblem()` für die App: `Die Projektliste im Pool liegt nur online (<Dienst>) und ist auf diesem Mac noch nicht geladen.`
  - Zeitgrenze: `! Der Pool antwortet nicht: „<Datei>“ ließ sich in 5 Sekunden nicht lesen. Relaybox überspringt die übrigen Dateien dieses Laufs.` + `• Stelle im Sync-Programm ein, dass der Pool-Ordner immer vollständig auf diesem Rechner liegt.` (Exit 1)
  - `PoolError.notLocal.errorDescription`: `„<Datei>“ liegt nur online (<Dienst>) und ist auf diesem Rechner noch nicht geladen – es wurde nichts geändert.`
  - `rb status` (`StatusRow`): je Projekt neben „n nicht lesbar“ `3 nur online`. `rb pool`: Zeile `Verfügbarkeit: alles lokal` bzw. `Verfügbarkeit: 12 Dateien nur online (kDrive Lite Sync)` + Anleitung.
  - Cockpit: gelbe Statuszeile bis zum nächsten Neuladen `12 Dateien im Pool nur online (<Dienst>) – Ordner „immer lokal“ stellen, dann [r]`; die `?`-Hilfe bekommt den langen Satz.
  - `PoolLoadNotice.first` neu: `Lese den Pool … Das dauert, wenn der Sync-Ordner langsam antwortet oder Dateien erst herunterlädt.`
  - Umziehen/Altformat: `Umziehen geht erst, wenn der ganze Pool auf diesem Rechner liegt – 12 Dateien sind nur online (<Dienst>).`
- **Dateien:** `SlowNotice.swift`, `StatusRow.swift`, `TaskPool.swift` (`projectsProblem`, Fehlertexte), `Sources/rb/RBMain.swift` (`CLIContext.load`, `rb pool`), `WorkflowCommands.swift`, `TUI.swift`, `PoolMigration.swift`.
- **Tests:** `SlowNoticeTests`: Texte für 1 / n / lädt / je Dienst; `StatusRowTests`: „3 nur online“.
- **Abnahme:** Temp-Pool im Pseudo-Terminal: `RELAYBOX_DEBUG_NUR_ONLINE=<Teil einer Vorhaben-ID> rb status` → Warnblock, Exit 0, übrige Vorhaben da; `… rb status 2>/dev/null | cat` zeigt keinen Warntext; `RELAYBOX_DEBUG_NUR_ONLINE=projects.conf rb status` → Fehlerzeile, Exit 1, `projects.conf` byte-gleich; Cockpit: Statuszeile erscheint, nach Entfernen der Variable räumt `r` sie weg.
- **Abhängigkeiten:** RF-2, RF-3.

### RF-5 · Mac-App: Hinweis „Dateien liegen nur online“ und kein Lesen des Pools auf dem Haupt-Thread
- **Priorität:** P1 · **Bereich:** App
- **Ziel:** Die App bleibt bedienbar und sagt dauerhaft sichtbar, was fehlt.
- **Ist-Zustand:** `RelayboxStore.reloadPool` (:342) liest in `Task.detached` (RB-125); `reloadItems(of:)` (:430, :457) liest nach jeder eigenen Änderung **synchron auf dem Haupt-Thread** (`pool.scanItems`, `loadProjects`, `loadOrganization`). Für unlesbare Vorhaben gibt es einen Toast.
- **Soll:**
  1. `PoolSnapshot` trägt `availability`; solange `notLocalCount > 0`, steht oben im Hauptfenster ein gelber Hinweis (wie der zum umgezogenen Pool): **„12 Vorhaben-Dateien liegen nur online“** · `<Dienst> hat sie auf diesem Mac noch nicht geladen. Relaybox zeigt sie erst, wenn der Pool-Ordner immer lokal verfügbar ist.` Knöpfe `Im Finder zeigen` (`NSWorkspace.activateFileViewerSelecting`), `So geht’s` (Popover mit `howToKeepLocal`), `Neu einlesen`. Einzahl: „1 Vorhaben-Datei liegt nur online“. Kein Toast dafür; der Toast für echte Lesefehler bleibt.
  2. Projektliste betroffen: der leere Zustand zeigt den Satz aus `projectsProblem()` und dieselben Knöpfe.
  3. Einstellungen › Pool, beim Wählen eines Ordners mit Platzhaltern unter dem Pfad: `In diesem Ordner liegen Dateien nur online. Mach ihn im Finder „immer lokal verfügbar“, sonst fehlen Vorhaben.`
  4. Zeitgrenze überschritten: Hinweis **„Der Pool antwortet nicht“** · `Der Sync-Ordner hat 5 Sekunden lang nicht geantwortet. Stelle im Sync-Programm ein, dass der Pool-Ordner immer vollständig auf diesem Mac liegt.` + `Neu einlesen`.
  5. `reloadItems(of:)` liest in `Task.detached` mit Generationen-Zähler wie `reloadPool` (ein älteres Ergebnis überschreibt nie ein neueres); Anhang-Vorschau prüft `PoolFile.presence` vor dem Laden („Der Anhang liegt nur online.“).
  6. VoiceOver: der Hinweis wird beim ersten Erscheinen einmal angesagt (`AccessibilityNotification.Announcement`).
- **Dateien:** `App/Mac/RelayboxStore.swift`, `ContentView.swift`, `SettingsView.swift`, `ItemInspectorView.swift`, `DebugStart.swift` (`RELAYBOX_DEBUG_NUR_ONLINE` durchreichen).
- **Tests:** App hat keine Tests – Logik (Zählung, Texte) liegt im Kern (RF-2, RF-4).
- **Abnahme:** `RELAYBOX_DEBUG_NUR_ONLINE=<Teil> scripts/fensterbild.sh nur-online.png` (hell und dunkel) zeigt den Hinweis; `RELAYBOX_DEBUG_BEDIENHILFEN=1` zeigt die Ansage und kein „OHNE NAMEN“; mit `RELAYBOX_DEBUG_LESEPAUSE=10` und `RELAYBOX_DEBUG_TASTEN="menue:Neuer Bug,text:Probe,return,fenster"` antwortet `fenster` während der Pause; App-Build grün.
- **Abhängigkeiten:** RF-2 – RF-4.

### RF-6 · Doku: „Pool-Ordner immer lokal halten“
- **Priorität:** P2 · **Bereich:** Doku
- **Soll:** README, Abschnitt Sync-Ordner (ersetzt den Absatz „iCloud Drive: …“): „**Pool-Ordner immer lokal halten.** Viele Sync-Dienste laden Dateien erst bei Bedarf (kDrive „Lite Sync“, iCloud Drive „Speicher optimieren“, OneDrive, Dropbox, Nextcloud „virtuelle Dateien“). Relaybox öffnet solche Platzhalter nicht – sonst bliebe `rb` stehen, bis der Dienst geladen hat – und sagt stattdessen, wie viele Dateien fehlen. Stell den Pool-Ordner einmal je Rechner auf „immer lokal verfügbar“: kDrive – Finder › Rechtsklick › kDrive › „Immer lokal verfügbar machen“; iCloud Drive – Finder › Rechtsklick › „Download behalten“; Windows – Explorer › Rechtsklick › „Immer auf diesem Gerät behalten“.“ `AGENTS.md`: Regel „Pool-Dateien nur über `PoolFile` lesen und auflisten – nie `Data(contentsOf:)` auf Pool-Pfaden“, Struktur-Zeile um `PoolFile` ergänzen. `docs/verbesserungsplan.md`: bei Planer-Entscheidung 7 den Vermerk „abgelöst durch docs/featureplan.md, RF-1“.
- **Abnahme:** Sichtprüfung: Die Anleitungen im README stimmen wörtlich mit `PoolPresenceNotice.howToKeepLocal` überein.
- **Abhängigkeiten:** RF-4.

### RF-7 · `rb pool laden`: fehlende Dateien einmal laden lassen
- **Priorität:** P3 · **Bereich:** CLI
- **Ziel:** Für den Moment ein Befehl, der das Laden anstößt, ohne dass `rb` selbst angehalten wird.
- **Soll:** `rb pool laden`: je Nur-online-Datei ein **Kindprozess** über `Shell.run(executable: findBinary("cat"), arguments: [Datei], timeout: 60)` (Ausgabe verworfen). Hält kDrive das Kind an, läuft `rb` weiter und zählt mit: `3 von 12 geladen …`; nach der Zeitgrenze wird das Kind beendet (prüfen und im Test festhalten, dass der harte Schritt in `Shell.run` `SIGKILL` ist – er wirkt auch auf angehaltene Prozesse): `<Dienst> hat „<Datei>“ nicht geladen – läuft das Sync-Programm?` und Abbruch mit Exit 1. iCloud: `FileManager.startDownloadingUbiquitousItem(at:)` (blockiert nicht), danach `Das Laden ist angestoßen – in ein paar Sekunden nochmal: rb status`. Ende: `✓ 12 Dateien geladen. Damit es so bleibt: <howToKeepLocal>`. Nichts nur online: `Im Pool liegt alles lokal.` Nur auf ausdrücklichen Aufruf. Hilfe-Zeile in `CLIHelp`: `rb pool laden    Dateien laden lassen, die nur online liegen`.
- **Dateien:** `CLIArguments.swift`, `CLIHelp.swift`, `RBMain.swift`, `PoolFile.swift` (`PoolFile.fetch(_:runner:)` mit austauschbarem Runner).
- **Tests:** `fetch` mit hängendem Runner → Meldung nach Zeitgrenze, kein weiterer Versuch; Argumente/Hilfe.
- **Abnahme:** Temp-Pool mit `RELAYBOX_DEBUG_NUR_ONLINE`: `rb pool laden` zählt und endet.
- **Abhängigkeiten:** RF-4.

### RF-8 · Kern: Design-Rolle bekommt einen eigenen Typ (`DesignDrive`) mit „Claude Design“
- **Priorität:** P2 · **Bereich:** Kern
- **Ziel:** „Claude Design“ ist als Design-KI wählbar; Claude Code selbst ist vom Typ her kein Design-Antrieb.
- **Ist-Zustand:** `DriveRules.allowedDesignDrives: [DriveKind] = [.codex, .agy]` (`DriveRules.swift:73`), `isAllowedForDesign` (:75), `sanitizedDesignDrive` (:138); `CLIDriveConfig.design: DriveKind`, `effectiveDesign` (:167, :194); `TaskPool.updateOrganization` (:317) schreibt je Rolle nur das geänderte Feld als `rawValue`. Test `testDesignAndAssetsStrictlyGPTorGeminiNeverClaude` (`RelayboxCoreTests.swift`). Belegt aus der Doku von Claude Code: `/design [brief]` ist ein mitgelieferter Befehl (ab 2.1.265), veröffentlicht den Entwurf als Seite bei claude.ai, braucht eine Anmeldung mit claude.ai-Konto (kein API-Schlüssel) und läuft nicht mit `-p`.
- **Soll:**
  ```swift
  public enum DesignDrive: String, Codable, CaseIterable, Identifiable, Sendable {
      case codex, agy, claudeDesign = "claude-design"
      public var cli: DriveKind      // .codex, .agy, .claude – das Programm, das läuft
      public var label: String       // "ChatGPT (Codex)", "Antigravity (Gemini)", "Claude Design"
      public static func fromCLI(_ raw: String) -> DesignDrive?
      // codex|chatgpt|gpt|openai → .codex · agy|antigravity|gemini|google → .agy
      // claude-design|claudedesign|design → .claudeDesign · claude, claude-code, copilot → nil
      public func firstPrompt(brief: String) -> String   // .claudeDesign: "/design " + brief, sonst brief
  }
  public enum ClaudeVersion { static let minimumForDesign = [2, 1, 265]
      static func parse(_ output: String) -> [Int]?      // "2.1.349 (Claude Code)" → [2,1,349]
      static func supportsDesign(_ output: String) -> Bool }
  ```
  `CLIDriveConfig.design: DesignDrive` (Standard `.codex`); `init(from:)` liest `design` über `DesignDrive(rawValue:)`, unbekannt (auch `"claude"`) → `.codex`. `DriveRules.allowedDesignDrives = DesignDrive.allCases`; `isAllowedForDesign(_ kind: DriveKind)` bleibt (`.claude` → false); `sanitizedDesignDrive` entfällt. Kopfkommentar von `DriveRules`: „Design & Assets: GPT (Codex), Gemini (Antigravity) or Claude Design (Claude Code's `/design` command) — never plain Claude Code.“ Dateiformat bleibt verträglich: `"design": "codex" | "agy" | "claude-design"`.
- **Dateien:** `DriveRules.swift`, `TaskPool.swift` (nur Typ), `Sources/rb/WorkflowCommands.swift`, `RBMain.swift`, `App/Mac/*` soweit zum Kompilieren nötig (Oberfläche folgt in RF-9, RF-11).
- **Tests:** Test umbenennen in `testDesignAllowsGPTGeminiAndClaudeDesignNeverClaudeCode`: `fromCLI("claude") == nil`, `("claude-code") == nil`, `("copilot") == nil`, `("claude-design") == .claudeDesign`; `claudeDesign.cli == .claude`; `firstPrompt(brief: "x") == "/design x"`, für codex/agy unverändert; `AIRunner.arguments(for: .claude, prompt: "/design -x", interactive: true) == ["/design -x"]`; `organize.json` mit `"design":"claude-design"` wird gelesen, `"design":"claude"` → `.codex`; ein unbekannter Wert bleibt beim Schreiben einer **anderen** Rolle in der Datei stehen (rohes JSON vergleichen); `ClaudeVersion.parse` für `"2.1.349 (Claude Code)"`, `"2.1.264"`, Müll.
- **Abnahme:** `swift test` macOS + Linux; App-Build grün.
- **Abhängigkeiten:** keine.

### RF-9 · `rb design`, `rb bild`, `rb antriebe`, Cockpit: Claude Design wählbar
- **Priorität:** P2 · **Bereich:** CLI
- **Ist-Zustand:** `runDesign` (`WorkflowCommands.swift:908`), `runAsset` (:927) lehnen `--mit` mit gesperrter KI ab („… Erlaubt sind nur GPT (codex) oder Gemini (agy).“); `printDrives` (:942), `drivesCommand` (:963: „… niemals Claude.“); `RBMain.swift` ~178–189 liest `--mit` über `CLIArguments.driveFlag`; Cockpit-Taste `d` (`TUI.swift` ~381, ~1255: „(GPT/Gemini)“); `CLIHelp.swift` Zeilen zu `design`/`bild`.
- **Soll:**
  - Nutzung: `rb design <V-Nr> [--mit codex|agy|claude-design]`, `rb bild "Beschreibung" [--mit codex|agy|claude-design]`; neue reine Funktion `CLIArguments.designFlag(_:in:)`.
  - `--mit claude`/`claude-code`/`copilot` (Exit 2): `✗ Design-Regel: <Label> ist für Design und Bilder gesperrt. Erlaubt: codex (GPT), agy (Gemini) oder claude-design (Claude Design).`
  - Unbekannt (Exit 2): `✗ Unbekannte Design-KI „<x>“. Erlaubt: codex, agy, claude-design.`
  - Kopf: `UI-Entwurf · <Label>`, Untertitel `<Projekt> · Claude Design, GPT oder Gemini`.
  - Vor dem Start mit Claude Design (`UI.info`): `Claude Design läuft in Claude Code (Befehl /design). Der Entwurf erscheint als Seite bei claude.ai – der Link steht gleich in der Sitzung.` · `Dafür muss Claude Code mit einem claude.ai-Konto angemeldet sein (Pro, Max, Team oder Enterprise) – mit API-Schlüssel geht es nicht.` · nur bei `rb bild`: `Claude Design legt keine Bilddatei im Projekt ab. Exportiere den Entwurf im Browser als PNG oder bitte Claude in der Sitzung, ihn ins Projekt zu übernehmen.`
  - Versionsprüfung vor dem Start (`claude --version` über `Shell.run`, `timeout: 5`): `✗ Claude Design braucht Claude Code 2.1.265 oder neuer (installiert: <x>). Aktualisieren: claude update` (Exit 1, nichts startet). `claude` fehlt: der bestehende Satz „… ist auf diesem Rechner nicht installiert.“ mit Label „Claude Code“.
  - Auftrag: `design.firstPrompt(brief:)` mit Briefing `UI-Entwurf für <V-Nr>: <Titel> (<Details>) – im Stil dieses Projekts, zwei bis drei Varianten.` (Claude Design; codex/agy behalten ihren heutigen Text) bzw. der Beschreibung bei `rb bild`. Start über `AIRunner.launchInteractive(drive: design.cli, cwd:, initialPrompt:)`.
  - `rb antriebe`: Zeile `design   <Label> [<slug>]   Design & Bilder: codex, agy oder claude-design`; Kopf `Kreuz-Prüfung aktiv · Design: GPT, Gemini oder Claude Design`; `rb antriebe setzen design claude` → `✗ Für Design & Bilder sind GPT (codex), Gemini (agy) oder Claude Design (claude-design) erlaubt – nicht Claude Code.`; Nutzung zweizeilig: `Ändern: rb antriebe setzen <bauen|planen|pruefen> <claude|codex|agy|copilot>` / `        rb antriebe setzen design <codex|agy|claude-design>`; nach dem Setzen auf Claude Design ohne passendes `claude`: `! Claude Design braucht Claude Code 2.1.265 oder neuer auf diesem Rechner.`
  - Cockpit: Frage `[1] UI-Entwurf  [2] Bild/Asset  (mit <Label>)`; Hilfe `d              Design oder Bild (GPT, Gemini oder Claude Design)`.
  - `CLIHelp`: „(nur codex oder agy)“ → „(codex, agy oder claude-design)“.
- **Dateien:** `CLIArguments.swift`, `CLIHelp.swift`, `WorkflowCommands.swift`, `RBMain.swift`, `TUI.swift`.
- **Tests:** `CLIArgumentsTests`: `bild "Logo" --mit claude-design` → `.proceed`; Fehlertexte von `designFlag`; Hilfe enthält „claude-design“.
- **Abnahme:** Test-Pool, Attrappe `claude` (protokolliert Argumente; `--version` → `2.1.349 (Claude Code)`): `rb design V-1 --mit claude-design` ruft sie mit genau einem Argument, das mit `/design ` beginnt; `--mit claude` → Exit 2 mit dem Satz; `rb antriebe setzen design claude-design` schreibt `"design": "claude-design"`; Attrappe mit `2.1.200` → Zeile „braucht 2.1.265“, kein Start.
- **Abhängigkeiten:** RF-8.

### RF-10 · Design-Sitzung zählt für die Kreuz-Prüfung
- **Priorität:** P2 · **Bereich:** Kern + CLI
- **Ist-Zustand:** Nur `launchAI` (:490) schreibt `[entwickelt-mit:<ki>] Sitzung gestartet`; `runDesign` schreibt nichts. In einer Design-Sitzung kann die KI den Entwurf gleich umsetzen – stünde „Prüfen“ auf Claude, prüfte Claude nach einer Claude-Design-Sitzung seine eigene Arbeit.
- **Soll:** Kern: `WorkItem.designSessionNote(drive: DesignDrive, machine:) -> ItemNote` mit Text `[entwickelt-mit:<drive.cli.cliSlug>] Design-Sitzung gestartet` (für Claude Design `claude` – ältere Fassungen verstehen den Namen). `runDesign` hängt sie vor dem Start per `pool.update` an, wenn ein Vorhaben gefunden wurde; startet die KI nicht (Code 126/127), wird die Notiz wie in `launchAI` zurückgenommen. `rb bild` (ohne Vorhaben) schreibt nichts. `reviewBadge` wertet die Notiz wie jede `[entwickelt-mit:`-Notiz (ein älteres „geprüft ✓“ erlischt).
- **Dateien:** `Models.swift`, `WorkflowCommands.swift`.
- **Tests:** Nach der Notiz enthält `developerDrives` `.claude`; `CLIDriveConfig.effectiveReview(developedWith:)` liefert nicht `.claude`.
- **Abnahme:** Test-Pool, Bauen = codex, Prüfen = claude: nach `rb design V-1 --mit claude-design` (Attrappe) wählt `rb pruefen V-1` nicht Claude und nennt den Grund wie heute.
- **Abhängigkeiten:** RF-9.

### RF-11 · Mac-App: Auswahl und Texte für Claude Design
- **Priorität:** P2 · **Bereich:** App
- **Ist-Zustand:** `SettingsView.swift` ~73 „Design & Bilder (nur GPT oder Gemini)“; `AssetSheet.swift:30` „… nur GPT oder Gemini, nie Claude. Öffnet das Terminal.“; `ItemInspectorView.swift` ~115 Tooltip „… – nur GPT oder Gemini“; `RelayboxStore.setDrive` (:800) nimmt einen `DriveKind`-KeyPath.
- **Soll:** Picker `Design & Bilder` über `DesignDrive.allCases`; darunter grau `Erlaubt sind GPT, Gemini oder Claude Design – nicht Claude Code selbst.`; ist Claude Design gewählt, zusätzlich `Claude Design braucht Claude Code ab 2.1.265 und eine Anmeldung mit claude.ai-Konto. Der Entwurf erscheint als Seite bei claude.ai.` `AssetSheet`: `Bilder erzeugt <Label>. Öffnet das Terminal.`; bei Claude Design zusätzlich `Claude Design legt keine Bilddatei im Projekt ab – der Entwurf erscheint bei claude.ai und lässt sich dort als PNG exportieren.` Tooltip: `Entwurf mit <Label>`. Neue Methode `RelayboxStore.setDesignDrive(_ value: DesignDrive)`.
- **Dateien:** `App/Mac/SettingsView.swift`, `AssetSheet.swift`, `ItemInspectorView.swift`, `BoardView.swift`, `RelayboxStore.swift`.
- **Abnahme:** App-Build grün; Fensterbilder vorher/nachher (Einstellungen, Blatt „Bild erzeugen“): drei Einträge, kein „Claude Code“ in der Design-Auswahl; `RELAYBOX_DEBUG_BEDIENHILFEN=1` ohne „OHNE NAMEN“.
- **Abhängigkeiten:** RF-8.

### RF-12 · Doku: Design-Regel neu gefasst
- **Priorität:** P3 · **Bereich:** Doku
- **Soll:** README (Leitsatz und Befehlstabelle): „**Design & Bilder:** UI-Entwürfe und Bilder laufen über GPT (Codex), Gemini (Antigravity) oder Claude Design (der Befehl `/design` in Claude Code) – nie über eine gewöhnliche Claude-Code-Sitzung.“ Neuer Absatz „Claude Design – Voraussetzungen“: Claude Code ab 2.1.265; Anmeldung mit claude.ai-Konto (Pro, Max, Team oder Enterprise), nicht mit API-Schlüssel; der Entwurf liegt als Seite bei claude.ai (privat, bis du ihn teilst) und nicht im Projektordner; Projektinhalte gehen wie in jeder Claude-Sitzung an Anthropic; im Relaybox-Dienst nicht verfügbar. `AGENTS.md`: „**Design & Assets:** GPT (`codex`), Gemini (`agy`) oder Claude Design (`claude-design` = `/design` in Claude Code; eigener Typ `DesignDrive`) – nie Claude Code selbst.“
- **Abhängigkeiten:** RF-9 – RF-11.

### RF-13 · Probelauf: nimmt `claude "/design …"` den Befehl als Erstauftrag an? (gesperrt bis zur Freigabe)
- **Priorität:** P2 · **Bereich:** Abnahme (Hauptsitzung mit dem Eigentümer)
- **Warum:** Belegt ist `/befehl` am Anfang nur für `-p` und für getippte Eingabe; für den interaktiven Erstauftrag (`claude "query"`) steht es nicht wörtlich in der Doku.
- **Soll:** Mit Freigabe, in einem Wegwerf-Repo im Temp-Ordner: `claude "/design Startseite für eine Wetterstation, zwei Varianten"`. Notieren: startet der Befehl; was sagt Claude Code ohne claude.ai-Anmeldung. Startet er nicht: `DesignDrive.firstPrompt` liefert für Claude Design stattdessen `Nutze den Befehl /design: <Auftrag>` (eine Zeile ändern, Test anpassen). Ergebnis als Zeile „belegt mit Claude Code <Fassung>“ in den README-Absatz aus RF-12.
- **Abnahme:** Protokoll im Commit-Text; kein Entwurf des Probelaufs bleibt geteilt.
- **Abhängigkeiten:** RF-9. Ohne diese Karte wird Stapel A nicht veröffentlicht.

---

## Stapel B – Team-Backlog im Projekt-Repo

**Gemeinsame Festlegungen für diesen Stapel**

Zweig `relaybox/backlog` (klein geschrieben), eigener Anfangs-Commit ohne gemeinsame Geschichte mit dem Code:

```
relaybox-backlog.json          {"format": 1, "angelegt": "2026-12-16T10:00:00Z"}
LIESMICH.md                    „Dieser Zweig ist das gemeinsame Backlog (Relaybox). Nicht von Hand ändern, nicht in andere Zweige übernehmen.“
.gitattributes                 * -text
tasks/<uuid>.json              WorkItem wie im Pool (gleicher Encoder: prettyPrinted, sortedKeys, ISO-8601)
features/<uuid>.json
attachments/<item-id>/<Datei>
```

Derselbe Unterbaum wie `projects/<Name>/` im Pool. Der Projektname steht nicht in den Dateien, darf also je Person verschieden sein. Backlog-Kopie: `<Zustandsordner>/backlogs/<Projekt>/`, Sperrdatei `<Zustandsordner>/backlogs/<Projekt>.lock`. Commit-Nachricht (ein Commit je Übertragung): `Backlog: V-12 angelegt, B-3 geändert [skip ci]` plus Rumpfzeile `***NO_CI***` (GitHub Actions und Azure Pipelines überspringen damit den Lauf; der Zweig enthält ohnehin keine Pipeline-Datei). Eingang (`inbox/`) und KI-Rollen bleiben immer privat im Pool.

Meldungen beim Übertragen (der Kern liefert `message` fürs Terminal und `appMessage` ohne Befehle):

| Fall (`BacklogIssue`) | Terminal | App |
|---|---|---|
| `none` | „wetterstation: gemeinsames Backlog abgeglichen (3 geholt, 1 übertragen).“ | „Backlog abgeglichen: 3 geholt, 1 übertragen.“ |
| `offline` | „wetterstation: Der Git-Server ist nicht erreichbar (VPN an?). 2 Änderungen am gemeinsamen Backlog sind hier gespeichert und werden beim nächsten „Stand holen“ übertragen.“ | „Server nicht erreichbar (VPN an?) – 2 Änderungen warten.“ |
| `timedOut` | „wetterstation: Der Git-Server hat 20 Sekunden lang nicht geantwortet – 2 Änderungen warten.“ | „Server antwortet nicht – 2 warten.“ |
| `needsLogin` | „wetterstation: Anmeldung beim Git-Server nötig – das gemeinsame Backlog wurde nicht abgeglichen.“ + `GitSync.loginTechHint` | „Anmeldung beim Git-Server nötig.“ + `GitSync.loginAppHint` |
| `rejected` | „wetterstation: Der Server nimmt Änderungen am Zweig „relaybox/backlog“ nicht an (<Grund des Servers>). Bitte die Verwaltung des Repos fragen: Für diesen Zweig muss direktes Hochladen erlaubt sein. Deine Änderungen bleiben hier gespeichert.“ | „Der Server nimmt Änderungen am gemeinsamen Backlog nicht an. Bitte die Verwaltung des Repos fragen. Deine Änderungen bleiben hier gespeichert.“ (Grund hinter „Details“) |
| `branchGone` | „wetterstation: Das gemeinsame Backlog ist auf dem Server nicht mehr da (Zweig gelöscht?). Deine Kopie ist vollständig – wiederherstellen: rb projekt backlog wetterstation gemeinsam --wiederherstellen“ | „Das gemeinsame Backlog ist auf dem Server nicht mehr da. Deine Kopie ist vollständig.“ + Knopf „Wiederherstellen …“ |
| `newerFormat` | „Das gemeinsame Backlog von „wetterstation“ wurde mit einer neueren Relaybox angelegt – bitte Relaybox aktualisieren. Es wurde nichts geändert.“ | gleich |
| `notConnected` | „Das gemeinsame Backlog von „wetterstation“ ist auf diesem Rechner noch nicht geholt – erst „Stand holen“ (rb sync wetterstation).“ | „Das gemeinsame Backlog von „wetterstation“ ist auf diesem Mac noch nicht geholt – erst „Stand holen“.“ |
| `busy` | „wetterstation: Das gemeinsame Backlog wird gerade von einem anderen Relaybox-Fenster abgeglichen – gleich nochmal.“ | gleich |

### RF-14 · Zustandsordner je Rechner (`RelayboxPaths.stateDir`)
- **Priorität:** P2 · **Bereich:** Kern
- **Ist-Zustand:** `RelayboxPaths` (`Paths.swift`) kennt `home` und `configDir` (`RELAYBOX_CONFIG`); einen Ort für Daten dieses Rechners außerhalb von Pool und Projekt gibt es nicht.
- **Soll:** `RelayboxPaths.stateDir(environment:) -> URL`: `RELAYBOX_STATE` (absolut; nicht absolut → unbrauchbar wie `unusableConfigURL`, nie der echte Ordner), sonst Linux `$XDG_STATE_HOME/relaybox` (wenn gesetzt und absolut), sonst `~/.local/state/relaybox`. `TestEnvironment.isolateState(at:)`. `rb pool` zeigt `Zustand dieses Rechners: <Pfad>`. `AGENTS.md` („Nie die echte Konfiguration anfassen“) um `RELAYBOX_STATE` ergänzen; `scripts/fensterbild.sh` setzt `RELAYBOX_STATE` auf einen Temp-Ordner.
- **Dateien:** `Paths.swift`, `RBMain.swift`, `Tests/RelayboxCoreTests/TestEnvironment.swift`, `scripts/fensterbild.sh`, `AGENTS.md`.
- **Tests:** alle Zweige (Variable absolut/relativ/leer, XDG, Standard).
- **Abnahme:** `RELAYBOX_STATE=/tmp/x rb pool` zeigt den Ordner; `swift test` beide Systeme.
- **Abhängigkeiten:** keine.

### RF-15 · Meldungen für fremde Git-Server; Rechner umbenennen ohne `--atomic`
- **Priorität:** P2 · **Bereich:** Kern
- **Ist-Zustand:** `GitSync.sync` (:515): „… und GitHub sind auseinandergelaufen …“. `errorReason` (:268) nimmt bei einem verweigerten Push „failed to push some refs to …“. `isLoginProblem` (:149) kennt keine Azure-DevOps-Texte. `moveParkedRefs` (:642) nutzt `git push --atomic`; Azure DevOps/TFS antwortet darauf „fatal: the receiving end does not support --atomic push“ (Microsoft Q&A, siehe Quellen).
- **Soll:**
  1. Text: „<Projekt>: <Zweig> und der Server sind auseinandergelaufen – bitte zusammenführen (nicht vorspulbar).“
  2. `errorReason` wertet zuerst `! [remote rejected] <ref> (<Grund>)` und Zeilen `remote: TF<Nr>: …` aus und liefert deren Text.
  3. `GitSync.isUnreachable(_ stderr:) -> Bool`: „Could not resolve host“, „Failed to connect to“, „Connection timed out“, „Operation timed out“, „Network is unreachable“, „unable to access“ ohne HTTP-Status, „Could not read from remote repository“ nach ssh-Zeitüberschreitung. `SyncIssue` bekommt `.unreachable`; `sync`/`park` melden dann: „<Projekt>: Der Git-Server ist nicht erreichbar (VPN an?).“
  4. `isLoginProblem` zusätzlich: „The requested URL returned error: 401“/„403“, „TF400813“, „TF401019“.
  5. `moveParkedRefs`: meldet der Server kein `--atomic`, zweiter Weg: neue Refs anlegen, dann alte löschen; scheitert das Löschen, bleibt beides stehen und die Meldung sagt: „Die gesicherten Stände liegen jetzt unter „<neu>“; die alten unter „<alt>“ ließen sich nicht entfernen (<Grund>).“
  6. `GitSync.runGit(_:cwd:timeout:)` mit optionaler Zeitgrenze (für RF-19).
- **Dateien:** `GitSync.swift`, `MachineRename.swift`.
- **Tests:** Tabellentest mit wörtlichen Fehlertexten (git, GitHub, Azure DevOps: `TF402455: Pushes to this branch are not permitted; you must use a pull request to update this branch.`); Bare-Repo mit `receive.advertiseAtomic=false` → Umbenennen gelingt über den zweiten Weg; bestehende Park-/Umbenenn-Tests unverändert grün.
- **Abnahme:** `swift test` beide Systeme.
- **Abhängigkeiten:** keine.

### RF-16 · Einstellung „Backlog: privat | gemeinsam“ je Projekt
- **Priorität:** P1 · **Bereich:** Kern
- **Ist-Zustand:** `organize.json` kennt `categories` und `cli`; `updateOrganization` (:317) erhält unbekannte Schlüssel. Je Projekt gibt es außer der Kategorie keine Einstellung.
- **Soll:** `organize.json`: `"backlogs": { "wetterstation": { "art": "gemeinsam", "zweig": "relaybox/backlog" } }`; fehlt der Eintrag oder ist er kaputt → privat. Kern: `public struct BacklogSetting: Codable, Sendable, Equatable { var isShared: Bool; var branch: String }` (`static let defaultBranch = "relaybox/backlog"`), `Organization.backlogs: [String: BacklogSetting]` (tolerant gelesen), `TaskPool.backlogSetting(of:)`, `TaskPool.setBacklogSetting(_:for:)` (schreibt gezielt nur diesen Schlüssel im Roh-Dictionary), `removeProject` räumt den Eintrag ab.
- **Dateien:** `Models.swift`, `TaskPool.swift`.
- **Tests:** Roundtrip; unbekannte Schlüssel bleiben; eine simulierte ältere Fassung (schreibt nur `categories`/`cli`) verliert den Eintrag nicht; kaputter Eintrag → privat, keine Ausnahme; `organize.json` nicht lesbar/nur online → kein Schreiben.
- **Abnahme:** `swift test`.
- **Abhängigkeiten:** RF-2.

### RF-17 · `TaskPool`-Weiche auf die Backlog-Kopie, mit Sperre
- **Priorität:** P1 · **Bereich:** Kern
- **Ist-Zustand:** `projectTasksDir` (:23), `projectFeaturesDir` (:27), `attachmentsDir(for:)` (:31) bauen fest auf `rootURL/projects/<Name>`. Aufrufer: 34× `WorkflowCommands.swift`, 21× `TUI.swift`, 14× `RelayboxStore.swift` – alle über `TaskPool` mit `project:`.
- **Soll:**
  1. `TaskPool.init(poolPath:machineName:stateDir:)` (`stateDir` mit Vorgabe `RelayboxPaths.stateDir()`); `func projectRoot(_ project: String) -> URL`: gemeinsam → `<stateDir>/backlogs/<Projekt>`, sonst `rootURL/projects/<Projekt>`. Die drei Verzeichnis-Funktionen bauen darauf auf. Die Einstellung wird je Aufruf frisch aus `organize.json` gelesen.
  2. Gemeinsam eingestellt, Kopie fehlt: Lesen liefert leer mit `ItemScan.notConnected = true`; jeder Schreibweg wirft `PoolError.sharedBacklogMissing(project)` (Text `notConnected` oben). Nie still in den Pool schreiben.
  3. Steht in `relaybox-backlog.json` ein höheres `format` als `SharedBacklog.format` (1): Lesen ja, Schreiben wirft `PoolError.sharedBacklogNewer(project)` (Text `newerFormat`).
  4. `moveItem(id:from:to:)` (:614) über Ordnergrenzen: Vorhaben und Anhänge kopieren, dann Quelle löschen (anderer Datenträger möglich).
  5. Neue Datei `Sources/RelayboxCore/SharedBacklog.swift` mit `SharedBacklog.withLock(project:stateDir:timeout: 10) throws`: Sperrdatei, `flock(LOCK_EX | LOCK_NB)` in einer Warteschleife; abgelaufen → `PoolError.sharedBacklogBusy` (Text `busy`). Jeder Schreibweg des `TaskPool` in ein gemeinsames Projekt (`saveItem`, `update`, `createItem`, `moveItem`, `saveFeature`, `saveAttachment`, Löschen) läuft unter der Sperre.
  6. `TaskPool` ruft kein git auf.
- **Dateien:** `TaskPool.swift`, `SharedBacklog.swift` (neu), Aufrufer von `TaskPool.init` nur, wo der Compiler es verlangt.
- **Tests:** `Tests/RelayboxCoreTests/SharedBacklogTests.swift` (neu): `scanItems`/`saveItem`/`moveItem`/`saveAttachment`/`loadFeatures` landen im richtigen Ordner; gemeinsam ohne Kopie → Fehler und **keine** Datei im Pool; Format 2 → nur lesen; zweiter Sperr-Versuch läuft in die Zeitgrenze. Bestehende Tests byte-gleich grün (private Projekte unverändert).
- **Abnahme:** `swift test` beide Systeme.
- **Abhängigkeiten:** RF-14, RF-16.

### RF-18 · Gemeinsames Backlog anlegen und verbinden
- **Priorität:** P1 · **Bereich:** Kern
- **Soll:** In `SharedBacklog` (alle Funktionen nehmen Adresse, Zweig und Zielordner – kein `ProjectEntry` –, damit auch der Dienst sie nutzen kann):
  - `connect(remote:branch:into:configFrom:) -> BacklogSyncResult`: `git clone --single-branch --branch <Zweig> <Adresse> <Ziel>`; danach in der Kopie lokal `core.autocrlf=false`, `user.name`/`user.email` (wirksame Werte aus dem Projektordner, sonst global) und – aus `<Projekt>/.git/config` per `git config --local --get-regexp` – die feste Liste `core.sshCommand`, `http.*.extraHeader`, `http.proxy`, `http.*.proxy`, `http.sslCAInfo`, `http.*.sslCAInfo`, `credential.*`, `url.*.insteadOf`, `url.*.pushInsteadOf`.
  - `create(remote:branch:into:items:features:attachments:configFrom:)`: leeres Repo, Marke, LIESMICH, `.gitattributes`, Dateien, Anfangs-Commit, `git push origin HEAD:refs/heads/<Zweig>` (ohne `--force`; gibt es den Zweig inzwischen → `connect` und zusammenführen).
  - Adresse: `remote.origin.url` des Projektordners, sonst `ProjectEntry.remote`.
  - Server meldet `refname conflict` (es gibt schon einen Zweig `relaybox`): „Auf dem Server gibt es schon einen Zweig „relaybox“ – bitte einen anderen Namen wählen: rb projekt backlog <Projekt> gemeinsam --zweig <Name>“.
  - `exists(remote:branch:)` über `git ls-remote --heads` (Zeitgrenze 20 s).
  - `BacklogSyncResult { ok, issue: BacklogIssue, message, appMessage, received, sent, pending, renumbered: [(from: String, to: String)] }`, `enum BacklogIssue { none, offline, timedOut, needsLogin, rejected, branchGone, newerFormat, notConnected, busy, other }` nach dem Muster von `GitSync.SyncResult`.
- **Dateien:** `SharedBacklog.swift`.
- **Tests:** leerer Bare-Server → Zweig mit Marke, LIESMICH, `.gitattributes`; zweite „Person“ (zweiter Zustandsordner, anderes `user.name`) verbindet sich und sieht dieselben Vorhaben; `insteadOf`-Eintrag nur in `.git/config` des Projektordners → Verbinden gelingt (Beleg fürs Übernehmen der Liste); Bare-Repo mit vorhandenem Zweig `relaybox` → Meldung; Adresse nicht vorhanden → `.offline`.
- **Abnahme:** `swift test` beide Systeme.
- **Abhängigkeiten:** RF-15, RF-17.

### RF-19 · Übertragen: holen, je Vorhaben zusammenführen, hochladen – nie `--force`
- **Priorität:** P1 · **Bereich:** Kern
- **Ist-Zustand:** `TaskPool.mergeAll` (:431) führt Konfliktkopien reihenfolge-unabhängig zusammen (neueste Kopie gewinnt Stufe/Titel/Nummer, Notizen und Anhänge vereinigt, Kriterien per `id`, Verlorenes wird Notiz) – genau die Logik, die zwischen Personen gebraucht wird.
- **Soll:** `SharedBacklog.sync(project:in:branch:pool:) -> BacklogSyncResult`, alles unter `withLock`:
  1. `git add -A`; gibt es etwas → Commit `L` (Nachricht aus den geänderten Dateien: Tag + „angelegt/geändert/entfernt“, höchstens 5 Tags, dann „und <n> weitere“).
  2. `git fetch origin` mit Zeitgrenze 20 s (`SharedBacklog.networkTimeout`). Fehler → `.offline`/`.timedOut`/`.needsLogin` (über `isUnreachable`/`isLoginProblem`), `pending` gezählt, nichts verändert. Zweig auf dem Server weg → `.branchGone`, nichts neu angelegt.
  3. `R` = `origin/<Zweig>`: `R == L` fertig · `R` Vorfahr von `L` → Schritt 6 · `L` Vorfahr von `R` → `merge --ff-only`.
  4. Auseinandergelaufen: `base = merge-base(L, R)`; `git diff --name-status -z base L` und `base R`. Nur eine Seite hat die Datei geändert → diese Fassung. Beide: `tasks/*.json` → beide Fassungen lesen (`git show <rev>:<Pfad>`), `TaskPool.mergeAll([unsere, deren])`, **Nummer immer von `R`**; `features/*.json` → neueres `updated` gewinnt, ohne Datum `R`; Anhang gleichen Namens mit anderem Inhalt → der von `R` bleibt, unserer wird `<Name>-<Rechner>.<Endung>` und im Vorhaben nachgetragen; `relaybox-backlog.json`, `LIESMICH.md`, `.gitattributes` → `R`. Gelöscht gegen geändert → die geänderte Fassung bleibt. Unlesbar auf einer Seite → die lesbare; beide unlesbar → `R`, unsere als `tasks/<id>.konflikt-<Rechner>.json` daneben. Umsetzung: Ergebnis im Speicher bilden, `git reset -q --hard R`, Dateien schreiben/löschen, Nummern-Durchgang (RF-20), `git add -A`, Commit mit **einem** Elternteil `R`.
  5. `git push origin HEAD:refs/heads/<Zweig>`. Abgelehnt mit „fetch first“/„non-fast-forward“ → zurück zu 2, höchstens 3 Runden, danach `.other`: „<Projekt>: Das gemeinsame Backlog ändert sich gerade zu schnell – <n> Änderungen warten, später nochmal.“ Anderer Grund → `.rejected(errorReason)`.
  6. Erfolg: `git config --local relaybox.backlog.lastSync <ISO-Zeit>`; der Aufrufer ruft `pool.syncBacklogFile`.
  - `Feature` bekommt `updated: Date?` (tolerant; `saveFeature` setzt es).
  - `SharedBacklog.pendingCount(in:)` und `pendingItemIDs(in:)` ohne Netz: `git status --porcelain` + `git diff --name-only origin/<Zweig> HEAD`. `lastSync(in:) -> Date?`.
- **Dateien:** `SharedBacklog.swift`, `Models.swift` (`Feature.updated`), `TaskPool.swift` (`mergeAll` für `SharedBacklog` sichtbar).
- **Tests (`SharedBacklogTests`, echtes git, zwei Zustandsordner):** A und B ändern verschiedene Vorhaben → beide Stände da; dasselbe Vorhaben → Notizen beider, Kriterien vereinigt, abweichender Titel als Notiz; gelöscht gegen geändert → bleibt; Wettlauf (Bare-Repo-`pre-receive`-Haken spielt beim ersten Mal einen fremden Commit ein) → zweite Runde gelingt, nach 3 Runden `.other` mit `pending`; `origin` auf nicht vorhandenen Pfad → `.offline`, Dateien unverändert, danach erreichbar → alles übertragen; `update`-Haken mit `TF402455: …` → `.rejected` mit Grund; Zweig gelöscht → `.branchGone`; Format 2 → `.newerFormat`; Commit-Nachricht als reine Funktion (enthält `[skip ci]` und `***NO_CI***`); nach jedem Lauf zeigt `git log --format=%P` höchstens ein Elternteil je Commit.
- **Abnahme:** `swift test` macOS und Linux-Container (git 2.34 – kein `merge-tree --write-tree` verwenden).
- **Abhängigkeiten:** RF-18.

### RF-20 · Nummern: Was auf dem Server liegt, bleibt
- **Priorität:** P1 · **Bereich:** Kern
- **Ist-Zustand:** `nextNumber(in:)` (:518) vergibt `max+1` lokal; `renumberDuplicates(project:)` (:527) lässt das **ältere** die Nummer behalten; Aufrufer `createItem` (:547), `WorkflowCommands.sync` (:97), `RelayboxStore.syncProjects` (:1181).
- **Soll:** Reine Funktion `SharedBacklog.renumber(localNew: [WorkItem], server: [WorkItem]) -> (items: [WorkItem], changes: [(from: String, to: String)])`: Jedes nur lokal neue Vorhaben (in `base..L` hinzugekommen), dessen Nummer in `R` ein anderes Vorhaben trägt, bekommt die nächste freie Nummer (`max` über das Ergebnis + 1; Reihenfolge `created`, dann `id`) und die Notiz „Nummer V-7 war im gemeinsamen Backlog schon vergeben – jetzt V-9“. Terminal (aus `renumbered`): „<Projekt>: V-7 war schon vergeben (jemand war schneller) – dein Vorhaben heißt jetzt V-9.“ `renumberDuplicates` wird für gemeinsame Projekte nicht mehr aufgerufen (an den drei Stellen prüfen), bleibt für private unverändert.
- **Tests:** beide legen V-5 an, A überträgt zuerst → bei B wird es V-6 mit Notiz, A's V-5 unverändert; dreifach; V gegen B (gemeinsamer Zähler); ein einmal übertragenes Vorhaben ändert seine Nummer nie (Eigenschaft über 20 zufällige Abläufe mit festem Startwert).
- **Dateien:** `SharedBacklog.swift`, `TaskPool.swift`, `WorkflowCommands.swift`, `App/Mac/RelayboxStore.swift`.
- **Abnahme:** `swift test`; App-Build.
- **Abhängigkeiten:** RF-19.

### RF-21 · Person an Notizen und Vorhaben
- **Priorität:** P2 · **Bereich:** Kern + CLI + App
- **Ist-Zustand:** `ItemNote` (`Models.swift`) trägt `id, date, machine, text` – nur den Rechnernamen.
- **Soll:** `ItemNote.author: String?`, `WorkItem.createdBy: String?` (tolerant; **nur** beim Schreiben in ein gemeinsames Projekt gesetzt – private Vorhaben bleiben byte-gleich). Quelle `SharedBacklog.authorName(projectFolder:backlogCopy:machine:)`: `git config user.name` im Projektordner, sonst in der Backlog-Kopie, sonst der Rechnername. Keine E-Mail in den JSON-Dateien. Automatische Notizen (Zusammenführen, Umnummerieren) ohne Autor. Anzeige: `rb show` „16.12. 10:02 · Anna (buero-mac): …“, Cockpit-Detail und App-Inspektor ebenso; ohne `author` wie heute.
- **Dateien:** `Models.swift`, `TaskPool.swift`, `SharedBacklog.swift`, `WorkflowCommands.swift`, `TUI.swift`, `App/Mac/ItemInspectorView.swift`.
- **Tests:** privates Projekt: JSON ohne die Felder; gemeinsames: Felder gesetzt; `mergeAll` erhält `author`; Anzeige-Funktion `ItemNote.byline` („Anna (buero-mac)“ / „buero-mac“).
- **Abnahme:** `swift test`; App-Build; Fensterbild des Inspektors.
- **Abhängigkeiten:** RF-17.

### RF-22 · Umstellen in beide Richtungen
- **Priorität:** P1 · **Bereich:** Kern
- **Soll:** In `SharedBacklog`:
  - `adoptPlan(project:) -> AdoptPlan` (zählt Vorhaben, Features, Anhänge; sagt, ob es den Zweig schon gibt) und `adopt(project:plan:)`: **kein Zweig** → `create` mit allen Vorhaben (Nummern bleiben), nach erfolgreichem Push Einstellung auf gemeinsam, die Pool-Dateien wandern nach `projects/<Name>/privat-<JJJJ-MM-TT>/` (Sicherung, wird von `scanItems` nicht gelesen). **Zweig da, keine eigenen Vorhaben** → `connect`, Einstellung setzen. **Zweig da, eigene Vorhaben** → nach Rückfrage (RF-23) dazulegen (neue Nummern über `renumber`) oder im Sicherungsordner belassen.
  - `leave(project:)`: nur wenn `pendingCount == 0`, sonst Fehler „Erst übertragen: <n> Änderungen warten noch (rb sync <Projekt>).“; kopiert den Stand in den Pool (`projects/<Name>/tasks|features|attachments`), setzt die Einstellung auf privat, legt die Backlog-Kopie in den Papierkorb (`Trash`).
  - `restore(project:)` für „Zweig weg“: lädt die eigene Kopie als neuen Zweig hoch (ohne `--force`).
  - `strayPrivateItems(project:) -> Int`: Vorhaben, die bei gemeinsam eingestelltem Projekt noch unter `projects/<Name>/tasks` im Pool liegen (von einer älteren Fassung auf einem zweiten Rechner); Meldung in RF-23.
  - Scheitert der Push mitten im Umstellen, bleiben Pool und Einstellung unverändert (privat), die halbe Kopie wird entfernt.
- **Dateien:** `SharedBacklog.swift`, `TaskPool.swift`.
- **Tests:** Zählungen vor/nach gleich (Vorhaben, Features, Anhänge, Nummern); Abbruch (Push-Haken lehnt ab) → Pool byte-gleich, Einstellung privat; hin und zurück; `leave` mit Wartendem verweigert; `restore`; `strayPrivateItems`.
- **Abnahme:** `swift test` beide Systeme.
- **Abhängigkeiten:** RF-19, RF-20.

### RF-23 · `rb`: Befehl, automatisches Übertragen, Anzeige
- **Priorität:** P1 · **Bereich:** CLI
- **Soll:**
  - `CLIArguments`/`CLIHelp` (unter EINRICHTUNG):
    ```
    rb projekt backlog [Projekt]             Zeigt, wo das Backlog liegt (privat im Pool | gemeinsam im Projekt-Repo)
    rb projekt backlog <Projekt> gemeinsam   Backlog im Projekt-Repo führen – für alle, die am Projekt arbeiten
    rb projekt backlog <Projekt> privat      Backlog wieder nur im eigenen Pool führen
    ```
    Schalter `--zweig <Name>`, `--wiederherstellen`.
  - Rückfrage (noch kein Zweig), Dateiende = nein:
    ```
    Backlog von „wetterstation“ ins Projekt-Repo legen?
      • 12 Vorhaben, 2 Features und 3 Anhänge ziehen um (Nummern bleiben).
      • Sie liegen dann auf einem eigenen Zweig „relaybox/backlog“ im Repo.
      • Alle, die das Repo lesen können, sehen das Backlog; alle, die schreiben können, ändern es.
      • Dein Eingang und deine KI-Rollen bleiben privat.
    Fortfahren? [j/N]
    ```
    Erfolg: „✓ wetterstation: Backlog liegt jetzt im Projekt-Repo (12 Vorhaben übertragen). Kolleginnen und Kollegen: rb projekt backlog wetterstation gemeinsam“. Zweig da, eigene Vorhaben: „wetterstation hat schon ein gemeinsames Backlog (37 Vorhaben). Deine 4 privaten Vorhaben dazulegen? Sie bekommen dort neue Nummern. [j/N]“ – bei Nein: „Deine 4 Vorhaben bleiben im Pool unter <Ordner> liegen.“ Zurück: „Backlog von „wetterstation“ wieder privat führen? Der aktuelle Stand (41 Vorhaben) wird in deinen Pool kopiert. Das gemeinsame Backlog im Repo bleibt für die anderen bestehen – Änderungen von dort kommen bei dir nicht mehr an. [j/N]“
  - **Übertragen an einer Stelle** am Ende von `RBMain.run`: für jedes gemeinsame Projekt mit `pendingCount > 0` einmal `SharedBacklog.sync` (20 s). Ohne Netz bleibt der Exit-Code des Befehls (das Vorhaben ist gespeichert), dazu die `!`-Zeile `offline`. Reine Lese-Befehle (`ideen`, `show`, `status`, `hilfe`) lösen nichts aus.
  - `WorkflowCommands.sync` (:97): nach `GitSync.sync` je gemeinsamem Projekt `SharedBacklog.sync` (ersetzt dort `renumberDuplicates`); Fehler → Exit 1. Kopie fehlt noch → `connect`. `park` (:133): Wartendes übertragen.
  - Anzeige: `rb ideen`: Kennzeichen `wartet` an noch nicht übertragenen Vorhaben; ist `lastSync` älter als 1 Stunde, eine Zeile „Gemeinsames Backlog: Stand von <TT.MM. HH:MM> – Neuestes holen: rb sync <Projekt>“; `rb ideen --alle` und `rb status`: `(gemeinsam)` hinter dem Projektnamen; `StatusRow`: Spalte Vorhaben „· gemeinsam“ bzw. „· gemeinsam, 2 warten“.
  - `rb zuordnen`: „… ist jetzt V-14 in <Projekt> (gemeinsames Backlog – für alle im Projekt sichtbar).“
  - `rb vorschlagen` in einem gemeinsamen Projekt: nach dem KI-Lauf „<n> vorgeschlagene Ideen ins gemeinsame Backlog übertragen? [J/n]“ (Dateiende = nein); bei Nein werden sie wieder entfernt.
  - `rb sync`/`rb projekt backlog`: bei `strayPrivateItems > 0`: „<n> Vorhaben von <Projekt> liegen noch privat im Pool (von einem Rechner mit älterer Relaybox) – ins gemeinsame Backlog übernehmen: rb projekt backlog <Projekt> gemeinsam“.
  - Spiegel `.relaybox/backlog.md` (`syncBacklogFile` :756): zweite Kopfzeile bei gemeinsamen Projekten „Gemeinsames Backlog (Zweig relaybox/backlog) · abgeglichen <Zeit> · <n> Änderungen warten auf Übertragung“.
- **Dateien:** `CLIArguments.swift`, `CLIHelp.swift`, `StatusRow.swift`, `TaskPool.swift`, `RBMain.swift`, `WorkflowCommands.swift`.
- **Tests:** `CLIArgumentsTests` (neue Befehle, Schalter), `StatusRowTests`, Hilfe-Test.
- **Abnahme (Skript, Test-Pool, zwei Zustandsordner `A`/`B`, lokales Bare-Repo, Attrappen-KI):** `rb projekt backlog demo gemeinsam` (A) → `rb neu "Probe"` (A) → `rb sync demo` (B) → `rb ideen` (B) zeigt das Vorhaben; `origin` unerreichbar machen, `rb neu` (A) → Exit 0 mit `!`-Zeile, `rb ideen` zeigt `wartet`, `rb sync` → Exit 1; wieder erreichbar → `rb sync` überträgt; `rb ideen` ohne Netz kehrt sofort zurück.
- **Abhängigkeiten:** RF-19 – RF-22.

### RF-24 · Gemeinsames Backlog erkennen (für Kolleginnen mit eigenem Pool)
- **Priorität:** P2 · **Bereich:** Kern + CLI
- **Soll:** `SharedBacklog.isOffered(inProjectFolder:branch:) -> Bool` prüft `refs/remotes/origin/relaybox/backlog` im Projektordner (kein Netz). Steht das Projekt auf privat, sagen `rb projekt add` und `rb sync` einmal je Lauf: „<Projekt> hat ein gemeinsames Backlog im Repo. Verwenden: rb projekt backlog <Projekt> gemeinsam“. (App-Knopf in RF-26.)
- **Dateien:** `SharedBacklog.swift`, `WorkflowCommands.swift`, `RBMain.swift`.
- **Tests:** Hinweis nur bei privat eingestellten Projekten mit vorhandenem Zweig.
- **Abhängigkeiten:** RF-23.

### RF-25 · Cockpit: gemeinsames Backlog
- **Priorität:** P2 · **Bereich:** CLI
- **Soll:** Kopfzeile „<Projekt> · gemeinsames Backlog“; Kennzeichen `wartet` in der Liste; nach ändernden Aktionen Übertragen mit Meldungszeile (Texte der Tabelle oben, gekürzt auf die Breite); beim Start und bei `r` nur Holen auf einem Hintergrund-Thread – die Tasten bleiben bedienbar, das Ergebnis erscheint als Meldungszeile und löst ein Neuzeichnen aus; `?`-Hilfe: „Gemeinsames Backlog: Änderungen werden nach jeder Aktion übertragen; „wartet“ = noch nicht übertragen (Nummer kann sich ändern).“
- **Dateien:** `Sources/rb/TUI.swift`.
- **Abnahme:** Pseudo-Terminal mit zwei Zustandsordnern: Vorhaben in A anlegen → in B nach `r` sichtbar; ohne Netz erscheint „… nicht erreichbar (VPN an?) – 1 wartet“ und das Cockpit bleibt bedienbar.
- **Abhängigkeiten:** RF-23.

### RF-26 · Mac-App: gemeinsames Backlog
- **Priorität:** P2 · **Bereich:** App
- **Ist-Zustand:** Kontextmenü des Projekts in `ContentView.swift` (um :434, neben „Kategorie zuordnen“); `syncProjects` (:1181), `parkProjects` (:1244).
- **Soll:** Untermenü „Backlog“ mit „Privat (nur meine Rechner)“ ✓ / „Gemeinsam im Projekt-Repo …“; Bestätigungsblatt mit den vier Punkten aus RF-23 und Knöpfen „Gemeinsam führen“ / „Abbrechen“ (zurück: „Privat führen“). Keine git-Worte außer hinter „Details“ („Zweig relaybox/backlog“). Symbol `person.2` neben dem Projektnamen, Hilfe „Gemeinsames Backlog im Projekt-Repo“, VoiceOver-Name „<Projekt>, gemeinsames Backlog“; Kennzeichen „<n> warten“ am Projekt; Kennzeichen „wartet“ an der Karte mit Hilfe „Noch nicht ins gemeinsame Backlog übertragen – die Nummer kann sich dabei noch ändern“. Übertragen 2 s nach der letzten Änderung in `Task.detached`; Einbau in `syncProjects`/`parkProjects` (abbrechbar wie RB-135); Holen beim Start und bei „Neu einlesen“ im Hintergrund. Meldungen über `appMessage`. Hinweis-Knopf „Gemeinsames Backlog verwenden …“ bei `isOffered`. „Archivieren …“ für Projekte ohne github.com-Adresse deaktiviert, Hilfe „Archivieren geht nur für Projekte auf github.com“. Unter XCTest und im Debug-Build mit `RELAYBOX_POOL` kein Netz. Neuer Startwert `RELAYBOX_DEBUG_BACKLOG=gemeinsam|wartet:2|offline` (`DebugStart.swift`, in `AGENTS.md` nachtragen).
- **Dateien:** `App/Mac/ContentView.swift`, `BoardView.swift`, `RelayboxStore.swift`, `ProjectState.swift`, `DebugStart.swift`, `AGENTS.md`.
- **Abnahme:** App-Build; Fensterbilder hell/dunkel für alle drei Startwerte (Menü, Blatt, Kennzeichen, Meldung); `RELAYBOX_DEBUG_BEDIENHILFEN=1` ohne „OHNE NAMEN“.
- **Abhängigkeiten:** RF-22, RF-24.

### RF-27 · Archiv kennt das gemeinsame Backlog
- **Priorität:** P2 · **Bereich:** Kern + CLI + App
- **Ist-Zustand:** `ProjectArchive.prepareArchive` (:378) verlangt eine github.com-Adresse; `localSafetyProblem` (:793); Texte sagen „Backlog bleibt im Pool“ (`CLIHelp`, `ContentView` um :448, `ArchivePlan`).
- **Soll:** Wartendes blockiert: „Am gemeinsamen Backlog von „<Name>“ warten noch <n> Änderungen auf die Übertragung – erst „Stand holen“, dann nochmal.“ (als weiterer Punkt in `problems`/`appProblems`). Texte je Projekt: „Backlog bleibt im Repo (nur noch lesbar)“ statt „bleibt im Pool“. Die Backlog-Kopie geht mit dem Projektordner in den Papierkorb (`archive`, `cleanUpLeftoverFolders` auf den anderen Rechnern). Reaktivieren verbindet neu (`connect`). `openItemCount(project:)` zählt über die Weiche.
- **Dateien:** `ProjectArchive.swift`, `CLIHelp.swift`, `ArchiveCommands.swift`, `App/Mac/ContentView.swift`, `ArchiveView.swift`.
- **Tests:** `ProjectArchiveTests` mit `FakeGitHub` und gemeinsamem Projekt: Wartendes → abgelehnt; sauber → archiviert, Kopie im Papierkorb; Reaktivieren → Kopie wieder da.
- **Abhängigkeiten:** RF-22.

### RF-28 · Anhänge im gemeinsamen Backlog begrenzen
- **Priorität:** P3 · **Bereich:** Kern + App
- **Soll:** `SharedBacklog.maxAttachmentBytes = 2 * 1024 * 1024`; `saveAttachment` (:713) wirft in gemeinsamen Projekten darüber: „Der Anhang ist zu groß für das gemeinsame Backlog (<Größe>, höchstens 2 MB) – bitte verkleinern oder im Projekt ablegen.“ Gilt auch beim Umstellen (`adoptPlan` nennt zu große Anhänge; sie bleiben im Sicherungsordner, das Vorhaben bekommt eine Notiz).
- **Tests:** an der Grenze (genau 2 MB geht, 1 Byte mehr nicht); privates Projekt unbegrenzt.
- **Abhängigkeiten:** RF-17.

### RF-29 · „in Arbeit bei <Name>“
- **Priorität:** P3 · **Bereich:** Kern + CLI + App
- **Soll:** Reine Funktion `WorkItem.workingAuthor -> (name: String, since: Date)?`: jüngste `[entwickelt-mit:…]`-Notiz mit `author`, solange die Stufe „Bauen“ ist. Kennzeichen „bei Anna“ in `rb ideen`, Cockpit und App-Karte. `rb start`/`rb <KI>` fragt, wenn jemand anderes zuletzt daran gebaut hat: „V-12 ist bei Anna in Arbeit (seit 15.12.). Trotzdem starten? [j/N]“ (Dateiende = nein).
- **Tests:** `workingAuthor` (kein Autor, eigener Name, fremder Name, Stufe Fertig).
- **Abhängigkeiten:** RF-21.

### RF-30 · Doku: Im Team arbeiten
- **Priorität:** P2 · **Bereich:** Doku
- **Soll:** README-Abschnitt „Im Team arbeiten: gemeinsames Backlog“: Einrichten (ein Befehl je Person), was privat bleibt (Eingang, KI-Rollen), Arbeiten ohne VPN („wartet“), Sichtbarkeit (wer das Repo lesen darf, liest das Backlog – bei einem öffentlichen Repo jeder), alle eigenen Rechner zuerst aktualisieren, Störungen (Tabelle oben in Kurzform). Checkliste für die Repo-Verwaltung: Rechte „Contribute“ und „Create branch“; keine Pull-Request-Pflicht auf `relaybox/*` (sonst TF402455 bzw. GitHub-Regelsatz); „Limited Refs“ auf älteren TFS-Servern (Zweig als Favorit markieren); klassische Pipelines mit Zweig-Filter `*`; Aufräum-Automatiken für alte Zweige ausnehmen. `AGENTS.md`: Leitsatz „Null Rechner-Kopplung“ ergänzen („… das Backlog über den eigenen Sync-Ordner oder – je Projekt einstellbar – über einen eigenen Zweig im Projekt-Repo“), Struktur `SharedBacklog`, Regel „`TaskPool` ruft nie git auf; gemeinsame Backlogs nur über `SharedBacklog`“.
- **Abhängigkeiten:** RF-23 – RF-27.

### RF-31 · Probelauf an einem echten TFS/Azure DevOps Server (gesperrt bis zur Freigabe)
- **Priorität:** P2 · **Bereich:** Abnahme (Eigentümer oder eine Person mit Zugang)
- **Warum:** Ob der Server eigene Refs `refs/relaybox/*` annimmt („Stand sichern“), ist weder als erlaubt noch als verboten dokumentiert.
- **Soll:** In einem Test-Repo auf dem Server: `git push origin HEAD:refs/relaybox/probe/x`, `git ls-remote origin 'refs/relaybox/*'`, löschen; dazu einmal der Ablauf aus RF-23 (Backlog anlegen, zweite Person verbindet sich, direkter Push auf `relaybox/backlog`). Ergebnis in den README-Abschnitt („belegt mit <Server-Fassung>“). **Nur wenn** eigene Refs abgelehnt werden, folgt eine neue Karte: `park` legt den Stand als Zweig `relaybox/park/<Rechner>/<Branch>` ab, merkt es in `relaybox.parkAsBranch`, `sync` holt `+refs/heads/relaybox/park/*:refs/relaybox/*`.
- **Abnahme:** Protokoll; bis dahin sagt die Doku: „„Stand sichern“ mit TFS/Azure DevOps Server ist nicht belegt.“
- **Abhängigkeiten:** RF-23.

---

## Stapel C – Windows (`rb` + Cockpit)

**Gemeinsame Festlegungen für diesen Stapel**

- Kennzeichnung: **[belegt]** = im Code oder einer Quelle gelesen · **[unbelegt]** = Annahme; RF-35 (Spike) ersetzt diese Marken durch Ergebnisse. Auf Windows wurde bisher nichts ausgeführt.
- Hart POSIX sind heute: `Shell.swift` (`signal`, `kill`, `getpgid`), `AIRunner.swift` (`posix_spawn`, `waitpid`, Suchpfade mit `:`), `Models.swift` (`gethostname`, `realpath`, `/dev/null`), `Trash.swift` (`getuid`, freedesktop), `Sources/rb/TUI.swift` (termios, `poll`, `ioctl`, `SIGWINCH`), `Sources/rb/TerminalUI.swift` (`isatty`, Zwischenablage); dazu rund 12 Pfadprüfungen `hasPrefix("/")` und fünf Starts über `/usr/bin/env` (`GitSync.runGit` :76, `GitHubUpdater.checkViaGit`, `GitHubCLI.system`, `GitHubCLI.sshHostName`, ein Test).
- Plattform-Aufrufe werden gebündelt, nicht gestreut: `Sources/RelayboxCore/Platform/ProcessControl.swift`, `HostInfo.swift`, `ConsoleSetup.swift`; `Sources/RelayboxCore/PathStyle.swift`; `Sources/rb/Terminal/TerminalDriver.swift`, `PosixTerminal.swift`, `WindowsTerminal.swift`; `Sources/RelayboxCore/WindowsConsoleInput.swift`.
- Neue Regel für `AGENTS.md` („Windows im Blick“, kommt mit RF-45; gilt ab RF-32): kein `/usr/bin/env`, kein `hasPrefix("/")` als Pfadprüfung, keine POSIX-Aufrufe (`kill`, `signal`, termios, `poll`, `getuid`, `realpath`, `rename`) außerhalb der Plattform-Dateien, Pfade nie per Zeichenkette verketten, Programme nur über `AIRunner.findBinary` suchen, nie `.cmd`/`.bat` mit freiem Text starten.
- RF-32 – RF-34 ändern alle Systeme und sind ohne Windows prüfbar; sie dürfen vor dem Rest ausgeliefert werden. RF-35 ff. brauchen die Windows-CI.

### RF-32 · Pfadregeln für zwei Welten (`PathStyle`/`PathRules`) – alle Systeme
- **Priorität:** P1 · **Bereich:** Kern
- **Ist-Zustand:** „Absolut“ heißt überall `hasPrefix("/")`: `RelayboxPaths.home` (`Paths.swift:9`), `configDir` (:20), `tildePath` (:37), `PathCheck.contains` (:48), `RelayboxConfig.configURL`/`configVariableProblem` (`Models.swift` ~518–535, Notnagel `/dev/null/relaybox-config`), `expandTilde` (~648), `ProjectEntry.portablePath`/`localPath`/`hasUnsafePath`/`lexicalComponents`/`physicalComponents` (~423–488, `realpath`), `Trash.swift:37`, `TaskPool.swift` ~832, `ReviewVerdict.sameFolder` (`DriveRules.swift:286`), `PoolMigration.examplePoolPath`, `ProjectArchive.displayPath`. `relativePath` im Pool ist zwischen Rechnern geteilt: Schreibt ein Windows-Rechner `C:\Projekte\x`, hielte ein Mac das für einen relativen Namen und klonte in einen Ordner `C:\Projekte\x` **im Projekte-Ordner**. `PoolPath.isSafeComponent` (`PoolPath.swift:9`) erlaubt Namen, die Windows nicht anlegen kann (`A: Neu`, `CON`, „Name.“).
- **Soll:**
  ```swift
  public enum PathStyle: Sendable { case posix, windows; public static let current: PathStyle }
  public enum PathRules {
      static func isAbsolute(_ p: String, style: PathStyle = .current) -> Bool          // "/x" | "C:\x", "C:/x", "\\srv\frei"
      static func isForeignAbsolute(_ p: String, style: PathStyle = .current) -> Bool   // Pfad im Stil des anderen Systems
      static func components(_ p: String, style: PathStyle = .current) -> [String]      // teilt an "/" (Windows auch "\"), löst "."/".."
      static func equal(_ a: String, _ b: String, style: PathStyle = .current) -> Bool  // Windows: ohne Groß-/Kleinschreibung
      static func searchPathEntries(_ value: String, style: PathStyle = .current) -> [String]  // ":" bzw. ";"
      static func isPortableName(_ s: String) -> Bool  // überall gültig: keine < > : " | ? * / \, Steuerzeichen, kein Punkt/Leerzeichen am Ende, nicht CON, PRN, AUX, NUL, COM1–9, LPT1–9 (auch mit Endung)
  }
  ```
  Alle Stellen oben rufen diese Funktionen (mit durchgereichtem `style`, damit Tests beide Welten fahren). Regeln: (1) im Pool immer `/` als Trenner; (2) `ProjectEntry.localPath` erkennt Pfade im Stil des anderen Systems und liefert „liegt hier nicht vor“ statt zu verketten – Meldung: „<Projekt>: Der im Pool gemerkte Ordner (<Pfad>) gehört zu einem anderen Rechner. Hier neu zuordnen: rb projekt add <Ordner>“ (den Befehl an die vorhandene Projekt-Verwaltung anpassen; App: „… gehört zu einem anderen Rechner. Ordne das Projekt hier neu zu.“); (3) `hasUnsafePath` teilt an `/` **und** `\`; (4) „liegt im Projekte-Ordner“ über `PathRules.equal`; (5) `configURL` wird `URL?`, der Notnagel `/dev/null/…` entfällt; (6) `expandTilde` kennt auch `~\…`; (7) `ReviewVerdict.sameFolder` normalisiert `\` → `/`, `/c/…` und `/mnt/c/…` → `c:/…`. `PoolPath`: **Lesen** bleibt wie heute; **Anlegen/Umbenennen** (Projekt, Kategorie, Anhang) verlangt `isPortableName`; `invalidNameMessage`: „„…“ ist kein gültiger Name (keine Schrägstriche, kein „..“, keines der Zeichen < > : " | ? *, kein Punkt oder Leerzeichen am Ende).“ Datenformat im Pool unverändert, nur festgeschrieben: `relativePath` = relativer Pfad mit `/` · `~/…` · oder absoluter Pfad des Rechners, der ihn schrieb.
- **Dateien:** `PathStyle.swift` (neu), `Paths.swift`, `Models.swift`, `PoolPath.swift`, `Trash.swift`, `TaskPool.swift`, `DriveRules.swift`, `PoolMigration.swift`, `ProjectArchive.swift`.
- **Tests:** `Tests/RelayboxCoreTests/PathRulesTests.swift` (neu), beide Stile: absolut, fremd-absolut, Bestandteile, Gleichheit, PATH-Zerlegung, Namen (`CON`, `NUL.txt`, „Name.“, `A:B`); `ProjectEntry` mit `C:\Users\a\Developer\p`, `c:/users/A/developer/p`, `\\srv\frei\p`, `/Users/a/p`; `sameFolder` mit `C:\…`, `/c/…`, `/mnt/c/…`.
- **Abnahme:** Test-Pool auf macOS/Linux mit `relativePath` `C:\x\y`: `rb sync` versucht **keinen** Klon, sondern zeigt die Meldung; ein vorhandenes Projekt `A:B` bleibt lesbar, Anlegen wird abgelehnt; bestehende Tests grün.
- **Abhängigkeiten:** keine.

### RF-33 · `Shell.run` ohne `/usr/bin/env`: Umgebung je Aufruf, Plattform-Schicht, Art des gefundenen Programms – alle Systeme
- **Priorität:** P1 · **Bereich:** Kern
- **Ist-Zustand:** `Shell.run(executable:arguments:cwd:timeout:forwardInterrupt:cancelGroup:)` (`Shell.swift:27`) hat keinen Umgebungs-Parameter; Signal-Code liegt mitten darin (:59–78, `forwardInterruptHandler` :223, `CancelRegistry.cancel` :173). `AIRunner.searchPaths` (:27) teilt `PATH` an `:`; `findBinary` (:43) liefert `String?`. `ShellTests` starten `/bin/sh -c …`.
- **Soll:**
  1. `Shell.run(…, environment: [String: String] = [:])` – wird über die geerbte Umgebung gelegt. `git`, `gh`, `ssh` werden über `AIRunner.findBinary` gesucht und direkt gestartet (`GIT_TERMINAL_PROMPT=0`, `GH_PROMPT_DISABLED=1`, `NO_COLOR=1` über `environment:`). Fehlt `git`: „`git` wurde auf diesem Rechner nicht gefunden.“
  2. `Platform/ProcessControl.swift`: `attachToKillGroup(_:)`, `forceKill(_:)`, `withInterruptHandling(child:body:)` – POSIX-Inhalt = der heutige Code, unverändertes Verhalten.
  3. `AIRunner.locate(_ name:searchPaths:pathExt:exists:) -> FoundTool?` mit `struct FoundTool { path: String; kind: .executable | .script }`; `findBinary` bleibt als Hülle. Suchpfad-Zerlegung über `PathRules.searchPathEntries`. Im Windows-Stil: Endungen aus `PATHEXT` (Vorgabe `.COM;.EXE;.BAT;.CMD`), **über alle Ordner erst `.exe`/`.com`, dann erst `.cmd`/`.bat`**.
  4. Neues ausführbares Ziel `rbtestkind` (im Paket, nicht ausgeliefert, kein Produkt): `echo <Text>`, `schlaf <s>`, `laerm <Bytes stdout> <Bytes stderr>`, `enkel <s>` (startet sich selbst und wartet), `argumente` (jedes Argument in eigener Zeile), `umgebung <Name>`. `ShellTests` nutzen es statt `/bin/sh`.
- **Dateien:** `Shell.swift`, `Platform/ProcessControl.swift` (neu), `AIRunner.swift`, `GitSync.swift`, `GitHubUpdater.swift`, `GitHubCLI.swift`, `Package.swift`, `Sources/rbtestkind/main.swift` (neu), `Tests/RelayboxCoreTests/ShellTests.swift`, `PoolAndSyncTests.swift` (:1194).
- **Tests:** Umgebung kommt beim Kind an (`rbtestkind umgebung GIT_TERMINAL_PROMPT`); `locate` mit eingespritzter Ordnerliste: `.exe` vor `.cmd` über Ordner hinweg, `kind` stimmt; bestehende Shell-Tests (große Ausgabe, Zeitgrenze, Abbruchgruppe) über `rbtestkind`.
- **Abnahme:** `grep -rn '/usr/bin/env' Sources` ohne Treffer; `swift test` macOS + Linux; `scripts/install-linux.sh` und der App-Build liefern weiter nur `rb` aus.
- **Abhängigkeiten:** RF-32.

### RF-34 · Cockpit: Terminal-Treiber herauslösen (ohne Verhaltensänderung) – alle Systeme
- **Priorität:** P1 · **Bereich:** CLI
- **Ist-Zustand:** `TerminalGuard` (`TUI.swift:10–43`), `enterTUI` (~1622), `leaveTUI` (~1642), `readKey` (~1654), `readByte` (~1693), `readPending`, `termSize` (~1701) und rohe `write(STDOUT_FILENO, …)`-Aufrufe liegen in `RelayboxTUI`. `UI.isTerminal`/`useColorOut`/`useColorErr` (`TerminalUI.swift:15–23`) rufen `isatty`.
- **Soll:**
  ```swift
  protocol TerminalDriver {
      var isInteractive: Bool { get }
      func enterRaw(); func leaveRaw()
      func size() -> (cols: Int, rows: Int)
      func read(timeoutMs: Int32?) -> TerminalInput?   // .byte(UInt8) | .resize | .eof ; nil = Zeit abgelaufen
      func write(_ bytes: [UInt8])
      func installExitGuard()
  }
  ```
  Der POSIX-Code wandert 1:1 nach `Sources/rb/Terminal/PosixTerminal.swift`; `RelayboxTUI` spricht nur noch den Treiber. `Platform/ConsoleSetup.swift` im Kern: `Console.prepare()` (POSIX: nichts), `Console.isTerminal(.stdin/.stdout/.stderr)`, `Console.readLine()`; `UI.*` nutzt sie.
- **Dateien:** `Sources/rb/TUI.swift`, `TerminalUI.swift`, `Sources/rb/Terminal/TerminalDriver.swift`, `PosixTerminal.swift` (neu), `Sources/RelayboxCore/Platform/ConsoleSetup.swift` (neu).
- **Abnahme:** Cockpit im Pseudo-Terminal auf macOS und im Linux-Container, Protokoll vorher/nachher byte-gleich für: Start, Navigation, Formular mit eingefügtem mehrzeiligem Text, Größe ändern, `q`.
- **Abhängigkeiten:** RF-33.

### RF-35 · Spike: Windows-Job, der baut und Fragen beantwortet
- **Priorität:** P1 · **Bereich:** CI (Wegwerf-Branch, wird nicht übernommen)
- **Soll:** Branch mit Job auf `windows-latest`: Toolchain über `compnerd/gha-setup-swift` (per Commit-SHA festgenagelt; aktuelle stabile Swift-Fassung), `swift build --target RelayboxCore` → Fehlerliste sichern. Ein Probe-Programm beantwortet: (a) Form von `URL(fileURLWithPath: "C:\\Users\\a").path`; (b) gibt es `FileManager.trashItem`; (c) ersetzt atomares Schreiben eine vorhandene Datei, auch wenn ein anderer Prozess sie offen hat; (d) wie behandelt `Process` eine `.cmd` mit Argument `a&echo X` (Beleg für die Befehlseinschleusung); (e) baut `swift build -c release --static-swift-stdlib`, und welche DLLs braucht `rb.exe` (`dumpbin /dependents`); (f) gibt es `Get-Clipboard -Format Image` in `powershell.exe`; (g) `SHFileOperationW` mit `FOF_ALLOWUNDO` auf einem Temp-Ordner, auch auf einem Laufwerk ohne Papierkorb (`subst`-Laufwerk); (h) übersetzt `_write` im Textmodus `\n` → `\r\n`; (i) kann conhost 24-Bit-Farbe und markiertes Einfügen (`?2004`).
- **Abnahme:** Ergebnisse stehen als Tabelle am Ende dieses Plans („Ergebnisse des Windows-Spikes“) und ersetzen die Marken [unbelegt] in RF-36 – RF-44; weicht ein Ergebnis von einer Annahme ab, wird die betroffene Karte vor ihrer Umsetzung angepasst. Push des Spike-Branches nur mit Freigabe des Eigentümers.
- **Abhängigkeiten:** RF-32 – RF-34 (damit die Fehlerliste klein ist).

### RF-36 · Kern baut und testet unter Windows; CI-Job `test-windows`
- **Priorität:** P1 · **Bereich:** Kern + CI
- **Soll:** `#if os(Windows) import WinSDK` nur in den Plattform-Dateien. `HostInfo`: Rechnername über `GetComputerNameExW(ComputerNameDnsHostname)` (danach `sanitizedMachineName`), eigener Programmpfad über `GetModuleFileNameW`. `ProcessControl` Windows: Kind nach dem Start einem Job-Objekt zuordnen (`CreateJobObjectW`, `AssignProcessToJobObject`), bei Zeitgrenze/Abbruch `TerminateJobObject` (Foundations `terminate()` ist `TerminateProcess` und trifft nur den einen Prozess [belegt]); Strg-C über `SetConsoleCtrlHandler(handler, TRUE)` mit Handler, der `TRUE` liefert – **nicht** `SetConsoleCtrlHandler(NULL, TRUE)` (das Ignorieren erbt das Kind). `RelayboxPaths`: Home = `HOME` nur als absoluter Windows-Pfad, sonst `USERPROFILE`; `configDir` = `%LOCALAPPDATA%\Relaybox`; `stateDir` = `%LOCALAPPDATA%\Relaybox\state`. Konfiguration `\r\n`-fest (`parseLine` entfernt `\r`, geschrieben wird immer `\n`); gleiches für `projects.conf` und `.git/info/exclude`. Gemeinsame Schreibfunktion `PoolFile.writeAtomically(_:to:)` für alle atomaren Schreibstellen (`TaskPool.swift` ~239, 352, 583, 707; `PoolMigration.swift:84`; `Models.swift` ~642; `Trash.swift` ~141) mit bis zu drei Wiederholungen (50/150/400 ms) bei „Datei wird verwendet“. `PoolMigration.detectSyncFolders` ergänzt `iCloudDrive` und die Umgebungsvariablen `OneDrive`/`OneDriveCommercial`. `Trash` unter Windows vorerst `.leftForGood("Auf diesem Rechner kann Relaybox noch nichts in den Papierkorb legen – der Ordner bleibt liegen.")` (echter Papierkorb: RF-39). Im Manifest werden nur unter Nicht-Windows gebaute Ziele (später `rb-dienst`) ausgenommen. Tests: POSIX-only-Fälle mit `#if !os(Windows)` und Windows-Gegenstück (`_putenv_s` in `TestEnvironment`, `file:///`-Adressen für `insteadOf`, Symlink- und Rechte-Tests ausgenommen). CI: Job `test-windows` in `.github/workflows/ci.yml` (`windows-latest`, Aktion per SHA, `timeout-minutes: 45`, `swift build`, `swift test`), zunächst `continue-on-error: true`.
- **Dateien:** `Platform/*.swift`, `Paths.swift`, `Models.swift`, `PoolFile.swift`, `TaskPool.swift`, `PoolMigration.swift`, `Trash.swift`, `Package.swift`, `Tests/RelayboxCoreTests/*`, `.github/workflows/ci.yml`.
- **Tests:** Konfigurationsdatei mit `\r\n` lesen und schreiben (alle Systeme); `writeAtomically` mit eingespritztem Fehler → drei Versuche; unter Windows: Zeitgrenze beendet Kind **und Enkel** (`rbtestkind enkel`).
- **Abnahme:** Windows-Job grün; macOS/Linux unverändert grün; die Liste der unter Windows übersprungenen Tests steht mit Begründung im Commit-Text.
- **Abhängigkeiten:** RF-35.

### RF-37 · `rb` ohne Cockpit unter Windows: Konsole, Farben, Umlaute, Eingabe, `rb install`
- **Priorität:** P1 · **Bereich:** CLI
- **Soll:** `Console.prepare()` am Anfang von `RBMain` für **jeden** Befehl: `SetConsoleOutputCP(65001)`, `SetConsoleCP(65001)`, `ENABLE_VIRTUAL_TERMINAL_PROCESSING` einschalten; am Ende zurücksetzen. `Console.isTerminal` = `GetConsoleMode(handle)` gelingt. `TerminalColorMode.detect(environment:platform:vtEnabled:)` (`TerminalKeys.swift` ~361): unter Windows `.full`, wenn VT eingeschaltet werden konnte; `NO_COLOR` gilt weiter. `Console.readLine()` liest unter Windows von einer Konsole über `ReadConsoleW` (UTF-16). Texte: Beispielpfad beim Erststart über `examplePoolPath` mit `\` (`rb pool setzen "~\kDrive\Relaybox-Pool"`); kein Terminal erkannt (Git Bash ohne Pseudo-Konsole) – einmal auf stderr: „Hinweis: Dieses Fenster meldet sich nicht als Terminal – das Cockpit startet in Windows Terminal, PowerShell oder der Eingabeaufforderung.“ `rb install` unter Windows trägt den Ordner der laufenden `rb.exe` in den Benutzer-PATH ein (Registrierung `HKCU\Environment`, danach `WM_SETTINGCHANGE`): „Befehl `rb` eingerichtet: <Ordner> steht jetzt im Suchpfad (PATH). Bitte ein neues Terminal öffnen.“ · „Befehl `rb` ist schon eingerichtet: <Ordner>“ · „Der Suchpfad (PATH) ließ sich nicht ändern (<Grund>). Bitte <Ordner> von Hand unter „Umgebungsvariablen für dieses Konto bearbeiten“ eintragen.“ `PathCheck.contains` und `warnIfNotInPath` (`RBMain.swift` ~588) über `PathRules`. `rb hilfe`: „rb install   rb in den Suchpfad bringen (macOS: Verknüpfung, Linux: Kopie, Windows: PATH-Eintrag)“. `rb update` bei neuer Fassung unter Windows: „    Laden: https://github.com/<Repo>/releases/latest (rb-windows-x64.zip) – oder das Installationsskript erneut ausführen.“
- **Dateien:** `Platform/ConsoleSetup.swift`, `TerminalKeys.swift`, `CLIHelp.swift`, `Sources/rb/RBMain.swift`, `TerminalUI.swift`.
- **Tests:** `TerminalColorMode.detect` für alle Kombinationen; `PathCheck.contains` im Windows-Stil (`;`, Groß-/Kleinschreibung, `\` am Ende).
- **Abnahme (CI-Rauchtest unter Windows, Temp-Ordner für Pool/Projekte/Konfiguration):** `rb --version`, `rb hilfe`, `rb neu "Größe prüfen – äöü"`, `rb status`, `rb show V-1`; Ausgabe byte-genau als UTF-8 verglichen; in eine Datei umgeleitet enthält sie keine Escape-Folgen; `NO_COLOR=1` schaltet Farbe ab; `rb hilfe` nennt keinen Unix-Pfad.
- **Abhängigkeiten:** RF-36.

### RF-38 · KI-CLIs unter Windows starten – sicher
- **Priorität:** P1 · **Bereich:** Kern + CLI
- **Ist-Zustand:** `AIRunner.spawnInteractive` (:118) nutzt `chdir`, `signal`, `posix_spawn`, `waitpid`. Foundation startet Kinder unter Windows mit `CreateProcessW(nil, <Befehlszeile>)` [belegt, im Quelltext gelesen]; eine `.cmd` läuft dann über `cmd.exe`, dessen Regeln Foundations Quoting nicht abdeckt („BatBadBut“). Über npm installierte CLIs liegen als `.cmd` vor; Auftragstexte stammen aus dem geteilten Pool.
- **Soll:**
  1. Reine Funktion `AIRunner.launchDecision(tool: FoundTool, arguments: [String], hasFreeText: Bool, style: PathStyle) -> .start(executable, arguments) | .refuse(message)`:
     - `.executable` → Start wie heute;
     - `.script` ohne freien Text → `cmd.exe /d /c "<Pfad>"`;
     - `.script` mit Auftragstext (`rb claude "…"`, `rb pruefen`, `rb release`, `rb design`, `rb bild`, `rb vorschlagen`, `rb ausarbeiten`) → **nicht starten:** „`<name>` ist auf diesem Rechner nur als Skript-Verknüpfung installiert (<Datei>). Damit kann rb keinen Auftragstext sicher übergeben. Bitte `<name>` über das Installationsprogramm des Herstellers oder über winget installieren – oder die Sitzung ohne Auftrag starten (`rb <name>`).“
     - Befehlszeile länger als 32 000 Zeichen (Windows) → „Der Auftrag ist für Windows zu lang (<n> Zeichen, höchstens 32 000). Bitte das Vorhaben kürzen oder die Sitzung ohne Auftrag starten.“
  2. `spawnInteractive` Windows-Zweig: `Process` mit `currentDirectoryURL` und geerbten Standard-Handles, `waitUntilExit()`; vorher Konsolenmodus und Codepage merken, danach zurücksetzen.
  3. Feste Suchordner unter Windows (nach `PATH`): `%USERPROFILE%\.local\bin`, `%LOCALAPPDATA%\agy\bin`, `%APPDATA%\npm`, `%LOCALAPPDATA%\Microsoft\WinGet\Links`, `%ProgramFiles%\Git\cmd`, `%ProgramFiles%\GitHub CLI`.
- **Dateien:** `AIRunner.swift`, `Platform/ProcessControl.swift`, `Sources/rb/WorkflowCommands.swift`.
- **Tests:** `launchDecision` auf allen Systemen (Skript + Text → Ablehnung mit dem Satz; Skript ohne Text → `cmd.exe /d /c`; Länge). Unter Windows-CI: Attrappe `claude.exe` (= `rbtestkind argumente`, kopiert) bekommt einen Auftrag mit `"`, `&`, `%PATH%`, `^`, Zeilenumbruch und Umlauten **unverändert als ein Argument**; Attrappe `codex.cmd` + Auftrag → Ablehnung, kein Start; `codex.cmd` ohne Auftrag → Start.
- **Abnahme:** Windows-Job grün; macOS/Linux unverändert.
- **Abhängigkeiten:** RF-33, RF-36.

### RF-39 · Papierkorb unter Windows
- **Priorität:** P1 · **Bereich:** Kern
- **Ist-Zustand:** `Trash.moveToTrash` hat `#if os(macOS) … #else moveToFreedesktopTrash` (`getuid`). Unter Windows kann „in den Papierkorb“ still zu endgültigem Löschen werden (Laufwerk ohne Papierkorb, Ordner zu groß) [unbelegt → RF-35 g].
- **Soll:** Windows-Zweig: Vorprüfung (`GetDriveTypeW == DRIVE_FIXED`, `SHQueryRecycleBinW` für das Laufwerk gelingt), dann `SHFileOperationW` mit `FO_DELETE`, `FOF_ALLOWUNDO | FOF_NOCONFIRMATION | FOF_SILENT | FOF_WANTNUKEWARNING` (voller Pfad, doppelt nullterminiert), danach `fAnyOperationsAborted` und „Quelle weg?“ prüfen. Nicht sicher → der Ordner bleibt: `.leftForGood("Auf diesem Laufwerk gibt es keinen Papierkorb – der Ordner bleibt liegen.")` bzw. `"Der Ordner ist für den Papierkorb zu groß – er bleibt liegen."`. Prüfungen einspritzbar. `linkerSettings` für `shell32` nur unter Windows, falls nötig. Das im Spike belegte Verhalten steht als Kommentar am Code.
- **Dateien:** `Trash.swift`, `Package.swift`.
- **Tests:** eingespritztes „Laufwerk ohne Papierkorb“ → `.leftForGood`, Ordner noch da (alle Systeme); unter Windows-CI: Temp-Ordner verschwindet, `SHQueryRecycleBinW` zählt einen Eintrag mehr.
- **Abhängigkeiten:** RF-36.

### RF-40 · Cockpit: Windows-Treiber
- **Priorität:** P1 · **Bereich:** CLI + Kern
- **Soll:** `Sources/rb/Terminal/WindowsTerminal.swift`: Eingabemodus `ENABLE_VIRTUAL_TERMINAL_INPUT | ENABLE_WINDOW_INPUT`, **ohne** `ENABLE_LINE_INPUT`, `ENABLE_ECHO_INPUT`, `ENABLE_PROCESSED_INPUT` (Strg-C kommt als Byte 0x03 an); Ausgabemodus `ENABLE_PROCESSED_OUTPUT | ENABLE_VIRTUAL_TERMINAL_PROCESSING | DISABLE_NEWLINE_AUTO_RETURN`; alte Modi merken und in `leaveRaw` zurücksetzen. Lesen: `WaitForSingleObject(hStdin, ms)` + `ReadConsoleInputW`. Größe: `GetConsoleScreenBufferInfo` (`srWindow`). Schreiben über `WriteFile` auf das Konsolen-Handle (keine Zeilenenden-Umwandlung). `installExitGuard`: `SetConsoleCtrlHandler` für `CTRL_CLOSE_EVENT`/`CTRL_BREAK_EVENT` → `leaveRaw`; `atexit` bleibt. Kern, rein und überall testbar: `WindowsConsoleInput.translate(_ event: ConsoleEvent, state: inout State) -> [TerminalInput]` mit eigenem Typ `ConsoleEvent { .key(down: Bool, unicode: UInt16), .resize }` (kein `INPUT_RECORD` in der Signatur): Key-up verwerfen, `unicode == 0` verwerfen, UTF-16 → UTF-8 (Surrogatpaare über zwei Ereignisse), Resize → `.resize`. Daraus bedient sich der unveränderte `TerminalKey.decode`.
- **Dateien:** `Sources/rb/Terminal/WindowsTerminal.swift` (neu), `Sources/RelayboxCore/WindowsConsoleInput.swift` (neu), `Sources/rb/TUI.swift` (Treiberwahl).
- **Tests:** `WindowsConsoleInput` auf allen Systemen: Umlaut, Emoji als Surrogatpaar, Pfeil als `ESC [ A`, Strg-C = 0x03, Key-up verworfen, Resize.
- **Abnahme:** Tests grün; Vorabnahme von Hand (Teil von RF-47): Start, Pfeile, Tab, Umlaute im Formular, mehrzeiliges Einfügen löst keine Tastenbefehle aus, Größe ändern zeichnet neu, `q` und Fenster-Schließen hinterlassen eine brauchbare Konsole.
- **Abhängigkeiten:** RF-34, RF-37.

### RF-41 · Nur-online-Dateien unter Windows erkennen
- **Priorität:** P2 · **Bereich:** Kern
- **Soll:** `PoolFile.presence` Windows-Zweig: `GetFileAttributesW` (öffnet die Datei nicht); `FILE_ATTRIBUTE_RECALL_ON_DATA_ACCESS` (0x00400000), `FILE_ATTRIBUTE_RECALL_ON_OPEN` (0x00040000) oder `FILE_ATTRIBUTE_OFFLINE` (0x1000) → `.onlineOnly(.windowsCloud)`. Attribut-Abfrage einspritzbar. Texte aus RF-4 (`windowsCloud`), „diesem Mac“ wird im Kern zu „diesem Rechner“, wo der Satz auch unter Windows erscheint.
- **Tests:** eingespritzte Attribute → `presence`; `PoolPresenceNotice` für `windowsCloud`.
- **Abnahme:** am echten kDrive/OneDrive in RF-47 gegengeprüft (dass kDrive genau diese Attribute setzt, ist [unbelegt]).
- **Abhängigkeiten:** RF-1 – RF-4, RF-36.

### RF-42 · Bild aus der Zwischenablage unter Windows
- **Priorität:** P3 · **Bereich:** CLI
- **Ist-Zustand:** `ClipboardAttachment.saveScreenshot` (`TerminalUI.swift` ~170–232): macOS `NSPasteboard`, sonst `wl-paste`/`xclip`.
- **Soll:** Windows-Zweig: `powershell.exe -NoProfile -NonInteractive -Command` mit `Get-Clipboard -Format Image` und `.Save(<eigener Temp-Pfad>.png, Png)` über `Shell.run` (`timeout: 15`); der Pfad ist ein eigener Temp-Pfad, kein Pool-Text. Fehler statt `toolMissing`: „Das Bild aus der Zwischenablage ließ sich nicht lesen (PowerShell fehlt oder ist gesperrt).“; ohne Bild unverändert „Kein Bild/Screenshot in der Zwischenablage gefunden.“
- **Abnahme:** CI: ohne Bild → der Satz; mit Bild von Hand in RF-47.
- **Abhängigkeiten:** RF-37.

### RF-43 · Gemeinsames Backlog unter Windows: Sperre und Tests
- **Priorität:** P2 · **Bereich:** Kern
- **Soll:** `SharedBacklog.withLock` Windows-Zweig über `LockFileEx` (`LOCKFILE_EXCLUSIVE_LOCK | LOCKFILE_FAIL_IMMEDIATELY`) in derselben Warteschleife. `SharedBacklogTests` laufen unter Windows: Haken der Bare-Repos sind Shell-Skripte (laufen über die Bash von Git für Windows); Dateinamen im Backlog über `PathRules.isPortableName`; `.gitattributes` `* -text` und `core.autocrlf=false` belegen byte-gleiche JSON-Dateien trotz `core.autocrlf=true` in der globalen Testkonfiguration.
- **Tests:** Sperre; ein Vorhaben mit Umlauten und `\n` im Text geht byte-gleich hin und zurück.
- **Abhängigkeiten:** Stapel B, RF-36.

### RF-44 · Paket und Installation: ZIP, Skript, Release
- **Priorität:** P1 · **Bereich:** CI + Skripte
- **Soll:** Der Windows-Job baut `swift build -c release`, sammelt `rb.exe` und die Laufzeit-DLLs (Liste per `dumpbin /dependents`, rekursiv; aus dem Runtime-Ordner der Toolchain) in `Relaybox\`, legt `LICENSE` und `HINWEISE-Swift-Laufzeit.txt` (Apache 2.0 mit Runtime-Ausnahme) dazu, packt `rb-windows-x64.zip` und lädt es als Artefakt hoch. Rauchtest: in leeren Ordner entpacken, `PATH` auf `C:\Windows\System32` kürzen, `rb.exe --version` muss laufen. `scripts/install-windows.ps1`: lädt die ZIP der neuesten Fassung (oder `-Quelle <Pfad zur ZIP>`), entpackt nach `%LOCALAPPDATA%\Programs\Relaybox`, ruft `rb install`; mit `-AusQuelle` baut es lokal. Meldungen des Skripts auf Deutsch: „Relaybox <Fassung> ist installiert. Bitte ein neues Terminal öffnen und `rb pool` starten.“ `docs/release.md`: Windows-Schritt (ZIP aus dem CI-Lauf des Tags an das GitHub-Release hängen). `GitHubUpdater` unverändert.
- **Dateien:** `.github/workflows/ci.yml`, `scripts/install-windows.ps1` (neu), `docs/release.md`.
- **Abnahme:** Rauchtest grün; das Skript läuft in der CI gegen das Artefakt (`-Quelle`), danach `rb --version` in einer neuen Shell.
- **Abhängigkeiten:** RF-37 – RF-40.

### RF-45 · Doku und Regeln für Windows
- **Priorität:** P2 · **Bereich:** Doku
- **Soll:** README: Kopfzeile „macOS, Linux & Windows“; neuer Abschnitt „Windows (Terminal-Cockpit `rb`)“: „Voraussetzung: Windows 11 oder Windows 10 (22H2), `git` (Git for Windows) und mindestens eine KI-CLI. Optional: `gh` (GitHub CLI) für `rb archivieren`/`rb archiv`. Empfohlen: Windows Terminal. Installieren (PowerShell): `irm https://raw.githubusercontent.com/<Repo>/main/scripts/install-windows.ps1 | iex` – danach ein neues Terminal öffnen und `rb pool` starten. Wichtig: Den Pool-Ordner im Explorer auf „Immer auf diesem Gerät behalten“ stellen. Eine Windows-App gibt es nicht.“ Dazu: Git Bash zeigt kein Cockpit; `git config --global core.longpaths true`; KI-CLIs als `.exe` installieren (nicht per npm), sonst kann `rb` ihnen keinen Auftrag übergeben; wer WSL nutzt, nimmt das Linux-Programm; `rb.exe` ist nicht signiert (das Installationsskript umgeht die Browser-Warnung); Tabelle zu `rb install`; Ort der Konfiguration (`%LOCALAPPDATA%\Relaybox`). `AGENTS.md`: „macOS, Linux & Windows“, Abschnitt „Windows im Blick“ (Regeln aus den Festlegungen oben; lokal prüfbar nur über die reinen Funktionen, sonst CI oder Windows-VM), Struktur (`Platform/`, `PathStyle`, `WindowsConsoleInput`, `Terminal/`, `rbtestkind`).
- **Abhängigkeiten:** RF-44.

### RF-46 · CI-Job `test-windows` wird Pflicht
- **Priorität:** P2 · **Bereich:** CI
- **Soll:** `continue-on-error` entfernen; Laufzeit im Commit-Text notieren. (Den Job in die geforderten Prüfungen des Repos aufzunehmen, ist eine Einstellung bei GitHub – der Eigentümer.)
- **Abnahme:** drei grüne Läufe in Folge (mit Freigabe gepusht).
- **Abhängigkeiten:** RF-36 – RF-44.

### RF-47 · Abnahme am echten Windows (gesperrt: Hauptsitzung mit dem Eigentümer)
- **Priorität:** P1 · **Bereich:** Abnahme
- **Soll:** Auf Windows 11 (VM genügt), je einmal in Windows Terminal + PowerShell 7, Windows Terminal + `cmd`, conhost + Windows PowerShell 5.1, Git Bash: Umlaute ein/aus; Größe ändern; mehrzeiligen Text einfügen; Strg-C; Fenster schließen, während das Cockpit läuft; KI-Sitzung starten und beenden (Konsole danach in Ordnung?); `rb pruefen` mit Strg-C abbrechen; `rb sync`/`rb park` gegen ein Wegwerf-Repo; Archivieren mit Papierkorb; Bild aus der Zwischenablage; Platzhalter in einem Wegwerf-Ordner von kDrive/OneDrive; SmartScreen-Verhalten des Pakets; README-Befehle einmal durchgespielt. Echte KI-CLIs nur mit Freigabe und nur im Wegwerf-Repo (`agy` erst nach Freigabe des Ordners dort).
- **Abnahme:** Protokoll mit Befunden; Fehler werden Karten. **Erst danach erscheint die erste Windows-Fassung.**
- **Abhängigkeiten:** RF-36 – RF-46.

**Später (nicht Teil dieses Plans):** winget-Manifest · ARM64-Build · Cockpit-Rauchtest über Pseudo-Konsole in der CI · npm-Verknüpfungen auflösen · lange Aufträge über eine Temp-Datei · statisches Linken, sobald die Toolchain es stabil kann · Signatur.

---

## Stapel D – Relaybox-Dienst (`rb-dienst`)

**Gemeinsame Festlegungen für diesen Stapel**

Paketziele (kein fremdes Paket; unter Windows nicht gebaut):

```swift
.target(name: "RelayboxDienst", dependencies: ["RelayboxCore"], path: "Sources/RelayboxDienst"),
.executableTarget(name: "rb-dienst", dependencies: ["RelayboxDienst"], path: "Sources/rb-dienst"),
.testTarget(name: "RelayboxDienstTests", dependencies: ["RelayboxDienst"], path: "Tests/RelayboxDienstTests"),
```

Alles Testbare liegt in `RelayboxDienst`; `Sources/rb-dienst/main.swift` bleibt wenige Zeilen. In `RelayboxCore` kommt nur, was `rb` und App auch brauchen (Marker, `DienstState`, Erlaubnis lesen/schreiben, Status lesen, Auftragstexte, `ReviewRun`). `rb` und die Mac-App hängen **nie** von `RelayboxDienst` ab; die App bettet `rb-dienst` nicht ein.

Lokale Konfiguration des Dienstes – **nie im Pool**: `RelayboxPaths.configDir/dienst.conf` (oder `RELAYBOX_DIENST_CONFIG`, absoluter Pfad, Regeln wie `RELAYBOX_CONFIG`), Format wie die bestehende `config`, Rechte 0600:

```
NAME="bauserver"                 # Pflicht, ausdrücklich gesetzt (Container-Hostnamen sind zufällig)
POOL="/pool"                     # wie rb; RELAYBOX_POOL überschreibt; leer = Betrieb ohne Pool (RF-66)
DATEN="/daten"                   # Arbeitskopien, Protokolle, Lauf-Tagebuch
PROJEKTE="wetterstation"         # Komma-Liste: nur diese Projekte baut der Dienst (zweite Seite der Erlaubnis)
LAUSCHT="127.0.0.1:8787"
LAUSCHT_UEBERALL="nein"          # "ja" erlaubt 0.0.0.0 (Docker; Port dann nur auf der VPN-Adresse veröffentlichen)
ADRESSE="https://bauserver.example.ts.net"    # erlaubte Host-/Origin-Angabe der Web-Seite
ERLAUBTE_NETZE="127.0.0.0/8,::1,100.64.0.0/10,fd7a:115c:a1e0::/48"
ZEIT_BAUEN_MIN="60"
ZEIT_PRUEFEN_MIN="20"
ZEIT_AUSLIEFERN_MIN="15"
SETZZEIT_SEK="30"
NACHBESSERN="1"
UNBELEGTE_KI="nein"
PROJEKT.wetterstation.AUSLIEFERN="./deploy.sh staging"     # Befehl nur hier, nie im Pool
```

Geheim und nie im Pool, Repo oder Protokoll: der **Zugangscode** der Web-Seite (Datei `zugangscode`, 0600, neben `dienst.conf`; wird erzeugt, nicht gewählt: 20 Zeichen aus `SystemRandomNumberGenerator`, mindestens 100 Bit), die **Anmeldungen der KI-CLIs und von `gh`** (gehören den CLIs selbst; `rb-dienst` liest, kopiert und speichert sie nie), **API-Schlüssel** (Umgebungsdatei des Dienstes). Der gestartete KI-Prozess bekommt eine bereinigte Umgebung (keine `RELAYBOX_DIENST_*`).

Daten beim Projekt (klein; liegen unter `TaskPool.projectRoot` – also im Pool oder, bei gemeinsamem Backlog, auf dem Backlog-Zweig) und im Pool:

```
<Projektwurzel>/dienst.json                              Erlaubnis + Einstellungen – schreiben rb, App, Web-Seite
<Projektwurzel>/dienst-laeufe/<VorhabenID>.<Dienst>.json Belegung/Lauf – schreibt nur dieser Dienst
<Pool>/dienst/<Dienst>/status.json                       Lebenszeichen – schreibt nur dieser Dienst
```

`dienst.json`: `{ "version": 1, "dienste": { "bauserver": { "erlaubt": true, "von": "<Rechner>", "am": "<ISO-Zeit>", "ausliefern": false } }, "bauen": "claude", "pruefen": "codex", "ziel": "vorschlag" }` – `bauen`/`pruefen` leer → `organize.json › cli`; `ziel`: `vorschlag` (Zweig + Vorschlag zum Übernehmen) oder `zweig`; `ausliefern` ist nur der Schalter. Tolerant lesen, unbekannte Schlüssel beim Schreiben behalten.
Lauf-Datei: `{ "lauf": "20261216-201502-V-12", "phase": "bauen", "seit": "…", "lebenszeichen": "…", "zweig": "relaybox/dienst/V-12", "bauKI": "claude", "pruefKI": "codex", "runde": 0, "versuch": 1 }`; Phasen `wartet`, `vorbereiten`, `bauen`, `pruefen`, `hochladen`, `ausliefern`; nach dem Ende gelöscht.
`status.json`: `{ "fassung", "instanz", "lebenszeichen", "laeuft": {projekt, vorhaben, phase}?, "wartend": n, "anmeldungen": {"claude": "ok|fehlt|laeuft-ab:<Datum>", …}, "letzterFehler": "…" }` – geschrieben bei jedem Zustandswechsel und sonst alle 5 Minuten.

Marker im Verlauf des Vorhabens:

| Marker | schreibt | Anzeige (`displayText`) |
|---|---|---|
| `[dienst:freigabe:<Dienst>] Zum Bauen freigegeben` | rb, App, Web-Seite | „Zum Bauen freigegeben für <Dienst>“ |
| `[dienst:zurueck:<Dienst>] Freigabe zurückgenommen` | rb, App, Web-Seite | „Freigabe zurückgenommen“ |
| `[dienst:stopp:<Dienst>] Abbruch angefordert` | rb, App, Web-Seite | „Abbruch angefordert“ |
| `[dienst:start:<Dienst>] Bau gestartet (<KI-Label>)` | Dienst | „<Dienst> baut (<KI-Label>)“ |
| `[entwickelt-mit:<ki>] Sitzung gestartet` (vorhanden) | Dienst | wie heute – trägt die Kreuz-Prüfung |
| `[ungeprueft] …`, `[pruefung:ok:<ki>] …`, `[pruefung:zurueck:<ki>] …` (vorhanden) | Dienst | wie heute – `reviewBadge` bleibt richtig |
| `[dienst:fertig:<Dienst>] Zweig <Name> hochgeladen. Vorschlag zum Übernehmen: <Adresse>` | Dienst | „Fertig gebaut von <Dienst> – …“ |
| `[dienst:ausgeliefert:<Dienst>] …` / `[dienst:ausliefern-fehler:<Dienst>] …` | Dienst | „Ausgeliefert“ / „Ausliefern fehlgeschlagen: …“ |
| `[dienst:fehler:<Dienst>] <ein Satz>` | Dienst | „<Dienst>: <Satz>“ |
| `[dienst:abgebrochen:<Dienst>] Bauen abgebrochen. Der Zwischenstand ist gesichert.` | Dienst | „Bauen abgebrochen“ |

Die Stufe bleibt dreistufig: Freigabe ändert sie nicht; beim Start setzt der Dienst „Bauen“. Nach bestandener Prüfung bleibt das Vorhaben in „Bauen“ mit „geprüft ✓“ – „Fertig“ setzt ein Mensch.

Bau-Aufrufe der KI-CLIs ohne Rückfragen (aus `--help` und Hersteller-Doku; **keiner im echten Lauf belegt** → RF-67):

| KI | Aufruf | Grenzen |
|---|---|---|
| `claude` | `claude -p <Auftrag> --permission-mode acceptEdits --allowedTools Bash,Read,Edit,Write --permission-prompts none --output-format json` | Auftrag vor `--allowedTools` (wie heute). Hooks und MCP-Server aus dem Projekt-Repo laufen ohne Vertrauensfrage. Fehlende Anmeldung kann als Ergebnis auf stdout stehen. Die genaue Schalterliste beim Umsetzen gegen `claude --help` der installierten Fassung prüfen. |
| `codex` | `codex exec -s workspace-write -C <Ordner> -o <Datei> <Auftrag>` | Standard ist nur lesen; `--full-auto` gibt es nicht mehr; braucht ein Git-Repo. Ob die Sandbox im unprivilegierten Container startet: unbelegt. |
| `agy` | `agy --mode accept-edits --print-timeout <Dauer> --output-format json -p <Auftrag>` | Nicht erlaubte Aktionen werden still abgelehnt, Exit 0. In einem Ordner, den `agy` nicht kennt, arbeitet es woanders (RB-116) → fester Arbeitsordner je Projekt, `ORDNER:`-Abgleich. Ob die Anmeldung ohne Schlüsselbund im Container hält: unbelegt. |
| `copilot` | – | gesperrt: „GitHub Copilot kann der Dienst nicht einsetzen – der Hersteller des Modells ist nicht erkennbar.“ |

Anmelden im Container (`rb-dienst anmelden`): `claude auth login` (oder `claude setup-token` → `CLAUDE_CODE_OAUTH_TOKEN`, oder `ANTHROPIC_API_KEY`), `codex login --device-auth` (oder API-Schlüssel), `agy login --no-browser` (oder `GEMINI_API_KEY` mit `"modelProvider": "gemini"`), `gh auth login` (oder `GH_TOKEN`, feingranular nur für die erlaubten Repos). Status ohne Auftrag: `claude auth status`, `codex login status`, `agy login --status`, `gh auth status`.

### RF-48 · Grundsatz und Doku-Gerüst: Dienst als getrenntes, freiwilliges Programm
- **Priorität:** P1 · **Bereich:** Doku
- **Ist-Zustand:** `AGENTS.md:7-8` und README (Leitsätze) verbieten Hintergrund-Bauen und zentrale Server ohne Ausnahme.
- **Soll:** Neuer Wortlaut: „**Kein Hintergrund-Bauen in `rb` und der App:** Beide starten KI-Sitzungen nur auf deine Auslösung und im Vordergrund. Selbstständiges Bauen gibt es nur mit dem getrennten, freiwilligen Programm `rb-dienst` auf einem Server deiner Wahl – und nur für Projekte, die es ausdrücklich erlauben. `rb` und die App zeigen dessen Zustand, mehr nicht.“ und „**Null Rechner-Kopplung:** … Auch der Relaybox-Dienst ist nur ein weiterer Rechner am Pool; die Rechner sprechen nicht miteinander.“ Neues `docs/dienst.md` als Gerüst (Was ist der Dienst · Sicherheit · Einrichten · Anmelden · Betrieb · Störungen), gefüllt in RF-65.
- **Abnahme:** beide Dateien nennen die Ausnahme; `grep -En '[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+|\.local\b' docs/dienst.md` findet nur die dokumentierten Beispielbereiche.
- **Abhängigkeiten:** keine.

### RF-49 · Prüf-Ablauf in den Kern (`ReviewRun`)
- **Priorität:** P1 · **Bereich:** Kern + CLI
- **Ist-Zustand:** `Workflow.reviewAndMerge` (`Sources/rb/WorkflowCommands.swift:714–894`) enthält Auftragstext, Prüferwahl, Lauf, Urteil (`ReviewVerdict.parse`), Ordner-Abgleich (`sameFolder`) und Notizen – verwoben mit `UI.*`, ohne Tests.
- **Soll:** `Sources/RelayboxCore/ReviewRun.swift`: `ReviewRun.prompt(item:project:developedWith:) -> String`, `ReviewRun.chooseReviewer(item:configured:installed:explicit:) -> Result<DriveKind, ReviewProblem>`, `ReviewRun.run(item:folder:reviewer:allowCommands:runner:) -> Outcome` mit `enum Outcome { passed(summary), rejected(summary), notRun(reason: NotRunReason) }` (`NotRunReason`: nicht installiert, Exit ≠ 0, kein Ergebnis, kein/fremder `ORDNER`), `ReviewRun.note(for:reviewer:) -> ItemNote?`. Der Runner ist austauschbar (Vorgabe `AIRunner.runPrompt`). `rb pruefen` ruft `ReviewRun` und behält nur Ausgabe und Rückfragen.
- **Dateien:** `ReviewRun.swift` (neu), `WorkflowCommands.swift`.
- **Tests:** alle Zweige mit Attrappen-Runner: Absturz, fehlender `ORDNER`, falscher Ordner, unklar, ok, zurück, kein zulässiger Prüfer, Copilot als Bau-KI; Auftragstext als Schnappschuss.
- **Abnahme:** Ausgaben und Exit-Codes von `rb pruefen` mit Attrappen vor/nach zeichengleich (Skript über die sechs Fälle; Protokolle vergleichen).
- **Abhängigkeiten:** keine (vor RF-58).

### RF-50 · Bau-Auftrag als reine Funktion (`BuildPrompt`)
- **Priorität:** P2 · **Bereich:** Kern
- **Ist-Zustand:** Der Text „Bearbeite Vorhaben …“ steckt in `launchAI` (:490).
- **Soll:** `BuildPrompt.text(item:project:unattended: Bool, reviewFeedback: String? = nil) -> String`. `unattended` hängt an: „Arbeite ohne Rückfragen. Committe lokal, pushe nicht. Antworte am Ende mit `ORDNER: <absoluter Pfad des Arbeitsordners>` und `FERTIG: <Zusammenfassung>` oder `OFFEN: <was fehlt>`.“ `reviewFeedback` (Nachbessern): „Die Prüfung hat das Ergebnis zurückgegeben: <Grund>. Behebe das.“ `BuildPrompt.parseResult(_ output:) -> (folder: String?, done: String?, open: String?)`. `launchAI` nutzt `text(…, unattended: false)`.
- **Tests:** Schnappschuss; der interaktive Text ist byte-gleich zu heute; `parseResult`.
- **Abhängigkeiten:** keine.

### RF-51 · Marker und Zustand: `[dienst:…]`, `DienstState`
- **Priorität:** P1 · **Bereich:** Kern
- **Ist-Zustand:** `NoteKind`, `ItemNote.marker`, `displayText` (`Models.swift` ~93–145); `saveItem` kodiert die Struktur neu (unbekannte Felder gingen verloren), Notizen überleben `mergeAll`.
- **Soll:** `NoteKind`-Fälle für die Marker der Tabelle oben mit `displayText`; `DienstMarker.release(dienst:)`, `.withdraw`, `.stop` … als Fabrikfunktionen. Reine Funktion `DienstState.of(_ item: WorkItem) -> .keine | .freigegeben(dienst) | .baut(dienst) | .fertig(dienst, adresse: String?) | .fehler(dienst, text) | .abgebrochen(dienst)` – der jüngste `dienst`-Marker entscheidet; `stopp` nach `start` bleibt `.baut` mit `stopRequested == true`. Dienstnamen über `PoolPath.isSafeComponent` und `sanitizedMachineName`.
- **Tests:** Marker ↔ `NoteKind` ↔ `displayText`; `DienstState.of` für alle Reihenfolgen, mehrere Dienste; ein Vorhaben mit Markern durch den Decoder der 1.0.1 (Kopie der alten Struktur im Test) und zurück → Notizen erhalten.
- **Abhängigkeiten:** keine.

### RF-52 · Erlaubnis je Projekt und Status-Dateien
- **Priorität:** P1 · **Bereich:** Kern
- **Soll:** `DienstPermission` (lesen/schreiben von `<Projektwurzel>/dienst.json`: `allowedServices`, `isAllowed(_:)`, `allow(_:by:)`, `forbid(_:)`, `deployEnabled`, `buildDrive`, `reviewDrive`, `target`; unbekannte Schlüssel bleiben; unlesbar/nur online → nichts schreiben), `DienstStatus` (lesen von `<Pool>/dienst/*/status.json`; `isAlive(now:)` = Lebenszeichen jünger als 15 Minuten), `TaskPool.dienstRuns(project:)` (Lauf-Dateien lesen). Alle Zugriffe über `PoolFile`, alle Namen über `PoolPath`. Ein Befehl in `dienst.json` (z. B. Schlüssel `ausliefernBefehl`) wird **nie** gelesen.
- **Tests:** tolerant; unbekannte Schlüssel bleiben; unlesbar → kein Schreiben; Weiche: bei gemeinsamem Backlog liegt `dienst.json` in der Backlog-Kopie.
- **Abhängigkeiten:** RF-2, RF-17, RF-51.

### RF-53 · `Shell.runLogged`: Protokoll in Datei, Gruppen-Ende
- **Priorität:** P1 · **Bereich:** Kern
- **Ist-Zustand:** `Shell.run` hält die ganze Ausgabe im Speicher; eine Zeitgrenze beendet nur den gestarteten Prozess.
- **Soll:** `Shell.runLogged(executable:arguments:cwd:environment:replaceEnvironment: Bool = false, logURL:timeout:cancelGroup:) -> ShellResult`: stdout/stderr fortlaufend in die Datei, Rückgabe die letzten 64 KB; das Kind läuft in eigener Prozessgruppe; bei Zeitgrenze/Abbruch geht an die **ganze Gruppe** erst `SIGINT`, nach 10 s `SIGTERM`, nach weiteren 5 s `SIGKILL` (über `ProcessControl`). `replaceEnvironment` für die bereinigte Umgebung.
- **Tests:** Kind mit Enkel (`rbtestkind enkel`) endet bei Zeitgrenze ganz; 5 MB Ausgabe landen in der Datei, der Speicher bleibt klein; Abbruch per Gruppe; Umgebung ersetzt.
- **Abhängigkeiten:** RF-33.

### RF-54 · `AIRunner`: Bau-Modus ohne Rückfragen
- **Priorität:** P1 · **Bereich:** Kern
- **Ist-Zustand:** `AIRunner.arguments(for:prompt:interactive:allowCommands:)` (:69) kennt „interaktiv“ und „Einmal-Antwort“.
- **Soll:** `enum AIMode { interactive, answer(allowCommands: Bool), build(folder: String, timeout: TimeInterval, resultFile: URL?) }`; `arguments(for:prompt:mode:)` liefert für `.build` die Aufrufe der Tabelle oben; die bisherige Signatur bleibt als Hülle. `AIRunner.unattendedBuildProblem(_ drive:) -> String?` (Copilot → der Satz oben). `AIRunner.isBuildVerified(_ drive:) -> Bool` – Tabelle im Code, anfangs überall `false` (RF-67 setzt sie). Für die Prüfung im Dienst bekommt `codex` zusätzlich `-s workspace-write`.
- **Tests:** Argumentlisten je KI; ein Auftrag, der mit `-` beginnt, wird nicht als Schalter gelesen; bestehende Aufrufe unverändert. Ein Test liest alle Quelltexte unter `Sources/rb` und `App/Mac` und stellt sicher, dass `.build(` dort nicht vorkommt.
- **Abhängigkeiten:** keine.

### RF-55 · `GitHubCLI.createPullRequest`
- **Priorität:** P2 · **Bereich:** Kern
- **Soll:** `GitHubCLI.createPullRequest(slug:head:base:title:body:) -> Result<String, GitHubProblem>` über `gh pr create --repo <slug> --head <Zweig> --base <Basis> --title … --body-file -` (Rumpf über stdin); liefert die Adresse; „gibt es schon“ → vorhandene Adresse über `gh pr view <Zweig> --json url`. `FakeGitHub` erweitern.
- **Tests:** Erfolg; schon vorhanden; nicht angemeldet → `appMessage` ohne `gh`-Wörter.
- **Abhängigkeiten:** RF-33.

### RF-56 · Paketziele, Konfiguration, `einrichten`/`anmelden`/`pruefen`/`status`
- **Priorität:** P1 · **Bereich:** Dienst
- **Soll:** Ziele wie oben (unter Windows per `#if !os(Windows)` im Manifest ausgenommen). `DienstConfig` (lesen/schreiben, Prüfungen). Befehle, alle Deutsch, `--help` je Befehl, Exit-Codes wie `rb`:
  - `rb-dienst einrichten` – fragt Name, Pool, Daten-Ordner, Projekte; erzeugt den Zugangscode und zeigt ihn einmal: „Zugangscode für die Web-Seite (nur jetzt sichtbar): …“
  - `rb-dienst anmelden [claude|codex|agy|gh]` – startet die **eigene** Anmeldung der CLI im Terminal und zeigt danach den Stand.
  - `rb-dienst pruefen` – Selbsttest ohne KI-Auftrag: Pool lesbar/schreibbar, `git` da, je CLI installiert/angemeldet/Fassung, erlaubte Projekte (beide Seiten), Klon-Zugriff (`git ls-remote`, Zeitgrenze). Zeilen `✓`/`✗` mit einem Satz.
  - `rb-dienst status` · `rb-dienst zugangscode neu` · `rb-dienst start` (Dauerlauf im Vordergrund; hier zunächst nur Lebenszeichen und Sperre) · `rb-dienst --version`.
  - Start ohne `NAME`: „Der Relaybox-Dienst braucht einen Namen. Einrichten: rb-dienst einrichten“. Läuft unter dem Namen schon eine andere Instanz (Lebenszeichen jünger als 15 Minuten mit anderer Kennung aus `DATEN/instanz`): „Unter dem Namen „bauserver“ läuft schon ein Relaybox-Dienst. Bitte einen anderen Namen wählen.“ Lokal `flock` auf `DATEN/dienst.lock`.
  - `scripts/install-linux.sh --dienst` baut zusätzlich `rb-dienst`. CI (Linux-Job): `swift build -c release --static-swift-stdlib --product rb-dienst`, `rb-dienst --version`, dieselbe `ldd`-Prüfung wie für `rb`.
- **Dateien:** `Package.swift`, `Sources/RelayboxDienst/*` (neu), `Sources/rb-dienst/main.swift` (neu), `Tests/RelayboxDienstTests/*` (neu), `scripts/install-linux.sh`, `.github/workflows/ci.yml`.
- **Tests:** Konfiguration (Pflichtfelder, `RELAYBOX_DIENST_CONFIG` relativ → unbrauchbar); Zugangscode-Erzeugung (Länge, Zeichenvorrat, Datei 0600); Namens-Sperre mit einstellbarer Uhr; ein Test liest `Package.swift` und prüft, dass Ziel `rb` nur `RelayboxCore` als Abhängigkeit hat.
- **Abnahme:** `rb-dienst --version`; `rb-dienst pruefen` mit Attrappen auf Temp-Ordnern; `ldd` sauber; App-Build unverändert (kein `rb-dienst` im Paket der App).
- **Abhängigkeiten:** RF-51, RF-52.

### RF-57 · Belegung und Auftragsliste
- **Priorität:** P1 · **Bereich:** Dienst
- **Soll:** `DienstQueue.next(now:) -> Claim?`: alle Projekte aus `PROJEKTE`, die den Dienst in `dienst.json` erlauben; Vorhaben mit `DienstState == .freigegeben(<eigener Name>)`, älteste Freigabe zuerst; ein Lauf zur selben Zeit. Belegen: Lauf-Datei mit Phase `wartet` schreiben, `SETZZEIT_SEK` abwarten (Uhr einspritzbar), neu lesen: liegt die Belegung eines anderen Dienstes vor, ein jüngerer `[entwickelt-mit:…]`-Marker eines anderen Rechners oder `[dienst:zurueck]` → zurückziehen (Datei löschen, kein Marker). Sonst `[dienst:start]` + `[entwickelt-mit:<ki>]` in **einem** `TaskPool.update`. Bei gemeinsamem Backlog zusätzlich `SharedBacklog.sync` vor und nach dem Belegen; ein abgelehnter Push heißt „jemand war schneller“ → neu holen, neu entscheiden (die Setzzeit entfällt dort). Fehlt eine der beiden Erlaubnis-Seiten, rührt der Dienst das Projekt nicht an – auch nicht zum Klonen.
- **Tests (`RelayboxDienstTests`, Temp-Pool, einstellbare Uhr):** zwei Dienste, Freigabe für einen → nur der baut; Mensch startet in der Setzzeit → Rückzug; Freigabe zurückgenommen → Rückzug; Projekt nur einseitig erlaubt → nichts; Reihenfolge.
- **Abhängigkeiten:** RF-56; RF-19 für den Backlog-Zweig.

### RF-58 · Bau-Lauf (`DienstRun`): vorbereiten → bauen → prüfen → hochladen
- **Priorität:** P1 · **Bereich:** Dienst
- **Soll:** Zustandsautomat mit austauschbaren Runnern (git, KI, gh), Lauf-Tagebuch `DATEN/protokolle/<Projekt>/<Lauf>/lauf.json`:
  1. **Vorbereiten:** Klon je Projekt unter `DATEN/arbeit/<Projekt>/` (ein fester Ordner je Projekt); `git fetch`; Basis = Standardzweig von `origin`; neuer Zweig `relaybox/dienst/<V-Nr>` (bei Wiederholung `…-2`); ist der Arbeitsordner nicht sauber → Stand per `GitSync.park` retten, hart auf die Basis setzen. `syncBacklogFile` + Ausschluss wie gewohnt.
  2. **Bauen:** Bau-KI = `dienst.json › bauen`, sonst `organize.json › cli`; nicht installiert/angemeldet, gesperrt oder unbelegt (ohne `UNBELEGTE_KI="ja"`) → `[dienst:fehler] <KI-Label> ist auf „<Dienst>“ nicht einsatzbereit: <Grund>.` Auftrag `BuildPrompt.text(…, unattended: true)` über `Shell.runLogged` (`bauen.log`). Danach selbst prüfen, nie nur den Exit-Code: `ORDNER` passt (`sameFolder`); es gibt Commits vor der Basis oder geänderte Dateien (diese als `<V-Nr>: <Titel>` über `stageAllExceptBacklog` committen). Nichts geändert → `[dienst:fehler] Die KI hat nichts geändert.` Falscher Ordner → `[dienst:fehler] Die KI hat in einem anderen Ordner gearbeitet (<Ordner>).`
  3. **Prüfen:** `ReviewRun` (`pruefen.log`); Prüfer über `chooseReviewer`. Kein zulässiger/einsatzbereiter Prüfer → Zweig hochladen, `[ungeprueft] …` + `[dienst:fehler] Keine Prüf-KI eines anderen Herstellers einsatzbereit.` – kein Vorschlag, kein Ausliefern.
  4. **Zurückgegeben:** bis `NACHBESSERN` Runden mit `reviewFeedback`, neuem `[entwickelt-mit]`-Marker, erneuter Prüfung; danach Ende mit `[pruefung:zurueck:…]`, der Zweig wird trotzdem hochgeladen.
  5. **Hochladen:** `git push origin <Zweig>` (nie `--force`). Vorschlag zum Übernehmen nur, wenn `ziel == vorschlag`, `GitHubSlug.parse` trifft, `gh` bereit ist und die Prüfung bestanden ist → `createPullRequest` (Titel `<V-Nr>: <Titel>`, Rumpf: Beschreibung, Kriterien, Prüf-Zusammenfassung). Sonst nur der Zweig (für TFS/Azure DevOps Server genügt das).
  6. **Abschluss:** `[dienst:fertig:…]`, Lauf-Datei löschen, Status schreiben, Arbeitsordner auf die Basis. Kann ein Ergebnis nicht in den Pool geschrieben werden (nicht lesbar, umgezogen), bleibt es im Lauf-Tagebuch und wird beim nächsten Durchgang nachgetragen.
  - Vor der Anzeige oder Ablage von Protokoll-Auszügen: bekannte Schlüsselmuster schwärzen (`sk-…`, `ghp_…`, `github_pat_…`, Werte der eigenen Umgebungsvariablen), Steuerzeichen entfernen (`LogRedaction.clean`). Protokolle nie im Pool; Aufräumen: älter als 30 Tage oder mehr als 500 MB.
- **Tests:** vollständiger Lauf mit Attrappen (`claude`/`codex`/`gh` als Skripte, echtes git gegen ein lokales Bare-Repo): Zweig im Bare-Repo, PR-Aufruf protokolliert, Notizen in der erwarteten Reihenfolge, `reviewBadge == .passed`, Stufe „Bauen“; Fälle: zurück + Nachbessern, keine Prüf-KI, nichts geändert, falscher `ORDNER`, Push abgelehnt, Pool mit `UMGEZOGEN.json`, Exit 0 ohne Änderung (agy-Fall); `LogRedaction`.
- **Abhängigkeiten:** RF-49, RF-50, RF-53 – RF-57.

### RF-59 · Abbrechen, Zeitgrenzen, Neustart-Erholung
- **Priorität:** P1 · **Bereich:** Dienst
- **Soll:** Zeitgrenzen aus der Konfiguration; überschritten → `[dienst:fehler] Das Bauen hat länger als 60 Minuten gedauert und wurde beendet. Der Zwischenstand ist gesichert.` **Abbrechen:** Der Dienst liest das Vorhaben auch während eines Laufs alle 30 s; bei `[dienst:stopp:<Name>]` (oder Knopf der Web-Seite) `Shell.cancel(group:)`, Zwischenstand per `GitSync.park` unter dem Dienstnamen sichern, `[dienst:abgebrochen]`, Lauf-Datei weg. **`SIGTERM` an den Dienst:** laufende KI abbrechen, Zwischenstand parken, Lauf-Datei auf `wartet`, `versuch` + 1. **Start nach Absturz:** Lauf in `bauen`/`pruefen` wird nicht mittendrin fortgesetzt – Zwischenstand parken, einmal neu von vorn (`versuch` 2); scheitert auch der: `[dienst:fehler] Der Bau wurde zweimal unterbrochen. Der Zwischenstand ist gesichert.` und keine Wiederholung ohne neue Freigabe. Phase `hochladen` ist wiederholbar; `ausliefern` wird **nie** von selbst wiederholt (`[dienst:ausliefern-fehler] Das Ausliefern wurde unterbrochen und nicht wiederholt.`). **Abgelaufene Anmeldung:** vor jedem Lauf prüfen; fehlt sie → `[dienst:fehler] <KI-Label> ist auf „<Dienst>“ nicht mehr angemeldet.`, kein Lauf. **Pool nicht erreichbar:** kein neuer Lauf.
- **Tests:** je Phase ein Neustart mit vorbereitetem Lauf-Tagebuch; Stopp-Marker mitten im Bau (Attrappe, die schläft) → geparkter Ref im Bare-Repo, Marker; Zeitgrenze; `SIGTERM` an einen echten `rb-dienst start` mit Attrappen → geparkter Stand, Exit 0.
- **Abhängigkeiten:** RF-58.

### RF-60 · Ausliefern (lokaler Befehl, Schalter im Projekt)
- **Priorität:** P2 · **Bereich:** Dienst
- **Soll:** Nur wenn (a) `dienst.json` für diesen Dienst `ausliefern: true` hat, (b) lokal `PROJEKT.<Name>.AUSLIEFERN` steht und (c) die Prüfung bestanden ist: Befehl über `/bin/sh -c` im Arbeitsordner (auf dem geprüften Zweig), Umgebung `RELAYBOX_PROJEKT`, `RELAYBOX_VORHABEN`, `RELAYBOX_ZWEIG`, `RELAYBOX_COMMIT`, über `Shell.runLogged` (`ausliefern.log`) mit Zeitgrenze. Ergebnis: `[dienst:ausgeliefert:<Dienst>] Ausgeliefert vom Zweig <Name> (noch nicht übernommen).` bzw. `[dienst:ausliefern-fehler:<Dienst>] Der Befehl endete mit Code <n>.` Ein Fehlschlag macht den Bau nicht ungeschehen. Schalter an, aber kein lokaler Befehl: `[dienst:fehler] Ausliefern ist für <Projekt> eingeschaltet, aber auf „<Dienst>“ ist kein Befehl hinterlegt.`
- **Tests:** ein Befehl in einer präparierten `dienst.json` wird nie ausgeführt (Markerdatei entsteht nicht); kein Ausliefern ohne bestandene Prüfung; keine Wiederholung nach Neustart; Umgebung kommt an.
- **Abhängigkeiten:** RF-59.

### RF-61 · HTTP-Server und Schutz (Zugangscode, Sitzung, CSRF, Netz-Liste)
- **Priorität:** P1 · **Bereich:** Dienst
- **Soll:** Eigener HTTP/1.1-Server (POSIX-Sockets, ein Thread je Verbindung, höchstens 16 gleichzeitig): Kopf höchstens 16 KB, Rumpf höchstens 256 KB, 10 s Lese-Zeitgrenze, immer `Connection: close`, nur `GET`/`POST` (sonst 405), `SIGPIPE` ignorieren, unter Glibc `Int32(SOCK_STREAM.rawValue)`, keine C-Globalen. Parser rein: `HTTPRequest.parse(Data) -> Result<HTTPRequest, HTTPParseError>`; Routen rein: `DienstWeb.handle(_ request:from peer: String, now:) -> HTTPResponse`. Schutz in dieser Reihenfolge:
  1. Lauscht nur auf `127.0.0.1`, außer `LAUSCHT_UEBERALL="ja"`.
  2. Absender-Adresse muss in `ERLAUBTE_NETZE` liegen (CIDR, IPv4 und IPv6), sonst 403; `X-Forwarded-For` wird nicht ausgewertet.
  3. `Host` muss zu `ADRESSE`, `localhost` oder der Lausch-Adresse passen, sonst 421.
  4. Zugangscode → Sitzung: 32 zufällige Byte als Cookie `rbd=…; HttpOnly; SameSite=Strict; Path=/` (+ `Secure` bei `https://`); Sitzungen nur im Speicher, 12 Stunden; Vergleich in konstanter Zeit; nach 5 falschen Versuchen 30 s Pause, verdoppelnd bis 15 Minuten (insgesamt, nicht je Adresse).
  5. CSRF: verstecktes Feld `csrf` je Sitzung in jedem Formular **und** `Origin`/`Referer` passt zu `ADRESSE`; Zustandsänderungen nur per `POST`.
  6. Kopfzeilen: `Content-Security-Policy: default-src 'none'; style-src 'unsafe-inline'; form-action 'self'; frame-ancestors 'none'`, `X-Content-Type-Options: nosniff`, `Referrer-Policy: no-referrer`, `Cache-Control: no-store`.
  7. Kein JavaScript, keine fremden Dateien; jeder Text aus Pool oder Repo wird HTML-maskiert (`HTML.escape`).
- **Tests:** Parser (zu großer Kopf, kaputte Zeile, fehlende Länge, doppelte Köpfe, Rumpf zu groß); Routen ohne Socket: ohne Sitzung → Weiterleitung nach `/anmelden`, falscher `Host` → 421, fremdes Netz → 403, fehlendes/falsches `csrf` → 403, fremder `Origin` → 403, Sperre nach Fehlversuchen (einstellbare Uhr), CIDR-Prüfung; ein Test mit echtem Socket auf `127.0.0.1:0`.
- **Abnahme:** Dienst mit Attrappen auf Temp-Ordnern: `curl -i http://127.0.0.1:<Port>/` → 303 nach `/anmelden`; mit `ERLAUBTE_NETZE="10.0.0.0/8"` → 403.
- **Abhängigkeiten:** RF-56.

### RF-62 · Seiten (Übersicht, Neu, Vorhaben, Protokoll, Dienst)
- **Priorität:** P1 · **Bereich:** Dienst
- **Soll:** Ein Spalten-Layout, `<meta name="viewport" content="width=device-width, initial-scale=1">`, große Knöpfe, hell/dunkel über `prefers-color-scheme`, `lang="de"`, jedes Feld mit `<label>`.

  | Pfad | Inhalt und Texte |
  |---|---|
  | `GET/POST /anmelden` | Überschrift „Relaybox-Dienst“ · Feld „Zugangscode“ · Knopf „Anmelden“ · Fehler „Der Zugangscode stimmt nicht.“ / „Zu viele Versuche. Bitte in <n> Sekunden noch einmal.“ |
  | `GET /` | „Läuft gerade“ (Projekt · V-Nr · Titel · „baut seit 12 Minuten“ / „wird geprüft“), „Wartet aufs Bauen“, „Zuletzt fertig“ (mit „geprüft ✓“ / „zurückgegeben“ / „Fehler“), Knopf „Neues Vorhaben“. Leer: „Gerade ist nichts zu tun.“ Lädt sich alle 20 s neu (`<meta http-equiv="refresh">`). |
  | `GET/POST /neu` | Felder „Projekt“ (nur erlaubte), „Titel“, „Beschreibung“, Auswahl „Vorhaben / Fehler“, Häkchen „Gleich zum Bauen freigeben“ · Knopf „Anlegen“ · Erfolg „V-14 angelegt.“ · ohne Titel „Bitte einen Titel eingeben.“ |
  | `GET /vorhaben/<Projekt>/<ID>` | Titel, Beschreibung, Abnahmekriterien, Verlauf (`displayText`) · Knöpfe je nach `DienstState`: „Zum Bauen freigeben“, „Freigabe zurücknehmen“, „Bauen abbrechen“ (mit Rückfrage-Seite „Wirklich abbrechen? Der Zwischenstand wird gesichert.“) · Link „Vorschlag zum Übernehmen ansehen“ · Link „Protokoll“ |
  | `GET /protokoll/<Projekt>/<Lauf>` | die letzten 200 Zeilen (geschwärzt, maskiert), Umschalter „Bauen / Prüfen / Ausliefern“; „Noch kein Protokoll.“ |
  | `GET /dienst` | „Anmeldungen“: je KI „angemeldet“, „Anmeldung läuft am <Datum> ab“ oder „nicht angemeldet – bitte auf dem Server anmelden“; „Pool-Ordner: erreichbar“ / „Der Pool-Ordner ist gerade nicht erreichbar.“; Fassung; „Läufe heute: <n>“; „Hier darf gebaut werden: …“; ohne erlaubtes Projekt: „Noch kein Projekt erlaubt das Bauen auf „<Dienst>“. Das stellst du in Relaybox am Rechner ein.“ |
  | `POST /abmelden` | zurück zu `/anmelden` |

  Übernehmen gibt es auf der Seite nicht. Neue Vorhaben über `TaskPool.createItem` (Weiche), Freigabe/Rücknahme/Abbruch über die Marker; bei gemeinsamem Backlog danach `SharedBacklog.sync`. Projekt- und Vorhaben-Angaben aus der Adresse werden gegen `PoolPath.isSafeComponent` und die Liste der erlaubten Projekte geprüft (sonst 404).
- **Tests:** je Seite ein Routen-Test (Texte vorhanden; `<script>` im Titel eines Vorhabens erscheint maskiert; fremdes Projekt → 404; `POST /neu` legt genau ein Vorhaben an); kein `<script` in irgendeiner Antwort.
- **Abnahme:** Dienst mit Attrappen; Seiten mit `curl` und einmal im Browserfenster bei 390 px Breite, hell und dunkel (Bildschirmfoto nur des Fensters).
- **Abhängigkeiten:** RF-58, RF-61.

### RF-63 · `rb`: `rb dienst`, `rb freigeben`, Abzeichen in Listen und Cockpit
- **Priorität:** P1 · **Bereich:** CLI
- **Soll:** `rb` schreibt nur Erlaubnis und Marker und zeigt den Zustand – **startet nie einen Bau**.
  - `rb dienst` – Liste aus `status.json`: „bauserver · baut V-12 (wetterstation) seit 12 Minuten“ · „bauserver · bereit“ · „bauserver · meldet sich nicht mehr (zuletzt 20:15)“ · „Kein Relaybox-Dienst im Pool gefunden.“
  - `rb dienst erlauben <Dienst> [-p Projekt]` → „✓ <Projekt>: „<Dienst>“ darf hier bauen. Auf dem Server muss das Projekt ebenfalls eingetragen sein (PROJEKTE in dienst.conf).“ · `rb dienst sperren <Dienst> [-p Projekt]` · `rb dienst ausliefern <an|aus> <Dienst> [-p Projekt]`.
  - `rb freigeben <V-Nr> [--dienst <Name>]` → „✓ V-12 ist zum Bauen freigegeben für „bauserver“.“ · `rb freigeben <V-Nr> --zurueck` · `rb dienst abbrechen <V-Nr>` → „Abbruch von V-12 ist angefordert – „bauserver“ sichert den Zwischenstand.“ Fehler: „Für <Projekt> ist kein Relaybox-Dienst erlaubt. Erlauben: rb dienst erlauben <Name>“ · mehrere erlaubt und kein `--dienst`: „Für <Projekt> sind mehrere Dienste erlaubt (<Liste>). Bitte einen nennen: rb freigeben V-12 --dienst <Name>“.
  - `rb ideen`, `rb show`, `rb status`, Cockpit (Stellen mit `reviewBadge`, `TUI.swift` ~1113/1212/1431): Abzeichen „freigegeben“, „Dienst baut“, „Dienst: Fehler“; Cockpit-Taste für Freigeben/Zurücknehmen in der `?`-Hilfe (freie Taste beim Umsetzen wählen und in README-Tastentabelle nachtragen).
  - `rb start`/`rb <KI>` bei `DienstState == .baut`: „V-12 wird gerade von „bauserver“ gebaut. Trotzdem hier starten? [j/N]“ (Dateiende = nein).
  - `CLIHelp`: Abschnitt „RELAYBOX-DIENST (optional)“.
- **Dateien:** `CLIArguments.swift`, `CLIHelp.swift`, `StatusRow.swift`, `Sources/rb/RBMain.swift`, `WorkflowCommands.swift`, `TUI.swift`.
- **Tests:** Argumente, Hilfe, `StatusRow`; Abzeichen-Text als reine Funktion `DienstState.badge`.
- **Abnahme:** Test-Pool mit erfundenem `status.json`: alle Befehle; Cockpit im Pseudo-Terminal zeigt die Abzeichen; `rb freigeben` ändert die Stufe nicht.
- **Abhängigkeiten:** RF-51, RF-52.

### RF-64 · Mac-App: Abzeichen, Knöpfe, Schalter je Projekt
- **Priorität:** P2 · **Bereich:** App
- **Ist-Zustand:** `BoardView.swift` (`reviewBadgePill`), `ItemInspectorView.swift` (~245), `SettingsView.swift`, Kontextmenü des Projekts in `ContentView.swift`.
- **Soll:** Karte: Abzeichen „Zum Bauen freigegeben“, „Wird von „<Dienst>“ gebaut“, „Fehler beim Bauen“ (mit VoiceOver-Namen). Inspektor: Knöpfe „Zum Bauen freigeben“ / „Freigabe zurücknehmen“ / „Bauen abbrechen“ (mit Rückfrage) – nur sichtbar, wenn das Projekt einen Dienst erlaubt. Kontextmenü des Projekts: Untermenü „Relaybox-Dienst“ mit Schalter „Bauen auf „<Dienst>“ erlauben“ und Erklärzeile im Bestätigungsblatt: „Der Relaybox-Dienst baut freigegebene Vorhaben selbstständig auf seinem Server und legt das Ergebnis als Vorschlag zum Übernehmen ab.“ Meldet sich ein Dienst nicht mehr: Hinweis am Projekt „„<Dienst>“ meldet sich nicht mehr (zuletzt <Zeit>).“ **Ohne Dienst im Pool erscheint nichts davon.** Startwert `RELAYBOX_DEBUG_DIENST=bereit|baut|fehler|still`.
- **Abnahme:** App-Build; Fensterbilder mit und ohne Dienst im Test-Pool (ohne: pixelgleich zu vorher bis auf nichts Neues); `RELAYBOX_DEBUG_BEDIENHILFEN=1` ohne „OHNE NAMEN“.
- **Abhängigkeiten:** RF-63.

### RF-65 · Bereitstellung: Dockerfile, compose, systemd-Einheit, Anleitung
- **Priorität:** P2 · **Bereich:** Doku + Paketierung
- **Soll:** `packaging/dienst/Dockerfile`: Stufe 1 `swift:6.0-jammy` baut `rb-dienst` und `rb` statisch; Stufe 2 `ubuntu:22.04` mit `git`, `ca-certificates`, `curl`, `gh`; KI-CLIs über Build-Argumente `MIT_CLAUDE`/`MIT_CODEX`/`MIT_AGY=1` nach den Installationswegen der Hersteller (Befehle beim Umsetzen aus deren Doku nehmen); Nutzer `relaybox` (nicht root). `compose.yml`: Datenbereiche `/pool`, `/daten`, `/home/relaybox`; Port nur als `<VPN-Adresse>:8787:8787`; kein Docker-Socket. `packaging/dienst/rb-dienst.service` (`User=relaybox`, `Restart=on-failure`, `KillMode=control-group`, `TimeoutStopSec=30`, `EnvironmentFile=`). `docs/dienst.md` gefüllt: erste Schritte (`… rb-dienst einrichten` → `anmelden` → `pruefen` → starten); LXC (unprivilegiert, `scripts/install-linux.sh --dienst`); Zugang nur per VPN (`tailscale serve` vor dem lokalen Port – **nicht** Funnel); wie der Pool auf den Server kommt (Syncthing/Nextcloud ohne Bildschirm; kDrive nicht belegt; ohne Pool mit gemeinsamem Backlog); **Sicherheit** in klaren Sätzen (wer Vorhaben schreiben darf, lässt Code auf dem Server laufen; eigener Container ohne weitere Geheimnisse; Token nur für die erlaubten Repos; Auslieferungs-Befehl nur lokal); **Anmeldung**: „Für einen Server empfehlen die Hersteller API-Schlüssel. Eine Abo-Anmeldung ist für die eigene, einzelne Nutzung gedacht. Bauen mehrere Personen über denselben Dienst, nimm API-Schlüssel.“ mit Links (Quellen unten); Hinweis, dass eine claude.ai-Anmeldung abläuft; Tabelle „belegt mit Fassung …“ (leer bis RF-67). README: kurzer Abschnitt „Relaybox-Dienst (optional)“ mit Verweis.
- **Abnahme:** das Bild baut in der CI ohne KI-CLIs; `rb-dienst pruefen` läuft im Container; `grep` findet in `packaging/` und `docs/dienst.md` keine Hostnamen, Tailnet-Namen oder IPs außer den Beispielen.
- **Abhängigkeiten:** RF-56 – RF-62.

### RF-66 · Dienst ohne Pool: nur am gemeinsamen Backlog im Repo
- **Priorität:** P2 · **Bereich:** Dienst
- **Warum:** Team-Fall und Sync-Dienste ohne Linux-Client.
- **Soll:** Ist `POOL` leer, kennt der Dienst seine Projekte aus `PROJEKT.<Name>.REPO="<Adresse>"` (und optional `PROJEKT.<Name>.ZWEIG`), verbindet je Projekt die Backlog-Kopie (`SharedBacklog.connect`) und liest/schreibt Vorhaben, `dienst.json` und Lauf-Dateien dort (über einen `TaskPool` auf einem lokalen, leeren Pool-Ordner unter `DATEN/pool`, in dem er die Einstellung „gemeinsam“ selbst setzt). Abgleich alle 60 s (`SharedBacklog.sync`). Belegung = Commit auf dem Backlog-Zweig; ein abgelehnter Push heißt „jemand war schneller“. Lebenszeichen werden **nicht** auf den Zweig geschrieben (der Verlauf wüchse); `rb`/App zeigen den Zustand dann nur aus den Markern, `rb dienst` sagt: „Dienste ohne Pool erscheinen hier nicht – ihren Zustand zeigt das Vorhaben.“ KI-Rollen kommen dann nur aus `dienst.json`.
- **Tests:** zwei Dienste gegen dasselbe Bare-Repo, eine Freigabe ohne Namenskonflikt → genau einer baut; ohne Netz → kein Lauf, kein Fehler-Marker.
- **Abhängigkeiten:** Stapel B, RF-57, RF-58.

### RF-67 · Probeläufe mit echten KI-CLIs im Container (gesperrt bis zur Freigabe)
- **Priorität:** P1 · **Bereich:** Abnahme (Hauptsitzung mit dem Eigentümer)
- **Warum:** Alle Bau-Aufrufe sind nur aus `--help` und Doku belegt; genau hier lag bisher jede Annahme über diese CLIs daneben (RB-116, RB-118).
- **Soll:** Im Container, je KI ein Bau und eine Prüfung in einem Wegwerf-Repo (ein Vorhaben „Füge eine Datei HALLO.txt hinzu“): Läuft der Aufruf ohne Rückfrage? Stimmt `ORDNER`? `agy`: fester Ordner freigegeben, Anmeldung überlebt einen Neustart des Containers ja/nein, Verhalten bei abgelehnter Aktion; `codex`: Sandbox im unprivilegierten Container ja/nein, Tests mit Schreibzugriff; `claude`: Verhalten bei abgelaufener Anmeldung, Hooks aus dem Repo. Ergebnisse in `docs/dienst.md` (Tabelle „belegt mit Fassung …“); je belegter KI `AIRunner.isBuildVerified` auf `true` (mit Fassung im Kommentar) und Aufruf-Tabelle/Tests angepasst, wo die Wirklichkeit abweicht. Unbelegte bleiben gesperrt.
- **Abnahme:** Tabelle gefüllt; kein Rest des Probelaufs im Container. **Ohne diese Karte wird der Dienst nicht veröffentlicht.**
- **Abhängigkeiten:** RF-58, RF-65.

---

## Ergebnisse des Windows-Spikes

Wird von RF-35 gefüllt (Tabelle: Frage · Ergebnis · betroffene Karte).

## Quellen

Abgerufen am 16.12.2026. Wo eine Quelle nur als Suchtreffer oder aus dem Gedächtnis vorlag, ist das vermerkt – beim Umsetzen nachlesen.

**Sync-Platzhalter**
- kDrive-Client, Lite-Sync-Erweiterung (Dateien `extensions/MacOSX/kDriveLiteSync/Extension/fileAttributes.h`, `main.m`, `xpcService.m`): https://github.com/Infomaniak/desktop-kDrive
- Infomaniak, Lite Sync verwalten (macOS, deutsch): https://www.infomaniak.com/de/support/faq/2608/lite-sync-option-verwalten-kdrive-macos · Windows: https://www.infomaniak.com/en/support/faq/2562/manage-the-lite-sync-option-kdrive-v3x-windows
- Datenlose Dateien: https://eclecticlight.co/2023/10/29/last-week-on-my-mac-dataless-files-arrive/ · https://developer.apple.com/documentation/technotes/tn3150-getting-ready-for-data-less-files (Inhalt war beim Abruf nicht lesbar) · https://developer.apple.com/forums/thread/808635 · lokal: macOS-SDK `sys/stat.h` (`SF_DATALESS`)
- Nextcloud, virtuelle Dateien unter Linux: https://help.nextcloud.com/t/linux-desktop-client-doesnt-support-virtual-files/244807
- Windows-Dateiattribute (aus dem Gedächtnis zitiert): https://learn.microsoft.com/en-us/windows/win32/fileio/file-attribute-constants

**Claude Design**
- https://code.claude.com/docs/en/commands · https://code.claude.com/docs/en/artifacts · https://code.claude.com/docs/en/cli-reference · https://code.claude.com/docs/en/headless · https://code.claude.com/docs/en/whats-new/2026-w34

**Team-Backlog / TFS, Azure DevOps**
- https://learn.microsoft.com/en-us/azure/devops/repos/git/branch-policies?view=azure-devops
- https://learn.microsoft.com/en-us/azure/devops/repos/git/repository-settings?view=azure-devops
- https://learn.microsoft.com/en-us/azure/devops/pipelines/repos/azure-repos-git?view=azure-devops
- https://learn.microsoft.com/en-us/previous-versions/azure/devops/all/git/limited-refs
- https://learn.microsoft.com/en-us/answers/questions/2262768/(ado)-(repo)-support-for-git-push-atomic
- https://learn.microsoft.com/en-us/rest/api/azure/devops/git/refs/update-refs
- https://docs.github.com/en/actions/how-tos/manage-workflow-runs/skip-workflow-runs

**Windows**
- Swift unter Windows: https://swift.org/install/windows/ · statisches Linken: https://forums.swift.org/t/towards-static-stdlib-support-on-windows/77728 · https://forums.swift.org/t/upcoming-changes-to-windows-swift-sdks/81313
- Foundation (`Process.swift`, `FileManager.swift`, im Quelltext gelesen): https://github.com/swiftlang/swift-corelibs-foundation
- `CreateProcessW`: https://learn.microsoft.com/en-us/windows/win32/api/processthreadsapi/nf-processthreadsapi-createprocessw · `SetConsoleCtrlHandler` (aus dem Gedächtnis zitiert): https://learn.microsoft.com/en-us/windows/console/setconsolectrlhandler · `SetConsoleMode`: https://learn.microsoft.com/en-us/windows/console/setconsolemode · VT-Folgen: https://learn.microsoft.com/en-us/windows/console/console-virtual-terminal-sequences
- „BatBadBut“: https://www.securityweek.com/batbadbut-command-injection-vulnerability-affects-multiple-programming-languages/
- CI: https://github.com/compnerd/gha-setup-swift · https://github.com/swiftlang/github-workflows
- KI-CLIs unter Windows: https://code.claude.com/docs/en/setup · https://antigravity.google/docs/cli/install · https://docs.github.com/en/copilot/how-tos/copilot-cli/set-up-copilot-cli/install-copilot-cli
- winget und ZIP: https://learn.microsoft.com/en-us/windows/package-manager/package/manifest

**Relaybox-Dienst**
- Anthropic: https://code.claude.com/docs/en/authentication · https://code.claude.com/docs/en/legal-and-compliance · https://code.claude.com/docs/en/headless
- OpenAI: https://learn.chatgpt.com/docs/auth · https://learn.chatgpt.com/docs/non-interactive-mode.md · https://learn.chatgpt.com/docs/auth/ci-cd-auth
- Google: https://antigravity.google/docs/cli/headless.md · https://antigravity.google/docs/cli/installation
- GitHub CLI: https://cli.github.com/manual/gh_auth_login
- Tailscale Serve (nur Suchtreffer-Zusammenfassung): https://tailscale.com/docs/features/tailscale-serve
- HTTP-Bibliotheken (Manifeste gelesen): https://github.com/swhitty/FlyingFox · https://github.com/hummingbird-project/hummingbird · https://github.com/vapor/vapor
- Lokal: `claude --help`, `claude auth --help`, `codex exec --help`, `codex login --help`, `agy --help`, `agy login --help`, `gh pr create --help`
