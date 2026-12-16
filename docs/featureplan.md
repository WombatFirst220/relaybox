# Relaybox – Featureplan (Team-Backlog, Windows, Relaybox-Dienst, Claude Design, Sync-Platzhalter)

**Stand:** Commit `ac04b2c` (Branch `plan/features-2` = `main` + „Archiv: Stand holen räumt Ordner archivierter Projekte auch auf den anderen Rechnern in den Papierkorb“) · erstellt am 16.12.2026 · Gegenprüfung eingearbeitet am 16.12.2026 · Relaybox 1.0.1

## Zusammenfassung

Fünf Wünsche wurden aus vier Blickwinkeln analysiert (Code gelesen, Hersteller-Doku und Quelltexte recherchiert, nichts am Repo geändert, keine KI-CLI mit Auftrag gestartet) und hier zu 79 Umsetzungskarten in vier Stapeln aufbereitet. Eine unabhängige Gegenprüfung (40 Punkte) ist eingearbeitet; was nicht übernommen wurde, steht am Ende unter „Verworfen“:

- **Sync-Platzhalter (Stapel A):** kDrive „Lite Sync“ hält beim **Öffnen** eines Platzhalters den ganzen Prozess an (`SIGSTOP`, ohne Zeitgrenze) – deshalb blieb `rb` stumm stehen, und der Hinweis-Timer aus RB-121 stand mit. Abhilfe ist „erst ansehen, dann öffnen – und nach dem Öffnen noch einmal ansehen“: Der Status steht in einem Datei-Attribut, das sich lesen lässt, ohne die Datei zu öffnen. iCloud und andere Dienste blockieren nur den lesenden Thread; dort hilft eine Zeitgrenze. Unter Linux verschwinden Nextcloud-Platzhalter (`….json.nextcloud`) heute still, eine Platzhalter-`projects.conf` gilt als leere Projektliste.
- **Claude Design (Stapel A):** `/design` ist ein mitgelieferter Befehl von Claude Code (ab 2.1.265), kein eigenes Programm; der Entwurf erscheint als Seite bei claude.ai, nicht als Datei im Projekt. Die Design-Rolle bekommt einen eigenen Typ mit drei Fällen (codex, agy, claude-design) – Claude Code selbst bleibt schon vom Typ her gesperrt. Weil Claude Code ohne claude.ai-Anmeldung still eine gewöhnliche HTML-Datei schreibt statt zu entwerfen, prüft `rb` die Anmeldeart vor dem Start.
- **Team-Backlog (Stapel B):** Alle rund 70 Aufrufstellen gehen über `TaskPool` mit `project:`. Eine Weiche dort (Pool-Ordner oder kleine eigene Kopie des Zweigs `relaybox/backlog`) erreicht `rb`, Cockpit und App ohne Umbau der Aufrufer. Zusammengeführt wird je Vorhaben mit der vorhandenen Logik `TaskPool.mergeAll`, hochgeladen nie mit `--force`.
- **Windows (Stapel C):** Hart POSIX sind sechs Dateien; Tasten-Decoder, Pool und Git-Logik bleiben. Nötig sind eine kleine Plattform-Schicht, Pfadregeln für zwei Welten und ein zweiter Terminal-Treiber. Auf Windows wurde nichts ausgeführt – der Stapel beginnt nach drei Karten für alle Systeme mit einem Spike in der CI.
- **Relaybox-Dienst (Stapel D):** eigenes Programm `rb-dienst` im selben Paket, ohne fremde Pakete (auch der kleine Web-Server). Der Zustand reist als Verlaufs-Marker `[dienst:…]` im Vorhaben. `rb` und die App starten nie einen Bau.

Die Analyse-Notizen lagen in einem flüchtigen Ordner; alles Wesentliche (Datenformate, Texte, Quellen) steht deshalb in diesem Plan.

## Hinweise für die Umsetzung

- **Kartennummern:** Vier große Karten sind in Teile mit Buchstaben geteilt (RF-4a/b, RF-23a–c, RF-36a–d, RF-58a–c); jeder Teil ist eine eigene Karte mit eigenem Commit. Steht irgendwo „RF-4“, „RF-23“, „RF-36“ oder „RF-58“ ohne Buchstaben, sind alle Teile gemeint. Die Veröffentlichungs-Karten RF-68 – RF-71 stehen jeweils als letzte Karte ihres Stapels (die Nummern der übrigen Karten blieben so stabil).
- Stapel für Stapel, Karten in der angegebenen Reihenfolge, **je Karte ein Commit** (`RF-<Nr>: …`). Keine parallelen Agenten auf denselben Dateien. Jeder Stapel ist für sich auslieferbar; innerhalb von Stapel C sind RF-32 – RF-34 (alle Systeme) auch ohne den Rest auslieferbar.
- Nach jeder Karte: `swift test` (macOS) und `docker run --rm -v "$PWD":/src:ro -w /src swift:6.0-jammy swift test --scratch-path /tmp/b` (Linux); bei Änderungen an `App/Mac`: `cd App && xcodegen generate && xcodebuild -project Relaybox.xcodeproj -scheme Relaybox build`.
- **Windows:** Lokal (macOS/Linux) prüfbar ist alles, was als reine Funktion mit `style: .windows` bzw. eingespritzten Abfragen geschrieben ist (`PathRules`, `findBinary`, Startentscheidung, `WindowsConsoleInput`, `sameFolder`, Farberkennung). **Nur in der CI** (Job `test-windows`) prüfbar: Bauen, `swift test`, `Shell` mit Job-Objekt, Papierkorb, Paket-Rauchtest. **Nur von Hand** am echten Windows: Cockpit, KI-Start, Zwischenablage, Platzhalter (RF-47). Ein Windows-Lauf dauert geschätzt 15–25 Minuten – vor jedem Push die reinen Tests lokal grün haben. Die Swift-Fassung des Windows-Jobs ist fest **6.2** (wie `swift:6.2-noble` in der Linux-Matrix), nie „die neueste“.
- **Nie am echten Pool und nie an der echten Konfiguration prüfen:** `RELAYBOX_POOL`, `RELAYBOX_PROJECTS`, `RELAYBOX_CONFIG` und (ab RF-14) `RELAYBOX_STATE` auf Temp-Ordner mit erfundenen Projekten; für den Dienst zusätzlich `RELAYBOX_DIENST_CONFIG`. Cockpit im Pseudo-Terminal (Python `pty`); Mac-App nur über `scripts/fensterbild.sh`.
- **Nie in einem echten Sync-Ordner prüfen.** Platzhalter werden über `RELAYBOX_DEBUG_NUR_ONLINE` und `RELAYBOX_DEBUG_LESEPAUSE` nachgestellt (RF-1, RF-3). Die Wirklichkeitsprobe in einem Wegwerf-Ordner eines kDrive-/iCloud-Ordners macht nur die Hauptsitzung mit ausdrücklicher Freigabe.
- **KI-CLIs nur als Attrappen:** kleines Skript namens `claude`/`codex`/`agy`/`gh` vorn im `PATH`, das Argumente protokolliert und eine vorgegebene Ausgabe/Exit-Code liefert (`scripts/pruef-attrappen/`). Achtung: `AIRunner.findBinary` sucht zusätzlich in festen Ordnern. **Keine echten KI-CLI-Läufe mit Auftrag** – nur `--help`/`--version`. Die drei Probelauf-Karten (RF-13, RF-31, RF-67) sind gesperrt, bis der Eigentümer sie freigibt, und laufen dann nur in einem Wegwerf-Repo.
- Git-Tests nur gegen lokale Bare-Repos in Temp-Ordnern (`GIT_CONFIG_*`-insteadOf wie in `ProjectArchiveTests`), nie echte Netzwerk-Klone; `GIT_CONFIG_GLOBAL` auf eine Testdatei.
- Zeilennummern beziehen sich auf den Stand oben; maßgeblich ist der genannte Funktions-/Textanker.
- Alles frei von persönlichen Werten: Beispiele heißen `wetterstation`, `bauserver`, `buero-mac`, „Anna“/„Ben“, `example.ts.net`, `<VPN-Adresse>`.
- Version (`Version.swift` und `App/project.yml`) erst in der Veröffentlichungs-Karte des Stapels ändern (RF-68 – RF-71). **Push, Pull Request und Release nur mit Freigabe des Eigentümers.**
- **Webseite:** Sie liegt nicht in diesem Repo. Nach jedem veröffentlichten Stapel zieht die Hauptsitzung dort nach: Plattformen (Windows), Design-Regel („nie Claude“ → „nie Claude Code selbst“), „baut nie von selbst“ (Ausnahme `rb-dienst`). Die Veröffentlichungs-Karten nennen die betroffenen Sätze.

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

3. **Erst ansehen, dann öffnen, nach dem Öffnen am Deskriptor noch einmal ansehen; die Zeitgrenze ist nur das zweite Netz.** Grund: Bei kDrive steht der ganze Prozess, jeder Wächter im selben Prozess steht mit. Und: Eine mit `O_NONBLOCK` geöffnete Platzhalter-Datei liefert ihren leeren Platzhalter-Inhalt – der darf nie als echter Inhalt gelesen werden (RF-2). Damit ist Entscheidung 7 des Verbesserungsplans („iCloud-Platzhalter werden nicht eigens erkannt“) **abgelöst**.
4. **Zeitgrenze 5 Sekunden je Pool-Datei (Anhänge 60 Sekunden), ein dauerhafter Lese-Thread mit Auftragsschlange** (nicht ein Thread je Datei). Nach der ersten überschrittenen Grenze öffnet der Lauf keine Pool-Datei mehr und meldet den Rest sofort. Grund: sonst wartet `rb` n × 5 s; ein Thread je Datei kostet bei großen Pools messbar.
5. **`IOPOL_MATERIALIZE_DATALESS_FILES_OFF` wird nicht benutzt.** Grund: Wirkung und Fehlernummer sind unbelegt; Erkennung über `SF_DATALESS` plus Zeitgrenze reichen.
6. **Nur-online-Vorhaben werden nicht angezeigt, aber gezählt und gemeldet;** Schreiben auf ein solches Vorhaben wird abgelehnt. Grund: Anzeigen hieße öffnen.
7. **`rb pool laden` kommt als P3-Karte, ein Knopf „Jetzt laden“ in der App nicht.** Grund: „immer lokal“ ist die Dauerlösung; die App soll nichts im Hintergrund laden.
8. **Finder-Wortlaut für iCloud:** „Laden und behalten“ (belegt in den deutschen Finder-Texten von macOS 27.3: „Laden und behalten“ = Keep Downloaded, „Jetzt laden“ = Download Now, „Geladenes entfernen“ = Remove Download). Der Text steht an genau einer Stelle (`PoolPresenceNotice`); die Hauptsitzung sieht ihn bei der Abnahme zusätzlich auf macOS 15 nach. Für OneDrive, Dropbox und Google Drive (alle unter `~/Library/CloudStorage/`) nennt die Meldung den Dienst beim Namen; deren Menü-Wortlaut sieht die Hauptsitzung ebenfalls nach.

**Claude Design**

9. **Eigener Typ `DesignDrive`** statt eines fünften `DriveKind`. Grund: `DriveKind.allCases` speist Bau-, Plan- und Prüf-Listen; ein vergessener Filter machte Claude Design zur Bau- oder Prüf-KI.
10. **`rb bild` läuft auch mit Claude Design** – mit dem Hinweis, dass keine Bilddatei im Projekt landet. Grund: Der Eigentümer hat Claude Design für Design-Aufgaben erlaubt; ein stilles Ausweichen auf eine andere KI wäre überraschend.
11. **Jede Design-Sitzung an einem Vorhaben zählt für die Kreuz-Prüfung** (`[entwickelt-mit:<cli>] Design-Sitzung gestartet`, für Claude Design `claude`). Grund: In derselben Sitzung kann die KI den Entwurf umsetzen. Folge, bewusst hingenommen: Haben drei Hersteller an einem Vorhaben gearbeitet, bleibt kein Prüfer (bestehende Regel).
12. **Aufruf `claude "/design <Auftrag>"`**, gebildet an einer Stelle (`DesignDrive.firstPrompt`). Für den interaktiven Erstauftrag ist das nicht wörtlich belegt → Probelauf RF-13 mit Freigabe. Ausweichweg, falls der Erstauftrag nicht als Befehl ankommt: `claude` **ohne** Auftrag starten und dem Nutzer sagen, was er tippt – nie eine Umschreibung in freiem Text (das wäre ein Design-Auftrag an gewöhnliches Claude Code).
13. **Geprüft werden Version (≥ 2.1.265) und Anmeldeart** (`claude auth status --json`: nur eine claude.ai-Anmeldung, kein API-Schlüssel) – ohne claude.ai-Anmeldung startet nichts. Grund: Sind Artefakte nicht verfügbar, schreibt Claude Code laut Doku „eine lokale HTML-Datei oder sagt, dass es nicht veröffentlichen kann“ – das wäre genau die gesperrte gewöhnliche Claude-Code-Sitzung. Plan und Organisations-Schalter (Design-Vorlage aus, CMEK/HIPAA/Zero Data Retention) kann `rb` nicht sehen; dafür trägt der Auftrag den Satz „Wenn /design hier nicht verfügbar ist, entwirf nichts selbst, sondern sag, was fehlt.“
14. **Claude Design gibt es nie im Dienst** (läuft nicht ohne Dialog).

**Team-Backlog**

15. **Ablage: eigene kleine Kopie nur des Backlog-Zweigs** (`<Zustandsordner>/backlogs/<Projekt>/`, `git clone --single-branch`; der Ordner `backlogs` hat die Rechte 0700, weil die übernommene git-Konfiguration ein Token enthalten kann). Neben jeder Kopie merkt sich Relaybox die Adresse des Repos (`<Projekt>.herkunft`); passt sie nicht zur Adresse des Projekts (gleichnamiges Projekt in einem anderen Pool), wird nie gelesen oder geschrieben. Verworfen: weitere Arbeitskopie im Projekt (sichtbar in `git branch`, stört die Archiv-Prüfungen) und Plumbing im Projekt-Repo (ein Fehler träfe das Repo des Nutzers; `merge-tree --write-tree` fehlt in git 2.34). Grund: Der Projektordner bleibt völlig unberührt, und es geht auch ohne geklontes Projekt.
16. **Zweig `relaybox/backlog`, ohne gemeinsame Geschichte mit dem Code**; anderer Name nur als Ausweg (`--zweig`). Lokaler Zustand liegt **nie** unter `refs/relaybox/` (das `fetch --prune` in `GitSync.sync` löscht dort Refs, die es nur lokal gibt – nachgestellt).
17. **Einstellung im Pool** unter `organize.json › backlogs` (ältere Fassungen erhalten unbekannte Schlüssel). Kolleginnen mit eigenem Pool erfahren es aus `refs/remotes/origin/relaybox/backlog` im Projektordner – ohne Netz.
18. **`TaskPool` ruft nie git auf.** Übertragen wird an festen Momenten (nach ändernden `rb`-Befehlen, bei „Stand holen“/„Stand sichern“, in der App 2 s nach der letzten Änderung). **Reine Lese-Befehle gehen nie ins Netz**; ist der letzte Abgleich älter als eine Stunde, sagt eine Zeile das. Grund: `rb ideen` darf ohne VPN nicht warten. Das ist Abgleich, kein Bauen – „kein Hintergrund-Bauen“ bleibt unberührt.
19. **Zusammenführen je Vorhaben mit `TaskPool.mergeAll`, nie git-Textmerge, nie `--force`,** höchstens 3 Runden, Netz-Zeitgrenze 20 s (fest). Die ungesicherte Backlog-Kopie ist die Warteschlange für „ohne VPN“. Der Zweig der Kopie wird erst umgesetzt, wenn der zusammengeführte Commit fertig ist – ein Absturz mittendrin verliert nichts.
20. **Nummern:** Was auf dem Server liegt, bleibt. Nur lokal neue, noch nicht übertragene Vorhaben werden umnummeriert (Kennzeichen „wartet“). `renumberDuplicates` („das ältere behält“) gilt nur noch für private Projekte. Grund: Uhren verschiedener Personen; übertragene Nummern stehen schon in Commit-Texten.
21. **Person** aus `git config user.name` (kein Eingabefeld, keine E-Mail in den JSON-Dateien). Die Kreuz-Prüfung gilt damit über Personen hinweg. Name und Rechnername stehen an den Notizen und sind für alle sichtbar, die das Repo lesen – die Rückfrage beim Umstellen sagt das ausdrücklich.
22. **Features** bekommen ein optionales Feld `updated`; die neuere Fassung gewinnt, ohne Datum die des Servers.
23. **`rb vorschlagen` im gemeinsamen Backlog fragt vor dem Übertragen** („… ins gemeinsame Backlog übertragen? [J/n]“, Dateiende = nein); bei Nein wandern sie in den privaten Eingang, statt gelöscht zu werden. Grund: KI-Ideen landen sonst ungefragt bei allen – und bezahlte KI-Ausgabe wirft man nicht weg.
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
38. **Zustand als Verlaufs-Marker `[dienst:…]`, keine neuen Felder am Vorhaben.** Grund: Ältere Fassungen werfen unbekannte Felder beim Speichern weg; Notizen überleben Speichern und Zusammenführen. Damit das im Team nicht jede künftige Erweiterung blockiert, schreibt Relaybox Vorhaben und Features **in gemeinsamen Projekten** ab diesem Plan als Überlagerung des rohen JSON (unbekannte Schlüssel bleiben stehen, RF-17).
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
49. **Grenzen für Kosten und Menge:** höchstens `LAEUFE_PRO_TAG` Läufe je Tag (Vorgabe 10), optional `KOSTEN_MAX_USD` je Lauf (nur `claude`, `--max-budget-usd`). Grund: Ein Dienst, der freigegebene Vorhaben von selbst baut, braucht eine Obergrenze, die nicht von der Aufmerksamkeit eines Menschen abhängt.
50. **Die Bau-KI des Dienstes lädt keine Einstellungen aus dem Projekt-Repo** (`claude --setting-sources user --strict-mcp-config`). Grund: Hooks und MCP-Server aus dem Repo liefen sonst ohne Rückfrage auf dem Server. Ob das im echten Lauf hält, klärt RF-67.
51. **Der KI-Prozess läuft als Benutzer des Dienstes** und kann dessen Dateien lesen (Zugangscode, `dienst.conf`, Anmeldungen, `gh`-Token); „pushe nicht“ ist nur ein Satz im Auftrag. Das wird nicht versteckt, sondern gesagt (Plan, `docs/dienst.md`) und mit Maßnahmen außerhalb des Dienstes gemildert: eigener Container ohne weitere Geheimnisse, Token nur für die erlaubten Repos, Standardzweig auf dem Server geschützt.
52. **Eigene git-Identität des Dienstes** (`GIT_NAME`/`GIT_EMAIL` in `dienst.conf`, noreply-Adresse empfohlen). Grund: Ein frischer Container hat keine – der erste Commit schlüge fehl.

## Fragen an den Eigentümer (Vorgabe gilt bis zur Antwort)

Diese Punkte hat der Planer entschieden, obwohl sie eigentlich der Eigentümer entscheidet. Die Umsetzung richtet sich nach der Vorgabe; eine andere Antwort ändert nur die genannte Karte.

| Nr. | Frage | Vorgabe (Planer-Entscheidung) | betrifft |
|---|---|---|---|
| F-1 | Darf der Dienst vom **noch nicht übernommenen** Zweig ausliefern? | Ja – nach bestandener Prüfung, gedacht für Test-/Vorschau-Umgebungen, Standard aus (41) | RF-60 |
| F-2 | Soll der Dienst je selbst übernehmen dürfen? | Nein, nie – „Fertig“ setzt ein Mensch (42) | RF-58c |
| F-3 | Die Eigentümer-Entscheidung nennt den Dienst „einen weiteren Rechner am Pool“. Soll es zusätzlich den Betrieb **ohne Pool** geben (nur gemeinsames Backlog im Repo)? | Ja, als eigene P2-Karte; entfällt ohne Schaden für den Rest (46) | RF-66 |
| F-4 | Wie deutlich soll die Anleitung zu Abo-Anmeldung und API-Schlüssel werden? | Empfehlung der Hersteller wiedergeben, mit Links, ohne eigene Auslegung (47) | RF-65 |
| F-5 | Windows: Mindestsystem (Windows 11 und 10 22H2, nur x64), Konfiguration unter `%LOCALAPPDATA%\Relaybox`, Projekte-Ordner `%USERPROFILE%\Developer`, `rb.exe` ohne Signatur? | wie genannt (29 – 31) | RF-36b, RF-44, RF-45 |
| F-6 | Feste Grenzen im gemeinsamen Backlog: Anhänge höchstens 2 MB, Netz-Zeitgrenze 20 s? | wie genannt, nicht einstellbar (19, 25) | RF-19, RF-28 |
| F-7 | Reine Lese-Befehle (`rb ideen`, `rb status`) gehen nie ins Netz und zeigen bei gemeinsamen Backlogs den Stand des letzten Abgleichs? | Ja; älter als eine Stunde → Hinweiszeile (18) | RF-23b, RF-23c |
| F-8 | Grenze für den Dienst: höchstens 10 Läufe je Tag? | Ja, einstellbar über `LAEUFE_PRO_TAG` (49) | RF-57 |

## Offene Risiken

- **Nichts hiervon ist im echten Lauf belegt:** kDrive-Verhalten (aus dem Quelltext des Clients gelesen), `claude "/design …"` als Erstauftrag, alle Windows-Annahmen, die Bau-Aufrufe der KI-CLIs ohne Rückfragen (nur `--help` und Hersteller-Doku: claude 2.1.349, codex 0.178.0, agy 1.5.32), eigene Refs auf TFS. Dafür gibt es die gesperrten Probelauf-Karten RF-13, RF-31, RF-67 und die Abnahme RF-47.
- **kDrive-Interna** (Attributnamen für Status und „immer lokal“, Werte, Ausnahme für `O_NONBLOCK`) sind keine zugesicherte Schnittstelle. Fällt die Erkennung aus, bleibt das alte Verhalten – darum zusätzlich der README-Absatz.
- **Gemeinsames Backlog:** Einstellungen zur Anmeldung, die nur in `.git/config` des Projekts stehen, müssen in die Backlog-Kopie übernommen werden (RF-18), sonst scheitert genau das Firmen-Szenario. Regeln auf dem Server („nur per Pull-Request“, TF402455) blockieren den Zweig – das kann nur die Repo-Verwaltung lösen. Ältere Relaybox-Fassungen auf einem zweiten eigenen Rechner schreiben weiter in den Pool (nur gemildert). Bei einem öffentlichen Repo ist das Backlog öffentlich – samt Namen der Personen (aus git) und ihrer Rechner an den Notizen. Teams aktualisieren nie gleichzeitig: Eine ältere Fassung ab diesem Plan erhält unbekannte Felder (Überlagerung), eine Fassung 1.0.1 kennt das gemeinsame Backlog gar nicht. „Limited Refs“ auf alten TFS-Servern kann den Zweig vor Kolleginnen verbergen.
- **Windows:** Befehlseinschleusung über `.cmd`; Papierkorb, der endgültig löscht; Sync-Client oder Virenscanner sperrt Dateien beim Ersetzen; unsignierte `rb.exe` (SmartScreen); kein Windows-Rechner beim Bauen.
- **Dienst:** Wer ein Vorhaben schreiben darf, führt Code auf dem Server aus (beim Team-Backlog alle mit Schreibrecht aufs Repo); die Anmeldungen der KI-CLIs liegen im selben Container. Der KI-Prozess läuft als Benutzer des Dienstes und kann Zugangscode, `dienst.conf`, die Anmeldungen der CLIs und das `gh`-Token lesen – eine bereinigte Umgebung hilft nicht gegen Dateizugriff, und „pushe nicht“ ist nur ein Satz im Auftrag (das Token kann auch auf den Standardzweig hochladen, wenn der Server ihn nicht schützt). Hooks und MCP-Server aus dem Projekt-Repo liefen bei `claude -p` ohne Rückfrage; die Schalter dagegen (`--setting-sources user --strict-mcp-config`) sind nur aus `--help` belegt (RF-67). **Verzögerung des Pool-Abgleichs:** Eine Freigabe oder der Start eines Menschen kann später ankommen als `SETZZEIT_SEK` (Syncthing, kDrive) – ein doppelter Bau durch Mensch und Dienst bleibt möglich; er kostet Geld, zerstört aber nichts (eigener Zweig, kein Übernehmen). Hinter Docker-NAT sieht der Dienst als Absender die Adresse der Brücke, hinter `tailscale serve` immer 127.0.0.1 – die Netz-Liste schützt dort nicht, es bleiben VPN und Zugangscode. `agy` endet bei abgelehnten Aktionen mit Exit 0; `claude` meldet eine fehlende Anmeldung teils auf stdout – Erfolg nie am Exit-Code allein festmachen. Schalter der CLIs ändern sich (`codex --full-auto` entfiel). Eine claude.ai-Anmeldung läuft ab und verlängert sich nicht durch Benutzung. Anbieter-Bedingungen: mehrere Personen über die Abo-Anmeldung einer Person sind nicht gedeckt.
- **Claude Design** ist jung (Vorschau seit Woche 34/2026, seither umgebaut): Name und Voraussetzungen können sich ändern. Ist die Design-Vorlage in der Organisation abgeschaltet (Team/Enterprise) oder gilt eine der Ausschluss-Bedingungen, kann `rb` das nicht vorab erkennen – es bleibt der Satz im Auftrag (Entscheidung 13). Die Felder von `claude auth status --json` (`authMethod`, `apiProvider`) sind nicht dokumentiert.

## Stapel-Übersicht

| Stapel | Karten | P1 | P2 | P3 | Summe |
|---|---|---:|---:|---:|---:|
| A – Sync-Platzhalter & Claude Design | RF-1 – RF-13 (RF-4a/b), RF-68 | 5 | 8 | 2 | 15 |
| B – Team-Backlog im Projekt-Repo | RF-14 – RF-31 (RF-23a–c), RF-69 | 8 | 11 | 2 | 21 |
| C – Windows (`rb` + Cockpit) | RF-32 – RF-47 (RF-36a–d), RF-70 | 14 | 5 | 1 | 20 |
| D – Relaybox-Dienst | RF-48 – RF-67 (RF-58a–c), RF-71 | 16 | 7 | 0 | 23 |
| **Gesamt** | RF-1 – RF-71 | 43 | 31 | 5 | 79 |

Prioritäten gelten innerhalb des Features (P1 = ohne diese Karte ist das Feature nicht benutzbar oder unsicher). Gesperrte Karten (Probeläufe mit Freigabe): RF-13, RF-31, RF-47, RF-67. Die Veröffentlichungs-Karten RF-68 – RF-71 brauchen ebenfalls die Freigabe des Eigentümers (Push, Tag, Release).

---

## Stapel A – Sync-Platzhalter & Claude Design

### RF-1 · Kern: Pool-Dateien erst ansehen (`PoolFile.presence`)
- **Priorität:** P1 · **Bereich:** Kern
- **Ziel:** Relaybox erkennt, ob eine Pool-Datei nur online liegt, **ohne sie zu öffnen**.
- **Ist-Zustand:** Jede Pool-Datei wird direkt mit `Data(contentsOf:)`/`String(contentsOf:)` geöffnet (`TaskPool.readText` :133, `loadOrganization` :276, `scanItems` :368 …). kDrive „Lite Sync“ hält dabei den ganzen Prozess an: Die Erweiterung des Clients fängt das Öffnen ab und schickt `SIGSTOP`, bis die kDrive-App „geladen“ meldet – ohne Zeitgrenze (gelesen im Quelltext des Clients, `extensions/MacOSX/kDriveLiteSync/Extension/main.m`, `xpcService.m`). Status-Attribut `com.infomaniak.drive.desktopclient.litesync.status`: `F` lokal, `O` nur online, `H<n>` lädt gerade (`fileAttributes.h`). Daneben steht am Ordner das Attribut `com.infomaniak.drive.desktopclient.litesync.pinstate`: `P` immer lokal, `U` nicht festgelegt, `E` ausgenommen. iCloud und andere File-Provider-Ordner (OneDrive, Dropbox, Google Drive liegen unter `~/Library/CloudStorage/<Dienst>-…`): `st_flags & SF_DATALESS` aus `lstat` – gilt für Dateien **und Ordner**. Nextcloud unter Linux: Platzhalter mit Endung `.nextcloud` (ownCloud `.owncloud`).
- **Soll:** Neue Datei `Sources/RelayboxCore/PoolFile.swift`:
  ```swift
  public enum OnDemandService: String, Sendable, Equatable { case kDrive, iCloud, oneDrive, dropbox, googleDrive, fileProvider, nextcloudSuffix, windowsCloud }
  public enum FilePresence: Equatable, Sendable { case local, onlineOnly(OnDemandService), loading(OnDemandService) }
  public enum PoolFile {
      public static func presence(of url: URL) -> FilePresence
      static func kDrivePresence(status: String?) -> FilePresence?   // "O" → onlineOnly, "H…" → loading, "F"/""/nil → nil
      static func cloudStorageService(path: String, home: String) -> OnDemandService?   // ~/Library/CloudStorage/OneDrive-… → .oneDrive, Dropbox… → .dropbox, GoogleDrive-… → .googleDrive, sonst .fileProvider; außerhalb nil
      public static func kDriveKeptLocal(folder: URL) -> Bool?       // pinstate "P" → true, "U"/"E" → false, kein Attribut → nil
      nonisolated(unsafe) static var presenceOverride: (@Sendable (URL) -> FilePresence?)?   // nur Tests
  }
  ```
  Reihenfolge in `presence`: (0) Override bzw. `RELAYBOX_DEBUG_NUR_ONLINE=<Teil des Dateinamens>` → `.onlineOnly(.kDrive)`; (1) macOS: `getxattr(path, "com.infomaniak.drive.desktopclient.litesync.status", …, XATTR_NOFOLLOW)`; (2) macOS: `lstat`, `SF_DATALESS` (`0x40000000`) → `.iCloud`, wenn der Pfad unter `~/Library/Mobile Documents/` liegt, sonst das Ergebnis von `cloudStorageService` (unter `~/Library/CloudStorage/`), sonst `.fileProvider`; (3) alle Systeme: Name endet auf `.nextcloud`/`.owncloud` → `.nextcloudSuffix`; (4) `.local`. Plattformteile hinter `#if canImport(Darwin)`. `TaskPool.PoolError` bekommt `case notLocal(String, OnDemandService)` und `case timedOut(String)` (Texte in RF-4). Noch kein Aufrufer wird umgestellt.
- **Dateien:** `Sources/RelayboxCore/PoolFile.swift` (neu), `TaskPool.swift` (`PoolError`), `AGENTS.md` (`RELAYBOX_DEBUG_NUR_ONLINE` bei den Debug-Variablen).
- **Tests:** `Tests/RelayboxCoreTests/PoolFileTests.swift` (neu): `kDrivePresence` für `"O"`, `"H30"`, `"H"`, `"F"`, `""`, `nil`; macOS: Temp-Datei mit `setxattr(…, "O")` → `.onlineOnly(.kDrive)` (das Attribut außerhalb eines kDrive-Ordners zu setzen ist gefahrlos), mit `"F"` → `.local`; Endung `.nextcloud`; Override; `cloudStorageService` für `OneDrive-Privat`, `Dropbox`, `GoogleDrive-anna@example.org`, `Box-Box`, einen Pfad außerhalb; `kDriveKeptLocal` an einem Temp-Ordner mit `P`/`U`/ohne Attribut.
- **Abnahme:** `swift test` macOS + Linux grün (Linux: nur Endungs-Regel und Override).
- **Abhängigkeiten:** keine. Grundlage für RF-2 – RF-5, RF-41.

### RF-2 · Kern: alle Pool-Lesestellen über `PoolFile.read` – Platzhalter werden nie geöffnet
- **Priorität:** P1 · **Bereich:** Kern
- **Ziel:** Keine Stelle im Kern öffnet einen Platzhalter; nichts wird wegen eines Platzhalters mit leeren Daten überschrieben.
- **Ist-Zustand:** Lesestellen: `TaskPool.readText` (:133, `projects.conf` und Konfliktkopien), `loadOrganization` (:276, heute `try?` → still Standardwerte), `readOrganizationRaw` (:286), `scanItems` (:368; filtert auf `pathExtension == "json"` → `V.json.nextcloud` fehlt still), `removeConflictCopies` (:497), `loadFeatures` (:673), `PoolMigration.movedMarker`, Archiv-Einträge in `ProjectArchive`, `LegacyPoolImport`, Anhänge (`attachmentURL`). Liegt statt `projects.conf` nur `projects.conf.nextcloud` da, gilt die Projektliste als leer; das nächste Speichern legt eine neue an.
- **Soll:**
  1. `PoolFile.read(_ url: URL) throws -> Data`: `presence != .local` → `throw PoolError.notLocal(Dateiname, Dienst)` ohne zu öffnen; sonst `open(path, O_RDONLY | O_NONBLOCK | O_CLOEXEC)` (Öffnungen mit `O_NONBLOCK` übergeht die kDrive-Erweiterung – der Prozess wird nicht angehalten; ein FIFO im Pool hängt nicht). **Achtung:** Genau deshalb liefert so ein Öffnen bei einem Platzhalter dessen leeren oder mit Nullen gefüllten Inhalt, als wäre er echt. Darum **nach dem Öffnen und vor dem ersten Lesen am Deskriptor noch einmal prüfen** (`PoolFile.presence(ofDescriptor:)`: `fgetxattr` für den kDrive-Status, `fstat` für `SF_DATALESS`; einspritzbar für Tests); alles außer „lokal“ → schließen, `notLocal`, **nie parsen**. Hat sich der Zustand zwischen erster Prüfung und Öffnen geändert oder schlug die erste Attribut-Abfrage fehl, fängt das diese zweite Prüfung – sonst gälte eine leere `projects.conf` als „keine Projekte“ und das nächste Speichern überschriebe sie. Danach Leseschleife. Keine reguläre Datei → `PoolError.unreadable`. (Der Windows-Zweig von `PoolFile.read` – dort gibt es weder `O_NONBLOCK` noch `O_CLOEXEC` – kommt in RF-41.)
  2. Alle Lesestellen oben rufen `PoolFile.read`. `notLocal`/`timedOut` zählen überall als „vorhanden, aber nicht lesbar“ (die Schutzlogik aus RB-6/7/8 greift): `readProjects` wirft, `saveProjects` verweigert danach; `loadOrganization` nur online → `updateOrganization` schreibt nicht; `update(id:project:_:)` (:596) auf ein Nur-online-Vorhaben wirft `notLocal`, Datei unverändert.
  3. `ItemScan` (:360) bekommt `public var notLocal: [String]` (Dateinamen) und `public var service: OnDemandService?`; solche Dateien stehen nicht in `unreadable`. In der Verzeichnisliste zählen `*.json.nextcloud`/`*.json.owncloud` als `notLocal`.
  4. `readProjects`: existiert `projects.conf` nicht, aber `projects.conf.nextcloud`/`.owncloud` → `PoolError.notLocal("projects.conf", .nextcloudSuffix)` statt `[]`. Gleiches für `organize.json`.
  5. `PoolMigration` (Umziehen) und `LegacyPoolImport` sehen den Quellordner **vor** dem Kopieren durch; liegt etwas nur online, wird abgelehnt (Text RF-4), das Ziel bleibt leer.
  6. `TaskPool.availability() -> PoolAvailability` (`notLocalCount`, `loadingCount`, `service`, bis zu 3 Beispielnamen): nur Verzeichnislisten + `presence`, öffnet nichts; Tiefe: Pool-Wurzel, `inbox/`, `projects/*/tasks`, `projects/*/features`, `archive/`.
  7. **Datenlose Ordner:** Nicht nur die Pool-Wurzel, auch `tasks/`, `features/`, `inbox/`, `archive/` und `attachments/<id>/` können nur online liegen; das Auflisten blockiert dann. Neue Funktion `PoolFile.list(_ dir: URL) throws -> [URL]` (einzige Stelle für `contentsOfDirectory` auf Pool-Pfaden): erst `presence` des Ordners (`lstat`), nicht lokal → `PoolError.notLocal(Ordnername, Dienst)`, ohne aufzulisten; die Zeitgrenze aus RF-3 bleibt das zweite Netz. `scanItems`, `loadFeatures`, `availability` und die Anhang-Liste nutzen sie; ein nur online liegender Ordner zählt in `ItemScan.notLocal` bzw. `availability` als ein Eintrag („Ordner tasks“). Ist die Pool-Wurzel selbst datenlos → `availability` meldet „Pool nur online“.
- **Dateien:** `PoolFile.swift`, `TaskPool.swift`, `PoolMigration.swift`, `ProjectArchive.swift`, `LegacyPoolImport.swift`.
- **Tests:** `PoolFileTests`: Datei mit Attribut `O` und Modus 000 → `read` meldet `notLocal`, nicht „keine Leserechte“ (Beleg: nicht geöffnet); **Datei, deren Attribut erst nach der ersten Prüfung auf `O` gesetzt wird** (Haken zwischen Prüfung und Öffnen, bzw. eingespritzte Deskriptor-Prüfung) → `notLocal`, der Inhalt wird nicht zurückgegeben; FIFO (`mkfifo`) → kehrt zurück; `list` auf einem per Override nur online liegenden Ordner → `notLocal`, ohne `contentsOfDirectory` aufzurufen. `PoolAndSyncTests`: drei Vorhaben, eines per Override nur online → `items.count == 2`, `notLocal == ["<id>.json"]`, `unreadable.isEmpty`; `update` darauf wirft; `projects.conf` nur online → wirft, `saveProjects` verweigert; nur `projects.conf.nextcloud` → wirft; `organize.json` nur online → kein Schreiben; `availability()` zählt; Ordner `tasks/` nur online → `scanItems` liefert leer mit `notLocal == ["tasks"]`, kein Schreiben eines neuen Vorhabens mit Nummer 1 (die Nummernvergabe wirft `notLocal`); Umzug mit einer Nur-online-Datei → abgelehnt, Ziel leer.
- **Abnahme:** `grep -n 'Data(contentsOf:\|String(contentsOf:' Sources/RelayboxCore` zeigt Pool-Pfade nur noch in `PoolFile.swift` (ausgenommen: Konfigurationsdatei, Dateien im Projektordner); ebenso `grep -n 'contentsOfDirectory' Sources/RelayboxCore` für Pool-Ordner; alle bestehenden Tests unverändert grün.
- **Abhängigkeiten:** RF-1.

### RF-3 · Kern: Zeitgrenze fürs Lesen einer Pool-Datei
- **Priorität:** P2 · **Bereich:** Kern
- **Ziel:** Blockiert das Öffnen oder Auflisten (iCloud/File Provider, Netzlaufwerk, unbekannter Dienst), wartet Relaybox höchstens 5 Sekunden – einmal je Lauf.
- **Ist-Zustand:** Keine Grenze; `SlowNotice` (RB-121) sagt nur, dass gelesen wird. Bei File-Provider-Diensten blockiert der Thread im Kern (nicht der Prozess), ein zweiter Thread läuft also weiter.
- **Soll:** `PoolFile.read(_:limit: TimeInterval = 5)` und `PoolFile.list(_ dir: URL, limit:)` (aus RF-2, jetzt mit Grenze) laufen über **einen** dauerhaften Lese-Thread mit Auftragsschlange (`PoolFile.reader`); der Aufrufer wartet per Semaphor höchstens `limit`. Überschritten → `PoolError.timedOut(Dateiname)`, der Lese-Thread wird aufgegeben, der prozessweite Schalter `PoolFile.stalled` gesetzt: Jeder weitere `read`/`list` dieses Laufs wirft sofort `timedOut`, ohne zu öffnen. `PoolFile.resetStall()` setzt zurück und startet einen neuen Lese-Thread (ruft die App bei „Neu einlesen“ und das Cockpit bei `r`; höchstens 8 aufgegebene Threads je Prozess, danach bleibt `stalled`). `RELAYBOX_DEBUG_LESEPAUSE=<Sek>` wirkt jetzt auch in `PoolFile.read` (stellt das Blockieren nach). **Anhänge** (`attachmentURL`, Vorschau, Kopieren) lesen mit `PoolFile.attachmentLimit = 60` Sekunden – ein großes Bild auf einem langsamen Netzlaufwerk ist kein Hänger; eine überschrittene Anhang-Grenze setzt `stalled` **nicht**. `errorDescription` von `PoolError.timedOut` bekommt hier einen vorläufigen Satz („„<Datei>“ ließ sich nicht rechtzeitig lesen.“), den RF-4a ersetzt.
- **Dateien:** `PoolFile.swift`, `TaskPool.swift`, `App/Mac/RelayboxStore.swift` (`reloadPool`: `resetStall`), `Sources/rb/TUI.swift` (Neuladen).
- **Tests:** `read(limit: 0.2)` mit Lesepause 2 s → `timedOut` in < 1 s; der zweite Aufruf kehrt sofort zurück; nach `resetStall` wird wieder gelesen; Anhang mit Lesepause 2 s und Grenze 60 s wird gelesen, `stalled` bleibt aus. Messung im Commit-Text: `rb status` auf einem Test-Pool mit 30 000 erfundenen Vorhaben vorher/nachher (Mehrzeit unter 10 %, sonst Aufträge bündeln).
- **Abnahme:** `swift test` beide Systeme (der Test oben belegt `PoolError.timedOut`); Temp-Pool: `RELAYBOX_DEBUG_LESEPAUSE=30 rb status` endet nach rund 5 s mit Exit 1 statt nach 30 s. (Der endgültige Wortlaut der Meldung wird erst in RF-4b abgenommen – diese Karte hängt nicht von RF-4 ab.)
- **Abhängigkeiten:** RF-2.

### RF-4a · Kern: Texte für „nur online“ und „Pool antwortet nicht“ (`PoolPresenceNotice`)
- **Priorität:** P1 · **Bereich:** Kern
- **Ziel:** Ein Baustein liefert dieselben Sätze für `rb`, Cockpit und App.
- **Ist-Zustand:** `PoolLoadNotice.first` (`SlowNotice.swift:44`) nennt nur iCloud; `projectsProblem()` (`TaskPool.swift:121`) fragt „Ist der Sync-Ordner fertig geladen?“.
- **Soll:** Neuer Baustein `public enum PoolPresenceNotice` in `Sources/RelayboxCore/SlowNotice.swift` (reine Funktionen):
  - `serviceName(_ service:, poolPath:)`: „kDrive Lite Sync“ · „iCloud Drive“ · „OneDrive“ · „Dropbox“ · „Google Drive“ · bei `fileProvider` unter `~/Library/CloudStorage/<Name>-…` der Ordnername bis zum ersten `-` (z. B. „Box“), sonst „der Sync-Dienst“ · „Nextcloud (virtuelle Dateien)“ · „der Sync-Dienst“ (windowsCloud).
  - `howToKeepLocal(service:)`:
    - kDrive: `Im Finder: Rechtsklick auf den Pool-Ordner › kDrive › „Immer lokal verfügbar machen“.`
    - iCloud: `Im Finder: Rechtsklick auf den Pool-Ordner › „Laden und behalten“.`
    - oneDrive: `Im Finder: Rechtsklick auf den Pool-Ordner › „Immer auf diesem Gerät behalten“.`
    - dropbox: `Im Finder: Rechtsklick auf den Pool-Ordner › „Offline verfügbar machen“.`
    - googleDrive: `Im Finder: Rechtsklick auf den Pool-Ordner › „Offline verfügbar“.`
    - fileProvider: `Im Finder: Rechtsklick auf den Pool-Ordner und ihn dauerhaft auf diesen Mac laden (bei den meisten Diensten „Immer auf diesem Gerät behalten“ oder „Offline verfügbar“).`
    - nextcloudSuffix: `Im Nextcloud-Programm für den Pool-Ordner „Immer lokal verfügbar“ wählen oder die virtuellen Dateien abschalten.`
    - windowsCloud: `Im Explorer: Rechtsklick auf den Pool-Ordner › „Immer auf diesem Gerät behalten“.`
    - allgemein: `Stelle im Sync-Programm ein, dass der Pool-Ordner immer vollständig auf diesem Rechner liegt.`
    - Belegt ist nur der iCloud-Wortlaut (Finder-Texte macOS 27.3) und der von kDrive (Infomaniak-Hilfe); die Zeilen für OneDrive, Dropbox und Google Drive sieht die Hauptsitzung bei der Abnahme nach (je eine Zeile ändern).
  - Warnblock (`PoolPresenceNotice.warning(availability:poolPath:) -> [String]`):
    ```
    ! 12 Dateien im Pool liegen nur online (kDrive Lite Sync) und sind auf diesem Rechner noch nicht geladen.
    • Relaybox öffnet sie nicht, sonst bliebe rb stehen, bis der Sync-Dienst sie geladen hat.
    • Ordner: ~/kDrive/Relaybox-Pool
    • Im Finder: Rechtsklick auf den Pool-Ordner › kDrive › „Immer lokal verfügbar machen“. Danach den Befehl wiederholen.
    ```
    Einzahl: `1 Datei im Pool liegt nur online (…) und ist auf diesem Rechner noch nicht geladen.` · lädt gerade: `3 Dateien im Pool werden gerade geladen (kDrive Lite Sync) – gleich nochmal versuchen.` · Ordner betroffen: `Der Ordner „tasks“ von <Projekt> liegt nur online (…).`
  - **kDrive, Ordner schon auf „immer lokal“** (`PoolFile.kDriveKeptLocal(folder:) == true`): statt der Anleitungszeile `• Der Pool-Ordner ist schon auf „immer lokal“ gestellt – kDrive lädt noch. In ein paar Minuten nochmal versuchen.`
  - Projektliste oder Einstellungen betroffen: `✗ Die Projektliste im Pool liegt nur online (<Dienst>) – rb kann sie nicht lesen, ohne stehen zu bleiben.` + Anleitungszeile. `projectsProblem()` für die App: `Die Projektliste im Pool liegt nur online (<Dienst>) und ist auf diesem Mac noch nicht geladen.`
  - Zeitgrenze: `! Der Pool antwortet nicht: „<Datei>“ ließ sich in 5 Sekunden nicht lesen. Relaybox überspringt die übrigen Dateien dieses Laufs.` + `• Stelle im Sync-Programm ein, dass der Pool-Ordner immer vollständig auf diesem Rechner liegt.`
  - `PoolError.notLocal.errorDescription`: `„<Datei>“ liegt nur online (<Dienst>) und ist auf diesem Rechner noch nicht geladen – es wurde nichts geändert.` · `PoolError.timedOut.errorDescription`: `„<Datei>“ ließ sich in 5 Sekunden nicht lesen – es wurde nichts geändert.`
  - `StatusRow`: je Projekt neben „n nicht lesbar“ `3 nur online`.
  - `PoolLoadNotice.first` neu: `Lese den Pool … Das dauert, wenn der Sync-Ordner langsam antwortet oder Dateien erst herunterlädt.`
  - Umziehen/Altformat (`PoolMigration`): `Umziehen geht erst, wenn der ganze Pool auf diesem Rechner liegt – 12 Dateien sind nur online (<Dienst>).`
  - Kurzform für Cockpit und App-Hinweis: `12 Dateien im Pool nur online (<Dienst>)`.
- **Dateien:** `SlowNotice.swift`, `StatusRow.swift`, `TaskPool.swift` (`projectsProblem`, Fehlertexte), `PoolMigration.swift`.
- **Tests:** `SlowNoticeTests`: Texte für 1 / n / lädt / Ordner / je Dienst (auch OneDrive, Dropbox, Google Drive, unbekannter CloudStorage-Dienst) / kDrive schon „immer lokal“; `StatusRowTests`: „3 nur online“.
- **Abnahme:** `swift test` macOS + Linux.
- **Abhängigkeiten:** RF-2, RF-3.

### RF-4b · `rb` und Cockpit sagen, was nur online liegt und wie man den Ordner lokal hält
- **Priorität:** P1 · **Bereich:** CLI
- **Ziel:** Statt zu hängen meldet `rb` sofort Anzahl, Dienst und Abhilfe.
- **Ist-Zustand:** `UI.whilePoolLoads` (`Sources/rb/TerminalUI.swift:109`, Cockpit `TUI.swift:768`) zeigt nach 2 s `PoolLoadNotice.first`.
- **Soll:** (alle Texte aus RF-4a)
  - Warnblock auf stderr, einmal je Aufruf, aus `CLIContext.load` über `pool.availability()`.
  - Projektliste/Einstellungen betroffen und Zeitgrenze überschritten → Fehlerzeile bzw. `!`-Block, Exit 1.
  - `rb status`: „3 nur online“ je Projekt. `rb pool`: Zeile `Verfügbarkeit: alles lokal` bzw. `Verfügbarkeit: 12 Dateien nur online (kDrive Lite Sync)` + Anleitung (bzw. die Zeile „schon auf ‚immer lokal‘ gestellt – kDrive lädt noch“).
  - Cockpit: gelbe Statuszeile bis zum nächsten Neuladen `12 Dateien im Pool nur online (<Dienst>) – Ordner „immer lokal“ stellen, dann [r]`; die `?`-Hilfe bekommt den langen Satz.
  - Umziehen/Altformat-Befehle geben den Ablehnungstext aus.
- **Dateien:** `Sources/rb/RBMain.swift` (`CLIContext.load`, `rb pool`), `WorkflowCommands.swift`, `TUI.swift`, `TerminalUI.swift`.
- **Tests:** keine neuen (Logik liegt in RF-2 – RF-4a).
- **Abnahme:** Temp-Pool im Pseudo-Terminal: `RELAYBOX_DEBUG_NUR_ONLINE=<Teil einer Vorhaben-ID> rb status` → Warnblock, Exit 0, übrige Vorhaben da; `… rb status 2>/dev/null | cat` zeigt keinen Warntext; `RELAYBOX_DEBUG_NUR_ONLINE=projects.conf rb status` → Fehlerzeile, Exit 1, `projects.conf` byte-gleich; `RELAYBOX_DEBUG_LESEPAUSE=30 rb status` endet nach rund 5 s mit dem Satz „Der Pool antwortet nicht …“ und Exit 1; Cockpit: Statuszeile erscheint, nach Entfernen der Variable räumt `r` sie weg.
- **Abhängigkeiten:** RF-4a.

### RF-5 · Mac-App: Hinweis „Dateien liegen nur online“ und kein Lesen des Pools auf dem Haupt-Thread
- **Priorität:** P1 · **Bereich:** App
- **Ziel:** Die App bleibt bedienbar und sagt dauerhaft sichtbar, was fehlt.
- **Ist-Zustand:** `RelayboxStore.reloadPool` (:342) liest in `Task.detached` (RB-125); `reloadItems(of:)` (:430, :457) liest nach jeder eigenen Änderung **synchron auf dem Haupt-Thread** (`pool.scanItems`, `loadProjects`, `loadOrganization`). Für unlesbare Vorhaben gibt es einen Toast.
- **Soll:**
  1. `PoolSnapshot` trägt `availability`; solange `notLocalCount > 0`, steht oben im Hauptfenster ein gelber Hinweis (wie der zum umgezogenen Pool): **„12 Dateien im Pool liegen nur online“** (gezählt wird wie in `rb` alles, was `availability()` sieht – Vorhaben, Features, Archiv-Einträge, Projektliste) · `<Dienst> hat sie auf diesem Mac noch nicht geladen. Relaybox zeigt sie erst, wenn der Pool-Ordner immer lokal verfügbar ist.` (bei kDrive mit schon gesetztem „immer lokal“: `Der Pool-Ordner ist schon auf „immer lokal“ gestellt – kDrive lädt noch.`) Knöpfe `Im Finder zeigen` (`NSWorkspace.activateFileViewerSelecting`), `So geht’s` (Popover mit `howToKeepLocal`), `Neu einlesen`. Einzahl: „1 Datei im Pool liegt nur online“. Kein Toast dafür; der Toast für echte Lesefehler bleibt.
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
- **Soll:** README, Abschnitt Sync-Ordner (ersetzt den Absatz „iCloud Drive: …“): „**Pool-Ordner immer lokal halten.** Viele Sync-Dienste laden Dateien erst bei Bedarf (kDrive „Lite Sync“, iCloud Drive „Speicher optimieren“, OneDrive, Dropbox, Google Drive, Nextcloud „virtuelle Dateien“). Relaybox öffnet solche Platzhalter nicht – sonst bliebe `rb` stehen, bis der Dienst geladen hat – und sagt stattdessen, wie viele Dateien fehlen. Stell den Pool-Ordner einmal je Rechner auf „immer lokal verfügbar“: kDrive – Finder › Rechtsklick › kDrive › „Immer lokal verfügbar machen“; iCloud Drive – Finder › Rechtsklick › „Laden und behalten“; OneDrive – Finder › Rechtsklick › „Immer auf diesem Gerät behalten“; Dropbox – „Offline verfügbar machen“; Google Drive – „Offline verfügbar“; Windows – Explorer › Rechtsklick › „Immer auf diesem Gerät behalten“.“ `AGENTS.md`: Regel „Pool-Dateien nur über `PoolFile` lesen und auflisten – nie `Data(contentsOf:)` auf Pool-Pfaden“, Struktur-Zeile um `PoolFile` ergänzen. `docs/verbesserungsplan.md`: bei Planer-Entscheidung 7 den Vermerk „abgelöst durch docs/featureplan.md, RF-1“.
- **Abnahme:** Sichtprüfung: Die Anleitungen im README stimmen wörtlich mit `PoolPresenceNotice.howToKeepLocal` überein.
- **Abhängigkeiten:** RF-4.

### RF-7 · `rb pool laden`: fehlende Dateien einmal laden lassen
- **Priorität:** P3 · **Bereich:** CLI
- **Ziel:** Für den Moment ein Befehl, der das Laden anstößt, ohne dass `rb` selbst angehalten wird.
- **Soll:** `rb pool laden`: je Nur-online-Datei ein **Kindprozess** über `Shell.run(executable: findBinary("cat"), arguments: [Datei], timeout: 60)` (Ausgabe verworfen). Hält kDrive das Kind an, läuft `rb` weiter und zählt mit: `3 von 12 geladen …`; nach der Zeitgrenze wird das Kind beendet (prüfen und im Test festhalten, dass der harte Schritt in `Shell.run` `SIGKILL` ist – er wirkt auch auf angehaltene Prozesse): `<Dienst> hat „<Datei>“ nicht geladen – läuft das Sync-Programm?` und Abbruch mit Exit 1. iCloud: `FileManager.startDownloadingUbiquitousItem(at:)` (blockiert nicht), danach `Das Laden ist angestoßen – in ein paar Sekunden nochmal: rb status`. Ende: `✓ 12 Dateien geladen. Damit es so bleibt: <howToKeepLocal>`. Nichts nur online: `Im Pool liegt alles lokal.` **Je System:** macOS wie beschrieben (`cat` über `findBinary`; iCloud über `startDownloadingUbiquitousItem`; OneDrive/Dropbox/Google Drive wie kDrive über den Kindprozess). **Linux/Nextcloud** (`.nextcloud`-Platzhalter): Ein Laden von außen gibt es nicht → `Nextcloud lädt virtuelle Dateien nur über das Nextcloud-Programm. <howToKeepLocal>` und Exit 1, kein Kindprozess. **Windows:** `cat` gibt es dort nicht – der Kindprozess ist `cmd.exe /d /c type <Datei>` (die Datei ist ein eigener Pool-Pfad aus der Verzeichnisliste, über `PathRules.isPortableName` geprüft, kein freier Text; Ausgabe verworfen); die Wahl trifft eine reine Funktion `PoolFile.fetchCommand(for:style:)`. Nur auf ausdrücklichen Aufruf. Hilfe-Zeile in `CLIHelp`: `rb pool laden    Dateien laden lassen, die nur online liegen`.
- **Dateien:** `CLIArguments.swift`, `CLIHelp.swift`, `RBMain.swift`, `PoolFile.swift` (`PoolFile.fetch(_:runner:)` mit austauschbarem Runner).
- **Tests:** `fetch` mit hängendem Runner → Meldung nach Zeitgrenze, kein weiterer Versuch; `fetchCommand` für `.posix`/`.windows` (nach RF-32; vorher nur `.posix`); Nextcloud-Fall → Meldung ohne Runner-Aufruf; Argumente/Hilfe.
- **Abnahme:** Temp-Pool mit `RELAYBOX_DEBUG_NUR_ONLINE`: `rb pool laden` zählt und endet.
- **Abhängigkeiten:** RF-4. Der Windows-Zweig wird mit RF-41 scharf geschaltet.

### RF-8 · Kern: Design-Rolle bekommt einen eigenen Typ (`DesignDrive`) mit „Claude Design“
- **Priorität:** P2 · **Bereich:** Kern
- **Ziel:** „Claude Design“ ist als Design-KI wählbar; Claude Code selbst ist vom Typ her kein Design-Antrieb.
- **Ist-Zustand:** `DriveRules.allowedDesignDrives: [DriveKind] = [.codex, .agy]` (`DriveRules.swift:73`), `isAllowedForDesign` (:75), `sanitizedDesignDrive` (:138); `CLIDriveConfig.design: DriveKind`, `effectiveDesign` (:167, :194); `TaskPool.updateOrganization` (:317) schreibt je Rolle nur das geänderte Feld als `rawValue`. Test `testDesignAndAssetsStrictlyGPTorGeminiNeverClaude` (`RelayboxCoreTests.swift`). Belegt aus der Doku von Claude Code: `/design [brief]` ist ein mitgelieferter Befehl (Skill, ab 2.1.265), veröffentlicht den Entwurf als Seite bei claude.ai (Vorlage „Claude Design“), braucht eine Anmeldung mit claude.ai-Konto (kein API-Schlüssel, kein Gateway-Token, kein Cloud-Anbieter) und läuft nicht mit `-p`. Fehlt eine Bedingung, „schreibt Claude eine lokale HTML-Datei oder sagt, dass es nicht veröffentlichen kann“ – also gewöhnliches Claude Code. Lokal belegt (2.1.349): `claude auth status --json` liefert u. a. `loggedIn`, `authMethod` (`"claude.ai"`), `apiProvider` (`"firstParty"`).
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
  public enum ClaudeLogin: Equatable { case claudeAi, other(String), loggedOut, unknown
      static func parse(statusJSON: String, environment: [String: String]) -> ClaudeLogin }
      // ANTHROPIC_API_KEY/ANTHROPIC_AUTH_TOKEN/CLAUDE_CODE_USE_BEDROCK|VERTEX|FOUNDRY gesetzt → .other("API-Schlüssel" …)
      // loggedIn == false → .loggedOut · authMethod == "claude.ai" && apiProvider == "firstParty" → .claudeAi
      // anderes authMethod → .other(<Wert>) · kein JSON / Felder fehlen → .unknown
  ```
  `CLIDriveConfig.design: DesignDrive` (Standard `.codex`); `init(from:)` liest `design` über `DesignDrive(rawValue:)`, unbekannt (auch `"claude"`) → `.codex`. `DriveRules.allowedDesignDrives = DesignDrive.allCases`; `isAllowedForDesign(_ kind: DriveKind)` bleibt (`.claude` → false); `sanitizedDesignDrive` entfällt. Kopfkommentar von `DriveRules`: „Design & Assets: GPT (Codex), Gemini (Antigravity) or Claude Design (Claude Code's `/design` command) — never plain Claude Code.“ Dateiformat bleibt verträglich: `"design": "codex" | "agy" | "claude-design"`.
- **Dateien:** `DriveRules.swift`, `TaskPool.swift` (nur Typ), `Sources/rb/WorkflowCommands.swift`, `RBMain.swift`, `App/Mac/*` soweit zum Kompilieren nötig (Oberfläche folgt in RF-9, RF-11).
- **Tests:** Test umbenennen in `testDesignAllowsGPTGeminiAndClaudeDesignNeverClaudeCode`: `fromCLI("claude") == nil`, `("claude-code") == nil`, `("copilot") == nil`, `("claude-design") == .claudeDesign`; `claudeDesign.cli == .claude`; `firstPrompt(brief: "x") == "/design x"`, für codex/agy unverändert; `AIRunner.arguments(for: .claude, prompt: "/design -x", interactive: true) == ["/design -x"]`; `organize.json` mit `"design":"claude-design"` wird gelesen, `"design":"claude"` → `.codex`; ein unbekannter Wert bleibt beim Schreiben einer **anderen** Rolle in der Datei stehen (rohes JSON vergleichen); `ClaudeVersion.parse` für `"2.1.349 (Claude Code)"`, `"2.1.264"`, Müll; `ClaudeLogin.parse` für claude.ai, API-Schlüssel in der Umgebung (auch bei claude.ai-JSON → `.other`), abgemeldet, Müll, leere Ausgabe.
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
  - Vor dem Start mit Claude Design (`UI.info`): `Claude Design läuft in Claude Code (Befehl /design). Der Entwurf erscheint als Seite bei claude.ai – der Link steht gleich in der Sitzung.` · `Dafür muss Claude Code mit einem claude.ai-Konto angemeldet sein (Pro, Max, Ultra, Team oder Enterprise) – mit API-Schlüssel geht es nicht.` · nur bei `rb bild`: `Claude Design legt keine Bilddatei im Projekt ab. Exportiere den Entwurf im Browser als PNG oder bitte Claude in der Sitzung, ihn ins Projekt zu übernehmen.`
  - Versionsprüfung vor dem Start (`claude --version` über `Shell.run`, `timeout: 5`): `✗ Claude Design braucht Claude Code 2.1.265 oder neuer (installiert: <x>). Aktualisieren: claude update` (Exit 1, nichts startet). `claude` fehlt: der bestehende Satz „… ist auf diesem Rechner nicht installiert.“ mit Label „Claude Code“.
  - **Anmeldeart vor dem Start** (`claude auth status --json` über `Shell.run`, `timeout: 5`, mit der Umgebung des Aufrufs; Auswertung `ClaudeLogin.parse`): `.other` → `✗ Claude Design braucht eine Anmeldung mit claude.ai-Konto – Claude Code ist hier mit <API-Schlüssel|…> angemeldet.` · `.loggedOut` → `✗ Claude Design braucht eine Anmeldung mit claude.ai-Konto – Claude Code ist hier nicht angemeldet. Anmelden: claude auth login` (beide Exit 1, nichts startet, keine `[entwickelt-mit]`-Notiz) · `.unknown` → starten mit `! Die Anmeldeart von Claude Code ließ sich nicht prüfen. Entwirft Claude ohne /design, die Sitzung bitte beenden.` Grund: Ohne claude.ai-Anmeldung entwirft Claude Code selbst (lokale HTML-Datei) – das ist die gesperrte gewöhnliche Sitzung.
  - Auftrag: `design.firstPrompt(brief:)` mit Briefing `UI-Entwurf für <V-Nr>: <Titel> (<Details>) – im Stil dieses Projekts, zwei bis drei Varianten. Wenn /design hier nicht verfügbar ist, entwirf nichts selbst, sondern sag, was fehlt.` (Claude Design – der letzte Satz hängt auch an der Beschreibung von `rb bild`; codex/agy behalten ihren heutigen Text) bzw. der Beschreibung bei `rb bild`. Start über `AIRunner.launchInteractive(drive: design.cli, cwd:, initialPrompt:)`.
  - `rb antriebe`: Zeile `design   <Label> [<slug>]   Design & Bilder: codex, agy oder claude-design`; Kopf `Kreuz-Prüfung aktiv · Design: GPT, Gemini oder Claude Design`; `rb antriebe setzen design claude` → `✗ Für Design & Bilder sind GPT (codex), Gemini (agy) oder Claude Design (claude-design) erlaubt – nicht Claude Code.`; Nutzung zweizeilig: `Ändern: rb antriebe setzen <bauen|planen|pruefen> <claude|codex|agy|copilot>` / `        rb antriebe setzen design <codex|agy|claude-design>`; nach dem Setzen auf Claude Design ohne passendes `claude`: `! Claude Design braucht Claude Code 2.1.265 oder neuer auf diesem Rechner.`
  - Cockpit: Frage `[1] UI-Entwurf  [2] Bild/Asset  (mit <Label>)`; Hilfe `d              Design oder Bild (GPT, Gemini oder Claude Design)`.
  - `CLIHelp`: „(nur codex oder agy)“ → „(codex, agy oder claude-design)“.
- **Dateien:** `CLIArguments.swift`, `CLIHelp.swift`, `WorkflowCommands.swift`, `RBMain.swift`, `TUI.swift`.
- **Tests:** `CLIArgumentsTests`: `bild "Logo" --mit claude-design` → `.proceed`; Fehlertexte von `designFlag`; Hilfe enthält „claude-design“; Briefing-Text als reine Funktion `DesignDrive.brief(for:)` (enthält den Satz „entwirf nichts selbst“ nur für Claude Design).
- **Abnahme:** Test-Pool, Attrappe `claude` (protokolliert Argumente; `--version` → `2.1.349 (Claude Code)`): `rb design V-1 --mit claude-design` ruft sie mit genau einem Argument, das mit `/design ` beginnt; `--mit claude` → Exit 2 mit dem Satz; `rb antriebe setzen design claude-design` schreibt `"design": "claude-design"`; Attrappe mit `2.1.200` → Zeile „braucht 2.1.265“, kein Start; Attrappe, deren `auth status --json` `{"loggedIn":true,"authMethod":"apiKey"}` liefert, und ein Lauf mit `ANTHROPIC_API_KEY=x` → Zeile „braucht eine Anmeldung mit claude.ai-Konto“, Exit 1, kein Start; der protokollierte Auftrag endet auf „… sag, was fehlt.“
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
- **Soll:** Picker `Design & Bilder` über `DesignDrive.allCases`; darunter grau `Erlaubt sind GPT, Gemini oder Claude Design – nicht Claude Code selbst.`; ist Claude Design gewählt, zusätzlich `Claude Design braucht Claude Code ab 2.1.265 und eine Anmeldung mit claude.ai-Konto (Pro, Max, Ultra, Team oder Enterprise). Der Entwurf erscheint als Seite bei claude.ai.` `AssetSheet`: `Bilder erzeugt <Label>. Öffnet das Terminal.`; bei Claude Design zusätzlich `Claude Design legt keine Bilddatei im Projekt ab – der Entwurf erscheint bei claude.ai und lässt sich dort als PNG exportieren.` Tooltip: `Entwurf mit <Label>`. Neue Methode `RelayboxStore.setDesignDrive(_ value: DesignDrive)`.
- **Dateien:** `App/Mac/SettingsView.swift`, `AssetSheet.swift`, `ItemInspectorView.swift`, `BoardView.swift`, `RelayboxStore.swift`.
- **Abnahme:** App-Build grün; Fensterbilder vorher/nachher (Einstellungen, Blatt „Bild erzeugen“): drei Einträge, kein „Claude Code“ in der Design-Auswahl; `RELAYBOX_DEBUG_BEDIENHILFEN=1` ohne „OHNE NAMEN“.
- **Abhängigkeiten:** RF-8.

### RF-12 · Doku: Design-Regel neu gefasst
- **Priorität:** P3 · **Bereich:** Doku
- **Soll:** README (Leitsatz und Befehlstabelle): „**Design & Bilder:** UI-Entwürfe und Bilder laufen über GPT (Codex), Gemini (Antigravity) oder Claude Design (der Befehl `/design` in Claude Code) – nie über eine gewöhnliche Claude-Code-Sitzung.“ Neuer Absatz „Claude Design – Voraussetzungen“: Claude Code ab 2.1.265 (`/design` ist dort ein mitgelieferter Skill/Befehl); Anmeldung mit claude.ai-Konto (Pro, Max, Ultra, Team oder Enterprise), nicht mit API-Schlüssel oder Gateway-Token; in Team- und Enterprise-Organisationen muss eine Inhaberin (Owner) die Vorlage „Claude Design“ eingeschaltet haben; nicht verfügbar mit kundenverwalteten Schlüsseln (CMEK), HIPAA oder Zero Data Retention und nicht über Amazon Bedrock, Google Vertex oder Microsoft Foundry; Relaybox prüft Version und Anmeldeart vor dem Start und bittet Claude, ohne `/design` nichts selbst zu entwerfen; der Entwurf liegt als Seite bei claude.ai (privat, bis du ihn teilst) und nicht im Projektordner; Projektinhalte gehen wie in jeder Claude-Sitzung an Anthropic; im Relaybox-Dienst nicht verfügbar. Dazu ein Satz zu gemischten Fassungen: „Rechner mit Relaybox 1.0.1 kennen Claude Design nicht und nehmen für Design dort Codex, bis sie aktualisiert sind.“ (belegt: `CLIDriveConfig.init(from:)` fällt bei unbekanntem Wert auf den Standard zurück, `DriveRules.swift:180`; die Einstellung im Pool bleibt dabei erhalten). `AGENTS.md`: „**Design & Assets:** GPT (`codex`), Gemini (`agy`) oder Claude Design (`claude-design` = `/design` in Claude Code; eigener Typ `DesignDrive`) – nie Claude Code selbst.“
- **Abhängigkeiten:** RF-9 – RF-11.

### RF-13 · Probelauf: nimmt `claude "/design …"` den Befehl als Erstauftrag an? (gesperrt bis zur Freigabe)
- **Priorität:** P2 · **Bereich:** Abnahme (Hauptsitzung mit dem Eigentümer)
- **Warum:** Belegt ist `/befehl` am Anfang nur für `-p` und für getippte Eingabe; für den interaktiven Erstauftrag (`claude "query"`) steht es nicht wörtlich in der Doku.
- **Soll:** Mit Freigabe, in einem Wegwerf-Repo im Temp-Ordner: `claude "/design Startseite für eine Wetterstation, zwei Varianten"`. Notieren: startet der Befehl; was sagt Claude Code ohne claude.ai-Anmeldung (gegen die Prüfung aus RF-9 halten: stimmen `authMethod`/`apiProvider`?); **was geschieht, wenn die Vorlage „Claude Design“ in der Organisation abgeschaltet ist** (Team/Enterprise – wenn der Eigentümer das an einem Testkonto zeigen kann, sonst als „nicht belegt“ in den README-Absatz): entwirft Claude trotzdem selbst, oder hält es sich an den Satz „entwirf nichts selbst“? Startet der Befehl als Erstauftrag **nicht**: `rb design`/`rb bild` starten `claude` für Claude Design **ohne Auftrag** (`initialPrompt: nil`) und geben davor aus: `Tippe in der Sitzung: /design <Auftrag>` (der Auftrag in einer eigenen Zeile zum Kopieren; `DesignDrive.firstPrompt` liefert dann `nil`, Test anpassen). Eine Umschreibung in freiem Text („Nutze den Befehl /design …“) gibt es nicht – das wäre ein Auftrag an gewöhnliches Claude Code. Ergebnis als Zeile „belegt mit Claude Code <Fassung>“ in den README-Absatz aus RF-12.
- **Abnahme:** Protokoll im Commit-Text; kein Entwurf des Probelaufs bleibt geteilt.
- **Abhängigkeiten:** RF-9. Ohne diese Karte wird Stapel A nicht veröffentlicht.

### RF-68 · Stapel A veröffentlichen (mit Freigabe)
- **Priorität:** P2 · **Bereich:** Release
- **Soll:** Version in `Sources/RelayboxCore/Version.swift` und `App/project.yml` (`MARKETING_VERSION`) – beide; Text für `gh release create --notes-file` (das Repo hat keine Änderungsdatei) mit den Punkten: „`rb` und die App bleiben nicht mehr stehen, wenn Pool-Dateien nur online liegen (kDrive Lite Sync, iCloud, OneDrive, Dropbox, Nextcloud) – sie sagen, wie viele fehlen und wie man den Ordner lokal hält“, „Neu: `rb pool laden`“, „Design & Bilder jetzt auch mit Claude Design (`--mit claude-design`)“; `docs/release.md` nur, wenn sich am Ablauf etwas ändert. Ablauf nach `docs/release.md` (`scripts/release-mac.sh`). Notiz für die Hauptsitzung (Webseite, außerhalb dieses Repos): Design-Regel „nie Claude“ → „GPT, Gemini oder Claude Design – nie Claude Code selbst“; Sync-Hinweis „Pool-Ordner immer lokal halten“.
- **Abnahme:** `swift test` (Versionsvergleich) grün; Release-Text liegt als Datei im Commit-Text oder Scratch-Ordner vor; **Push, Tag und Release nur mit Freigabe des Eigentümers.**
- **Abhängigkeiten:** RF-1 – RF-13.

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

Derselbe Unterbaum wie `projects/<Name>/` im Pool. Der Projektname steht nicht in den Dateien, darf also je Person verschieden sein. Backlog-Kopie: `<Zustandsordner>/backlogs/<Projekt>/`, Sperrdatei `<Zustandsordner>/backlogs/<Projekt>.lock`, Herkunft `<Zustandsordner>/backlogs/<Projekt>.herkunft` (eine Zeile: die normalisierte Adresse des Repos – Kleinbuchstaben, ohne Schema, Benutzer, `.git` und Schrägstrich am Ende). Der Ordner `backlogs` wird mit den Rechten 0700 angelegt (die übernommene git-Konfiguration kann ein Token tragen, z. B. `http.*.extraHeader`). Commit-Nachricht (ein Commit je Übertragung): `Backlog: V-12 angelegt, B-3 geändert [skip ci]` plus Rumpfzeile `***NO_CI***` (GitHub Actions und Azure Pipelines überspringen damit den Lauf; der Zweig enthält ohnehin keine Pipeline-Datei). Eingang (`inbox/`) und KI-Rollen bleiben immer privat im Pool.

Meldungen beim Übertragen (der Kern liefert `message` fürs Terminal und `appMessage` ohne Befehle):

| Fall (`BacklogIssue`) | Terminal (`message`) | App (`appMessage`, auch als Toast) | Kurzform (`shortMessage`, Cockpit-Statuszeile) |
|---|---|---|---|
| `none` | „wetterstation: gemeinsames Backlog abgeglichen (3 geholt, 1 übertragen).“ | „Backlog abgeglichen: 3 geholt, 1 übertragen.“ | „Backlog abgeglichen (3 geholt, 1 übertragen)“ |
| `offline` | „wetterstation: Der Git-Server ist nicht erreichbar (VPN an?). 2 Änderungen am gemeinsamen Backlog sind hier gespeichert und werden beim nächsten „Stand holen“ übertragen.“ | „Server nicht erreichbar (VPN an?) – 2 Änderungen warten.“ | „Server nicht erreichbar (VPN an?) – 2 warten“ |
| `timedOut` | „wetterstation: Der Git-Server hat 20 Sekunden lang nicht geantwortet – 2 Änderungen warten.“ | „Server antwortet nicht – 2 warten.“ | „Server antwortet nicht – 2 warten“ |
| `needsLogin` | „wetterstation: Anmeldung beim Git-Server nötig – das gemeinsame Backlog wurde nicht abgeglichen.“ + `SharedBacklog.loginTechHint(remote:)` (siehe unten) | „Die Anmeldung am Git-Server fehlt auf diesem Mac.“ + Knopf „Im Terminal anmelden“ (`SharedBacklog.loginAppHint`, siehe unten) | „Anmeldung beim Git-Server nötig – nicht abgeglichen“ |
| `rejected` | „wetterstation: Der Server nimmt Änderungen am Zweig „relaybox/backlog“ nicht an (<Grund des Servers>). Bitte die Verwaltung des Repos fragen: Für diesen Zweig muss direktes Hochladen erlaubt sein. Deine Änderungen bleiben hier gespeichert.“ | „Der Server nimmt Änderungen am gemeinsamen Backlog nicht an. Bitte die Verwaltung des Repos fragen. Deine Änderungen bleiben hier gespeichert.“ (Grund hinter „Details“) | „Server nimmt das Backlog nicht an – Näheres: rb sync <Projekt>“ |
| `branchGone` | „wetterstation: Das gemeinsame Backlog ist auf dem Server nicht mehr da (Zweig gelöscht?). Deine Kopie ist vollständig – wiederherstellen: rb projekt backlog wetterstation gemeinsam --wiederherstellen“ | „Das gemeinsame Backlog ist auf dem Server nicht mehr da. Deine Kopie ist vollständig.“ + Knopf „Wiederherstellen …“ | „Gemeinsames Backlog fehlt auf dem Server – rb sync <Projekt>“ |
| `newerFormat` | „Das gemeinsame Backlog von „wetterstation“ wurde mit einer neueren Relaybox angelegt – bitte Relaybox aktualisieren. Es wurde nichts geändert.“ | gleich | „Backlog braucht eine neuere Relaybox – nichts geändert“ |
| `notConnected` | „Das gemeinsame Backlog von „wetterstation“ ist auf diesem Rechner noch nicht geholt – erst „Stand holen“ (rb sync wetterstation).“ | „Das gemeinsame Backlog von „wetterstation“ ist auf diesem Mac noch nicht geholt – erst „Stand holen“.“ | „Backlog noch nicht geholt – [s] Stand holen“ |
| `busy` | „wetterstation: Das gemeinsame Backlog wird gerade von einem anderen Relaybox-Fenster abgeglichen – gleich nochmal.“ | gleich | „Backlog wird gerade abgeglichen – gleich nochmal“ |
| `foreignCopy` | „wetterstation: Die Backlog-Kopie auf diesem Rechner gehört zu einem anderen Repo (<Adresse>) – es wurde nichts gelesen oder geändert. Neu verbinden: rb projekt backlog wetterstation gemeinsam --neu-verbinden“ | „Die Backlog-Kopie von „wetterstation“ auf diesem Mac gehört zu einem anderen Projekt gleichen Namens.“ + Knopf „Neu verbinden …“ | „Backlog-Kopie gehört zu einem anderen Repo – rb sync <Projekt>“ |
| `settingUnreadable` | „wetterstation: Die Einstellungen im Pool sind gerade nicht lesbar – Relaybox weiß nicht, wo das Backlog liegt, und hat nichts geändert.“ | gleich, ohne Projektnamen davor | „Pool-Einstellungen nicht lesbar – nichts geändert“ |

**Anmelde-Hinweis fürs gemeinsame Backlog** (nicht `GitSync.loginTechHint` – der verlangt einen geklonten Projektordner, den es hier nicht geben muss): `SharedBacklog.loginTechHint(remote:)` = „Einmal im Terminal `git ls-remote <Adresse>` ausführen und anmelden; git merkt sich die Anmeldung danach.“ · `SharedBacklog.loginAppHint` = „Melde dich einmal am Git-Server an – der Knopf öffnet das Terminal und fragt dort nach der Anmeldung.“ (ohne Befehle; der Knopf „Im Terminal anmelden“ startet `git ls-remote <Adresse>` über `TerminalLaunch`).

**Zusammenführen je Dateiart** (gilt in RF-19, Schritt 4): `tasks/*.json` über `TaskPool.mergeAll`, Nummer von `R` · `features/*.json` neueres `updated` · Anhänge: `R` bleibt, unserer wird umbenannt · `dienst.json` (Stapel D): je Dienst der Eintrag mit dem neueren `am`, übrige Schlüssel (`bauen`, `pruefen`, `ziel`, Unbekanntes) von `R` · `dienst-laeufe/*` (Stapel D): immer `R` („jemand war schneller“) · alles andere: `R`.

### RF-14 · Zustandsordner je Rechner (`RelayboxPaths.stateDir`)
- **Priorität:** P2 · **Bereich:** Kern
- **Ist-Zustand:** `RelayboxPaths` (`Paths.swift`) kennt `home` und `configDir` (`RELAYBOX_CONFIG`); einen Ort für Daten dieses Rechners außerhalb von Pool und Projekt gibt es nicht.
- **Soll:** `RelayboxPaths.stateDir(environment:) -> URL`: `RELAYBOX_STATE` (absolut; nicht absolut → unbrauchbar wie `unusableConfigURL`, nie der echte Ordner), sonst Linux `$XDG_STATE_HOME/relaybox` (wenn gesetzt und absolut), sonst `~/.local/state/relaybox`. `TestEnvironment.isolateState(at:)`. `rb pool` zeigt `Zustand dieses Rechners: <Pfad>`. `AGENTS.md` („Nie die echte Konfiguration anfassen“) um `RELAYBOX_STATE` ergänzen; `scripts/fensterbild.sh` setzt `RELAYBOX_STATE` auf einen Temp-Ordner. README „Wo liegt was?“ (Abschnitt „Auf jedem Rechner“): neue Zeile „`~/.local/state/relaybox/` – Daten nur dieses Rechners, die weder in den Sync-Ordner noch ins Projekt gehören (unter Linux `$XDG_STATE_HOME/relaybox`).“
- **Dateien:** `Paths.swift`, `RBMain.swift`, `Tests/RelayboxCoreTests/TestEnvironment.swift`, `scripts/fensterbild.sh`, `AGENTS.md`, `README.md`.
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
  1. `TaskPool.init(poolPath:machineName:stateDir:)` (`stateDir` mit Vorgabe `RelayboxPaths.stateDir()`); `func projectRoot(_ project: String) -> URL`: gemeinsam → `<stateDir>/backlogs/<Projekt>`, sonst `rootURL/projects/<Projekt>`. Die drei Verzeichnis-Funktionen bauen darauf auf und werden **werfend** (`throws`; heute privat und nicht werfend – die Aufrufer im `TaskPool` reichen den Fehler durch). Die Einstellung wird **einmal je `TaskPool`-Instanz** gelesen und gemerkt (`backlogSettings`, ein `PoolFile.read` von `organize.json`); `setBacklogSetting` und `updateOrganization` verwerfen das Gemerkte. Nicht je Zugriff frisch lesen: Jeder Zugriff auf ein Vorhaben kostete sonst einen Gang durch den einen Lese-Thread aus RF-3. `rb` baut je Aufruf einen neuen `TaskPool`; App und Cockpit bauen ihn bei „Neu einlesen“/`r` neu.
  1a. **`organize.json` nicht lesbar oder nur online:** Relaybox weiß dann nicht, ob das Backlog gemeinsam ist. Nie auf „privat“ zurückfallen (sonst landeten die Vorhaben eines gemeinsamen Projekts still im Pool, was Punkt 2 verbietet): Lesen liefert leer mit `ItemScan.settingUnreadable = true`, **jeder Schreibweg wirft** `PoolError.backlogSettingUnreadable(project)` (Text `settingUnreadable` oben). Fehlt `organize.json` ganz (neuer Pool), gilt „privat“ wie heute.
  1b. **Fremde Kopie:** Steht in `<Projekt>.herkunft` eine andere Adresse als die normalisierte `ProjectEntry.remote` des Projekts (reine Funktion `SharedBacklog.normalizedRemote(_:)`, im `TaskPool` ohne git vergleichbar), ist die Kopie die eines gleichnamigen Projekts aus einem anderen Pool: Lesen leer mit `ItemScan.notConnected = true`, Schreiben wirft `PoolError.sharedBacklogForeign(project, address)` (Text `foreignCopy`). Hat das Projekt keine Adresse im Pool, entfällt der Vergleich hier; `SharedBacklog.sync` vergleicht dann zusätzlich `remote.origin.url` der Kopie mit der des Projektordners.
  2. Gemeinsam eingestellt, Kopie fehlt: Lesen liefert leer mit `ItemScan.notConnected = true`; jeder Schreibweg wirft `PoolError.sharedBacklogMissing(project)` (Text `notConnected` oben). Nie still in den Pool schreiben.
  3. Steht in `relaybox-backlog.json` ein höheres `format` als `SharedBacklog.format` (1): Lesen ja, Schreiben wirft `PoolError.sharedBacklogNewer(project)` (Text `newerFormat`).
  4. `moveItem(id:from:to:)` (:614) über Ordnergrenzen: Vorhaben und Anhänge kopieren, dann Quelle löschen (anderer Datenträger möglich).
  5. Neue Datei `Sources/RelayboxCore/SharedBacklog.swift` mit `SharedBacklog.withLock(project:stateDir:timeout: 10) throws`: Sperrdatei, `flock(LOCK_EX | LOCK_NB)` in einer Warteschleife; abgelaufen → `PoolError.sharedBacklogBusy` (Text `busy`). Jeder Schreibweg des `TaskPool` in ein gemeinsames Projekt (`saveItem`, `update`, `createItem`, `moveItem`, `saveFeature`, `saveAttachment`, Löschen) läuft unter der Sperre.
  6. `TaskPool` ruft kein git auf.
  7. **Unbekannte Felder bleiben:** In gemeinsamen Projekten schreiben `saveItem`, `update` und `saveFeature` als Überlagerung des rohen JSON der vorhandenen Datei (wie `updateOrganization` :317): rohes Dictionary lesen, die kodierten Schlüssel des `WorkItem`/`Feature` darüberlegen, Schlüssel, die die laufende Fassung nicht kennt, stehen lassen – auch in den Einträgen von `notes` und `criteria` (Zuordnung über `id`). Gleiches gilt in `SharedBacklog.sync`, wenn zwei Fassungen zusammengeführt werden (unbekannte Schlüssel der neueren Datei bleiben). Private Projekte schreiben wie heute (byte-gleich). Grund: Teams aktualisieren nie gleichzeitig; ohne das bräuchte jedes künftige Feld einen Sprung von `format`, der die halbe Mannschaft aussperrt.
- **Dateien:** `TaskPool.swift`, `SharedBacklog.swift` (neu), Aufrufer von `TaskPool.init` nur, wo der Compiler es verlangt.
- **Tests:** `Tests/RelayboxCoreTests/SharedBacklogTests.swift` (neu): `scanItems`/`saveItem`/`moveItem`/`saveAttachment`/`loadFeatures` landen im richtigen Ordner; gemeinsam ohne Kopie → Fehler und **keine** Datei im Pool; `organize.json` per Override nur online bzw. kaputt → `scanItems` leer mit `settingUnreadable`, `createItem` wirft, **keine** Datei im Pool und keine in der Kopie; zwei Pools mit je einem Projekt `wetterstation` und verschiedenen Adressen, ein gemeinsamer Zustandsordner → der zweite Pool liest und schreibt die Kopie des ersten nicht (`sharedBacklogForeign`); eine Vorhaben-Datei mit einem unbekannten Schlüssel auf oberster Ebene und in einer Notiz übersteht `update` und `saveItem` (rohes JSON vergleichen); `organize.json` wird bei 100 Zugriffen einer Instanz genau einmal gelesen (Zähler am `presenceOverride`); Format 2 → nur lesen; zweiter Sperr-Versuch läuft in die Zeitgrenze. Bestehende Tests byte-gleich grün (private Projekte unverändert).
- **Abnahme:** `swift test` beide Systeme.
- **Abhängigkeiten:** RF-14, RF-16.

### RF-18 · Gemeinsames Backlog anlegen und verbinden
- **Priorität:** P1 · **Bereich:** Kern
- **Soll:** In `SharedBacklog` (alle Funktionen nehmen Adresse, Zweig und Zielordner – kein `ProjectEntry` –, damit auch der Dienst sie nutzen kann):
  - `connect(remote:branch:into:configFrom:) -> BacklogSyncResult`: `git clone --single-branch --branch <Zweig> <Adresse> <Ziel>`; danach in der Kopie lokal `core.autocrlf=false`, `user.name`/`user.email` (wirksame Werte aus dem Projektordner, sonst global) und – aus `<Projekt>/.git/config` per `git config --local --get-regexp` – **alle** lokalen Einträge der Abschnitte `http.*`, `credential.*` und `url.*` sowie `core.sshCommand` und `core.askPass` (reine Funktion `SharedBacklog.configKeysToCopy(_ lines:)`). Eine feste Einzelliste wäre für den Firmen-Server zu eng: Dort hängen Anmeldung und Verbindung oft an `http.emptyAuth` (NTLM/Kerberos), `http.sslVerify`, `http.sslCert`/`http.sslKey`, `http.sslBackend`, `http.schannel*`, `http.version`, `http.proxy`, `http.*.extraHeader`. Mehrwertige Schlüssel (`extraHeader`, `insteadOf`) mit `git config --add` übernehmen. Weil ein `extraHeader` ein Token tragen kann: `<stateDir>/backlogs` mit 0700 anlegen (unter Windows erbt der Ordner die Rechte von `%LOCALAPPDATA%`), die Werte nie in Meldungen oder Protokolle schreiben. Zum Schluss die Herkunft schreiben (`<Projekt>.herkunft`).
  - `create(remote:branch:into:items:features:attachments:configFrom:)`: leeres Repo, dieselbe Konfigurations-Übernahme und Herkunft wie bei `connect`, Marke, LIESMICH, `.gitattributes`, Dateien, Anfangs-Commit, `git push origin HEAD:refs/heads/<Zweig>` (ohne `--force`; gibt es den Zweig inzwischen → `connect` und zusammenführen).
  - Adresse: `remote.origin.url` des Projektordners, sonst `ProjectEntry.remote`.
  - Server meldet `refname conflict` (es gibt schon einen Zweig `relaybox`): „Auf dem Server gibt es schon einen Zweig „relaybox“ – bitte einen anderen Namen wählen: rb projekt backlog <Projekt> gemeinsam --zweig <Name>“.
  - `exists(remote:branch:)` über `git ls-remote --heads` (Zeitgrenze 20 s).
  - `BacklogSyncResult { ok, issue: BacklogIssue, message, appMessage, received, sent, pending, renumbered: [(from: String, to: String)] }`, `enum BacklogIssue { none, offline, timedOut, needsLogin, rejected, branchGone, newerFormat, notConnected, foreignCopy, settingUnreadable, busy, other }` nach dem Muster von `GitSync.SyncResult`; dazu `shortMessage` (Kurzform der Tabelle). `needsLogin` trägt `SharedBacklog.loginTechHint(remote:)` bzw. `loginAppHint` (nicht die Hinweise von `GitSync`).
- **Dateien:** `SharedBacklog.swift`.
- **Tests:** leerer Bare-Server → Zweig mit Marke, LIESMICH, `.gitattributes`; zweite „Person“ (zweiter Zustandsordner, anderes `user.name`) verbindet sich und sieht dieselben Vorhaben; `insteadOf`-Eintrag nur in `.git/config` des Projektordners → Verbinden gelingt (Beleg fürs Übernehmen); `configKeysToCopy` als Tabellentest (`http.emptyAuth`, `http.https://tfs.example/.extraHeader` zweifach, `http.sslVerify`, `credential.helper`, `core.askPass` ja – `user.signingkey`, `remote.origin.url`, `branch.main.merge` nein); Rechte von `backlogs` sind 0700 (POSIX); Herkunftsdatei stimmt; `needsLogin` nennt `git ls-remote <Adresse>` und nicht „im Projektordner“; Bare-Repo mit vorhandenem Zweig `relaybox` → Meldung; Adresse nicht vorhanden → `.offline`.
- **Abnahme:** `swift test` beide Systeme.
- **Abhängigkeiten:** RF-15, RF-17.

### RF-19 · Übertragen: holen, je Vorhaben zusammenführen, hochladen – nie `--force`
- **Priorität:** P1 · **Bereich:** Kern
- **Ist-Zustand:** `TaskPool.mergeAll` (:431) führt Konfliktkopien reihenfolge-unabhängig zusammen (neueste Kopie gewinnt Stufe/Titel/Nummer, Notizen und Anhänge vereinigt, Kriterien per `id`, Verlorenes wird Notiz) – genau die Logik, die zwischen Personen gebraucht wird.
- **Soll:** `SharedBacklog.sync(project:in:branch:pool:) -> BacklogSyncResult`, alles unter `withLock`:
  1. `git add -A`; gibt es etwas → Commit `L` (Nachricht aus den geänderten Dateien: Tag + „angelegt/geändert/entfernt“, höchstens 5 Tags, dann „und <n> weitere“).
  2. `git fetch origin` mit Zeitgrenze 20 s (`SharedBacklog.networkTimeout`). Fehler → `.offline`/`.timedOut`/`.needsLogin` (über `isUnreachable`/`isLoginProblem`), `pending` gezählt, nichts verändert. Zweig auf dem Server weg → `.branchGone`, nichts neu angelegt.
  3. `R` = `origin/<Zweig>`: `R == L` → Schritt 6 (nichts zu übertragen) · `R` Vorfahr von `L` → **Schritt 5** (hochladen – der häufigste Fall: nur eigene neue Commits) · `L` Vorfahr von `R` → `merge --ff-only`, dann Schritt 6.
  4. Auseinandergelaufen: `base = merge-base(L, R)`; `git diff --name-status -z base L` und `base R`. Nur eine Seite hat die Datei geändert → diese Fassung. Beide: `tasks/*.json` → beide Fassungen lesen (`git show <rev>:<Pfad>`), `TaskPool.mergeAll([unsere, deren])`, **Nummer immer von `R`**; `features/*.json` → neueres `updated` gewinnt, ohne Datum `R`; Anhang gleichen Namens mit anderem Inhalt → der von `R` bleibt, unserer wird `<Name>-<Rechner>.<Endung>` und im Vorhaben nachgetragen; `dienst.json` → je Dienst der Eintrag mit dem neueren `am`, übrige Schlüssel von `R`; `dienst-laeufe/*` → immer `R` („jemand war schneller“ – der Dienst, dessen Belegung verliert, zieht sich zurück, RF-57); `relaybox-backlog.json`, `LIESMICH.md`, `.gitattributes` und alles Unbekannte → `R`. Gelöscht gegen geändert → die geänderte Fassung bleibt. Unlesbar auf einer Seite → die lesbare; beide unlesbar → `R`, unsere als `tasks/<id>.konflikt-<Rechner>.json` daneben. **Umsetzung, absturzsicher – der Zweig zeigt bis zum Schluss auf `L`:** (a) Ergebnis samt Nummern-Durchgang (RF-20) im Speicher bilden; (b) jede Ergebnis-Datei als Objekt ablegen (`git hash-object -w --stdin`); (c) den Baum in einem **eigenen Index** bauen (`GIT_INDEX_FILE=<Kopie>/.git/relaybox-merge-index`, `git read-tree R`, je Datei `git update-index --add --cacheinfo 100644,<Objekt>,<Pfad>` bzw. `--force-remove`), `git write-tree`; (d) `git commit-tree <Baum> -p R -m <Nachricht>` → Commit `M` mit **einem** Elternteil `R`; (e) erst jetzt `git reset -q --hard M` (setzt Zweig und Arbeitsordner; alles läuft unter der Sperre, der Arbeitsordner ist seit Schritt 1 sauber); (f) Index-Datei löschen. Bricht der Lauf vor (e) ab, steht der Zweig unverändert auf `L` und der nächste Abgleich beginnt von vorn; bricht er bei (e) ab, repariert `git reset --hard` beim nächsten Lauf (`git status` nicht sauber und `HEAD` hat genau das Elternteil `origin/<Zweig>` → `reset --hard HEAD`). Kein `git reset` auf `R`, bevor `M` existiert – sonst lägen die eigenen Änderungen bei einem Absturz nur noch im Reflog. `commit-tree`, `read-tree`, `update-index` gibt es in git 2.34.
  5. `git push origin HEAD:refs/heads/<Zweig>`. Abgelehnt mit „fetch first“/„non-fast-forward“ → zurück zu 2, höchstens 3 Runden, danach `.other`: „<Projekt>: Das gemeinsame Backlog ändert sich gerade zu schnell – <n> Änderungen warten, später nochmal.“ Anderer Grund → `.rejected(errorReason)`.
  6. Erfolg: `git config --local relaybox.backlog.lastSync <ISO-Zeit>`; der Aufrufer ruft `pool.syncBacklogFile`.
  - `Feature` bekommt `updated: Date?` (tolerant; `saveFeature` setzt es).
  - `SharedBacklog.pendingCount(in:)` und `pendingItemIDs(in:)` ohne Netz: `git status --porcelain` + `git diff --name-only origin/<Zweig> HEAD`. `lastSync(in:) -> Date?`.
- **Dateien:** `SharedBacklog.swift`, `Models.swift` (`Feature.updated`), `TaskPool.swift` (`mergeAll` für `SharedBacklog` sichtbar).
- **Tests (`SharedBacklogTests`, echtes git, zwei Zustandsordner):** A und B ändern verschiedene Vorhaben → beide Stände da; dasselbe Vorhaben → Notizen beider, Kriterien vereinigt, abweichender Titel als Notiz; gelöscht gegen geändert → bleibt; Wettlauf (Bare-Repo-`pre-receive`-Haken spielt beim ersten Mal einen fremden Commit ein) → zweite Runde gelingt, nach 3 Runden `.other` mit `pending`; `origin` auf nicht vorhandenen Pfad → `.offline`, Dateien unverändert, danach erreichbar → alles übertragen; `update`-Haken mit `TF402455: …` → `.rejected` mit Grund; Zweig gelöscht → `.branchGone`; Format 2 → `.newerFormat`; Commit-Nachricht als reine Funktion (enthält `[skip ci]` und `***NO_CI***`); nach jedem Lauf zeigt `git log --format=%P` höchstens ein Elternteil je Commit; **nur eigene Commits, Server unverändert (`R` Vorfahr von `L`) → sie liegen danach im Bare-Repo** (Beleg für Schritt 3 → 5); **Abbruch zwischen dem Bilden von `M` und dem Umsetzen des Zweigs** (Testhaken `SharedBacklog.afterMergeCommitHook` wirft) → der Zweig steht auf `L`, keine Datei fehlt, der nächste `sync` schließt ab und überträgt alles; Abbruch mitten im Umsetzen (Arbeitsordner von Hand halb verändert) → der nächste `sync` repariert; `dienst.json` auf beiden Seiten geändert → je Dienst der neuere Eintrag; `dienst-laeufe/x.json` auf beiden Seiten → Fassung von `R`.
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
- **Soll:** `ItemNote.author: String?`, `WorkItem.createdBy: String?` (tolerant; **nur** beim Schreiben in ein gemeinsames Projekt gesetzt – private Vorhaben bleiben byte-gleich). Quelle `SharedBacklog.authorName(projectFolder:backlogCopy:machine:)`: `git config user.name` im Projektordner, sonst in der Backlog-Kopie, sonst der Rechnername. Keine E-Mail in den JSON-Dateien. Automatische Notizen (Zusammenführen, Umnummerieren) ohne Autor. Name und Rechnername werden damit für alle sichtbar, die das Repo lesen – die Rückfrage beim Umstellen (RF-23a, RF-26) und der README-Abschnitt (RF-30) sagen das. Anzeige: `rb show` „16.12. 10:02 · Anna (buero-mac): …“, Cockpit-Detail und App-Inspektor ebenso; ohne `author` wie heute.
- **Dateien:** `Models.swift`, `TaskPool.swift`, `SharedBacklog.swift`, `WorkflowCommands.swift`, `TUI.swift`, `App/Mac/ItemInspectorView.swift`.
- **Tests:** privates Projekt: JSON ohne die Felder; gemeinsames: Felder gesetzt; `mergeAll` erhält `author`; Anzeige-Funktion `ItemNote.byline` („Anna (buero-mac)“ / „buero-mac“).
- **Abnahme:** `swift test`; App-Build; Fensterbild des Inspektors.
- **Abhängigkeiten:** RF-17.

### RF-22 · Umstellen in beide Richtungen
- **Priorität:** P1 · **Bereich:** Kern
- **Soll:** In `SharedBacklog`:
  - `adoptPlan(project:) -> AdoptPlan` (zählt Vorhaben, Features, Anhänge; sagt, ob es den Zweig schon gibt) und `adopt(project:plan:)`: **kein Zweig** → `create` mit allen Vorhaben (Nummern bleiben), nach erfolgreichem Push Einstellung auf gemeinsam, die Pool-Dateien wandern nach `projects/<Name>/privat-<JJJJ-MM-TT>/` (Sicherung, wird von `scanItems` nicht gelesen). **Zweig da, keine eigenen Vorhaben** → `connect`, Einstellung setzen. **Zweig da, eigene Vorhaben** → nach Rückfrage (RF-23) dazulegen (neue Nummern über `renumber`) oder im Sicherungsordner belassen.
  - `leave(project:)`: nur wenn `pendingCount == 0`, sonst Fehler „Erst übertragen: <n> Änderungen warten noch (rb sync <Projekt>).“; kopiert den Stand in den Pool (`projects/<Name>/tasks|features|attachments`), setzt die Einstellung auf privat, legt die Backlog-Kopie in den Papierkorb (`Trash`), entfernt `<Projekt>.herkunft`.
  - `reconnect(project:)` für `foreignCopy`: nur wenn die fremde Kopie nichts Wartendes hat (`pendingCount == 0`, sonst Fehler „In der Backlog-Kopie warten noch <n> Änderungen für ein anderes Repo (<Adresse>) – erst dort übertragen.“); legt sie in den Papierkorb und verbindet neu.
  - `restore(project:)` für „Zweig weg“: lädt die eigene Kopie als neuen Zweig hoch (ohne `--force`).
  - `strayPrivateItems(project:) -> Int`: Vorhaben, die bei gemeinsam eingestelltem Projekt noch unter `projects/<Name>/tasks` im Pool liegen (von einer älteren Fassung auf einem zweiten Rechner); Meldung in RF-23.
  - Scheitert der Push mitten im Umstellen, bleiben Pool und Einstellung unverändert (privat), die halbe Kopie wird entfernt.
- **Dateien:** `SharedBacklog.swift`, `TaskPool.swift`.
- **Tests:** Zählungen vor/nach gleich (Vorhaben, Features, Anhänge, Nummern); Abbruch (Push-Haken lehnt ab) → Pool byte-gleich, Einstellung privat; hin und zurück; `leave` mit Wartendem verweigert; `restore`; `reconnect` (sauber → neu verbunden, Wartendes → verweigert); `strayPrivateItems`.
- **Abnahme:** `swift test` beide Systeme.
- **Abhängigkeiten:** RF-19, RF-20.

### RF-23a · `rb projekt backlog`: Befehl und Umstellen
- **Priorität:** P1 · **Bereich:** CLI
- **Soll:**
  - `CLIArguments`/`CLIHelp` (unter EINRICHTUNG):
    ```
    rb projekt backlog [Projekt]             Zeigt, wo das Backlog liegt (privat im Pool | gemeinsam im Projekt-Repo)
    rb projekt backlog <Projekt> gemeinsam   Backlog im Projekt-Repo führen – für alle, die am Projekt arbeiten
    rb projekt backlog <Projekt> privat      Backlog wieder nur im eigenen Pool führen
    ```
    Schalter `--zweig <Name>`, `--wiederherstellen`, `--neu-verbinden`.
  - Rückfrage (noch kein Zweig), Dateiende = nein:
    ```
    Backlog von „wetterstation“ ins Projekt-Repo legen?
      • 12 Vorhaben, 2 Features und 3 Anhänge ziehen um (Nummern bleiben).
      • Sie liegen dann auf einem eigenen Zweig „relaybox/backlog“ im Repo.
      • Alle, die das Repo lesen können, sehen das Backlog; alle, die schreiben können, ändern es.
      • Dein Name (aus git) und der Name dieses Rechners stehen an deinen Notizen.
      • Dein Eingang und deine KI-Rollen bleiben privat.
    Fortfahren? [j/N]
    ```
    Die Liste liefert der Kern (`SharedBacklog.adoptNotice(plan:) -> [String]`), damit `rb` und App dieselben fünf Punkte zeigen. Erfolg: „✓ wetterstation: Backlog liegt jetzt im Projekt-Repo (12 Vorhaben übertragen). Kolleginnen und Kollegen: rb projekt backlog wetterstation gemeinsam“. Zweig da, eigene Vorhaben: „wetterstation hat schon ein gemeinsames Backlog (37 Vorhaben). Deine 4 privaten Vorhaben dazulegen? Sie bekommen dort neue Nummern; dein Name (aus git) und der Name dieses Rechners stehen dann an deinen Notizen. [j/N]“ – bei Nein: „Deine 4 Vorhaben bleiben im Pool unter <Ordner> liegen.“ Zweig da, keine eigenen Vorhaben: „wetterstation: gemeinsames Backlog verbunden (37 Vorhaben). Dein Name (aus git) und der Name dieses Rechners stehen an deinen Notizen.“ Zurück: „Backlog von „wetterstation“ wieder privat führen? Der aktuelle Stand (41 Vorhaben) wird in deinen Pool kopiert. Das gemeinsame Backlog im Repo bleibt für die anderen bestehen – Änderungen von dort kommen bei dir nicht mehr an. [j/N]“
  - `rb projekt backlog` (auch `rb sync`, RF-23b): bei `strayPrivateItems > 0`: „<n> Vorhaben von <Projekt> liegen noch privat im Pool (von einem Rechner mit älterer Relaybox) – ins gemeinsame Backlog übernehmen: rb projekt backlog <Projekt> gemeinsam“.
- **Dateien:** `CLIArguments.swift`, `CLIHelp.swift`, `SharedBacklog.swift` (`adoptNotice`), `RBMain.swift`, `WorkflowCommands.swift`.
- **Tests:** `CLIArgumentsTests` (neue Befehle, Schalter), Hilfe-Test, `adoptNotice` (fünf Punkte, Zahlen, Einzahl).
- **Abnahme (Test-Pool, lokales Bare-Repo):** `rb projekt backlog demo gemeinsam </dev/null` ändert nichts; mit `j` → Zweig im Bare-Repo, `rb projekt backlog demo` zeigt „gemeinsam im Projekt-Repo“; `… privat` mit `j` → Vorhaben wieder im Pool.
- **Abhängigkeiten:** RF-19 – RF-22.

### RF-23b · `rb`: Übertragen an festen Stellen
- **Priorität:** P1 · **Bereich:** CLI
- **Soll:**
  - **Übertragen an einer Stelle** am Ende von `RBMain.run` (der eine Ausgang von `RBMain.main`): für jedes gemeinsame Projekt mit `pendingCount > 0` einmal `SharedBacklog.sync` (20 s). Ohne Netz bleibt der Exit-Code des Befehls (das Vorhaben ist gespeichert), dazu die `!`-Zeile `offline`. Reine Lese-Befehle (`ideen`, `show`, `status`, `hilfe`) lösen nichts aus – die Liste der Lese-Befehle ist eine reine Funktion `CLIArguments.isReadOnly(_:)` mit Test.
  - `WorkflowCommands.sync` (:97): nach `GitSync.sync` je gemeinsamem Projekt `SharedBacklog.sync` (ersetzt dort `renumberDuplicates`); Fehler → Exit 1. Kopie fehlt noch → `connect`. `park` (:133): Wartendes übertragen. Danach der Hinweis zu `strayPrivateItems` (RF-23a).
  - `rb vorschlagen` in einem gemeinsamen Projekt: nach dem KI-Lauf „<n> vorgeschlagene Ideen ins gemeinsame Backlog übertragen? [J/n]“ (Dateiende = nein). Bei Nein werden sie **nicht gelöscht**, sondern in den privaten Eingang verschoben (`moveItem` nach `inbox/`, ohne Projekt-Nummer): „Die <n> Ideen liegen in deinem Eingang (rb eingang) – von dort lassen sie sich später zuordnen.“ (Den Befehlsnamen in der Klammer an den vorhandenen Eingangs-Befehl anpassen.)
- **Dateien:** `CLIArguments.swift`, `RBMain.swift`, `WorkflowCommands.swift`.
- **Tests:** `CLIArgumentsTests` (`isReadOnly`).
- **Abnahme (Skript, Test-Pool, zwei Zustandsordner `A`/`B`, lokales Bare-Repo, Attrappen-KI):** `rb projekt backlog demo gemeinsam` (A) → `rb neu "Probe"` (A) → `rb sync demo` (B) → `rb ideen` (B) zeigt das Vorhaben; `origin` unerreichbar machen, `rb neu` (A) → Exit 0 mit `!`-Zeile, `rb sync` → Exit 1; wieder erreichbar → `rb sync` überträgt; `rb ideen` ohne Netz kehrt sofort zurück; `rb vorschlagen` mit Attrappe und Antwort `n` → Bare-Repo unverändert, die Ideen liegen unter `inbox/` im Pool.
- **Abhängigkeiten:** RF-23a.

### RF-23c · `rb`: Anzeige des gemeinsamen Backlogs
- **Priorität:** P2 · **Bereich:** CLI
- **Soll:**
  - `rb ideen`: Kennzeichen `wartet` an noch nicht übertragenen Vorhaben; ist `lastSync` älter als 1 Stunde, eine Zeile „Gemeinsames Backlog: Stand von <TT.MM. HH:MM> – Neuestes holen: rb sync <Projekt>“; `rb ideen --alle` und `rb status`: `(gemeinsam)` hinter dem Projektnamen; `StatusRow`: Spalte Vorhaben „· gemeinsam“ bzw. „· gemeinsam, 2 warten“.
  - `rb zuordnen`: „… ist jetzt V-14 in <Projekt> (gemeinsames Backlog – für alle im Projekt sichtbar).“
  - Spiegel `.relaybox/backlog.md` (`syncBacklogFile` :756): zweite Kopfzeile bei gemeinsamen Projekten „Gemeinsames Backlog (Zweig relaybox/backlog) · abgeglichen <Zeit> · <n> Änderungen warten auf Übertragung“.
- **Dateien:** `StatusRow.swift`, `TaskPool.swift`, `WorkflowCommands.swift`.
- **Tests:** `StatusRowTests`; Kopfzeile des Spiegels als reine Funktion.
- **Abnahme:** im Skript aus RF-23b: ohne Netz zeigt `rb ideen` (A) `wartet`, `rb status` „gemeinsam, 1 wartet“; `.relaybox/backlog.md` trägt die zweite Kopfzeile.
- **Abhängigkeiten:** RF-23b.

### RF-24 · Gemeinsames Backlog erkennen (für Kolleginnen mit eigenem Pool)
- **Priorität:** P2 · **Bereich:** Kern + CLI
- **Soll:** `SharedBacklog.isOffered(inProjectFolder:branch:) -> Bool` prüft `refs/remotes/origin/relaybox/backlog` im Projektordner (kein Netz). Steht das Projekt auf privat, sagen `rb projekt add` und `rb sync` einmal je Lauf: „<Projekt> hat ein gemeinsames Backlog im Repo. Verwenden: rb projekt backlog <Projekt> gemeinsam“. (App-Knopf in RF-26.)
- **Dateien:** `SharedBacklog.swift`, `WorkflowCommands.swift`, `RBMain.swift`.
- **Tests:** Hinweis nur bei privat eingestellten Projekten mit vorhandenem Zweig.
- **Abhängigkeiten:** RF-23.

### RF-25 · Cockpit: gemeinsames Backlog
- **Priorität:** P2 · **Bereich:** CLI
- **Soll:** Kopfzeile „<Projekt> · gemeinsames Backlog“; Kennzeichen `wartet` in der Liste; nach ändernden Aktionen Übertragen mit Meldungszeile – je `BacklogIssue` die **Kurzform** (`shortMessage`, Spalte „Kurzform“ der Tabelle oben; mit Projektnamen davor nur, wenn mehrere Projekte betroffen sind; passt die Zeile nicht in die Breite, wird hinten mit „…“ gekürzt, die Zahl der Wartenden bleibt stehen); der volle Text (`message`) steht in der `?`-Hilfe unter „Letzte Meldung“; beim Start und bei `r` nur Holen auf einem Hintergrund-Thread – die Tasten bleiben bedienbar, das Ergebnis erscheint als Meldungszeile und löst ein Neuzeichnen aus; `?`-Hilfe: „Gemeinsames Backlog: Änderungen werden nach jeder Aktion übertragen; „wartet“ = noch nicht übertragen (Nummer kann sich ändern).“
- **Dateien:** `Sources/rb/TUI.swift`.
- **Abnahme:** Pseudo-Terminal mit zwei Zustandsordnern: Vorhaben in A anlegen → in B nach `r` sichtbar; ohne Netz erscheint „Server nicht erreichbar (VPN an?) – 1 wartet“ und das Cockpit bleibt bedienbar; bei 60 Spalten Breite ist die Zeile gekürzt, „1 wartet“ lesbar.
- **Abhängigkeiten:** RF-23.

### RF-26 · Mac-App: gemeinsames Backlog
- **Priorität:** P2 · **Bereich:** App
- **Ist-Zustand:** Kontextmenü des Projekts in `ContentView.swift` (um :434, neben „Kategorie zuordnen“); `syncProjects` (:1181), `parkProjects` (:1244).
- **Soll:** Untermenü „Backlog“ mit „Privat (nur meine Rechner)“ ✓ / „Gemeinsam im Projekt-Repo …“; Bestätigungsblätter (Texte aus dem Kern, `SharedBacklog.adoptNotice`):
  - **Gemeinsam führen** – Titel „Backlog von „wetterstation“ gemeinsam führen?“ · die fünf Punkte aus RF-23a (ohne die Zeile „Fortfahren?“; der Punkt zum Zweig lautet in der App „Sie liegen dann im Projekt-Repo, getrennt vom Code.“, „Zweig relaybox/backlog“ nur hinter „Details“) · Knöpfe „Gemeinsam führen“ / „Abbrechen“.
  - **Zweig da, eigene Vorhaben** – Titel „„wetterstation“ hat schon ein gemeinsames Backlog“ · Text „Im Projekt-Repo liegen schon 37 Vorhaben. Du hast hier 4 eigene Vorhaben. Legst du sie dazu, bekommen sie dort neue Nummern und sind für alle im Projekt sichtbar – mit deinem Namen (aus git) und dem Namen dieses Macs an deinen Notizen.“ · Knöpfe „Dazulegen“ / „Nur verbinden“ / „Abbrechen“ · nach „Nur verbinden“ die Meldung „Deine 4 Vorhaben bleiben im Pool liegen und erscheinen hier nicht mehr.“ mit Knopf „Im Finder zeigen“.
  - **Privat führen** – Titel „Backlog von „wetterstation“ wieder privat führen?“ · Text „Der aktuelle Stand (41 Vorhaben) wird in deinen Pool kopiert. Das gemeinsame Backlog bleibt für die anderen bestehen – Änderungen von dort kommen bei dir nicht mehr an.“ · Knöpfe „Privat führen“ / „Abbrechen“ · warten noch Änderungen: Knopf gesperrt, Text „Erst übertragen: 2 Änderungen warten noch. Hol einmal den Stand.“
  - **Neu verbinden** (`foreignCopy`) – Text „Die Backlog-Kopie auf diesem Mac gehört zu einem anderen Projekt gleichen Namens. Relaybox legt sie in den Papierkorb und holt das Backlog von „wetterstation“ neu.“ · Knöpfe „Neu verbinden“ / „Abbrechen“. Keine git-Worte außer hinter „Details“ („Zweig relaybox/backlog“). Symbol `person.2` neben dem Projektnamen, Hilfe „Gemeinsames Backlog im Projekt-Repo“, VoiceOver-Name „<Projekt>, gemeinsames Backlog“; Kennzeichen „<n> warten“ am Projekt; Kennzeichen „wartet“ an der Karte mit Hilfe „Noch nicht ins gemeinsame Backlog übertragen – die Nummer kann sich dabei noch ändern“. Übertragen 2 s nach der letzten Änderung in `Task.detached`; Einbau in `syncProjects`/`parkProjects` (abbrechbar wie RB-135); Holen beim Start und bei „Neu einlesen“ im Hintergrund. Meldungen als Toast über `appMessage` (Spalte „App“ der Tabelle; Knöpfe „Wiederherstellen …“, „Im Terminal anmelden“, „Neu verbinden …“ wie dort; `none` nur, wenn etwas geholt oder übertragen wurde). Hinweis-Knopf „Gemeinsames Backlog verwenden …“ bei `isOffered`. „Archivieren …“ für Projekte ohne github.com-Adresse deaktiviert, Hilfe „Archivieren geht nur für Projekte auf github.com“. Unter XCTest und im Debug-Build mit `RELAYBOX_POOL` kein Netz. Neuer Startwert `RELAYBOX_DEBUG_BACKLOG=gemeinsam|wartet:2|offline` (`DebugStart.swift`, in `AGENTS.md` nachtragen).
- **Dateien:** `App/Mac/ContentView.swift`, `BoardView.swift`, `RelayboxStore.swift`, `ProjectState.swift`, `DebugStart.swift`, `AGENTS.md`.
- **Abnahme:** App-Build; Fensterbilder hell/dunkel für alle drei Startwerte (Menü, Blatt, Kennzeichen, Meldung); `RELAYBOX_DEBUG_BEDIENHILFEN=1` ohne „OHNE NAMEN“.
- **Abhängigkeiten:** RF-22, RF-24.

### RF-27 · Archiv kennt das gemeinsame Backlog
- **Priorität:** P2 · **Bereich:** Kern + CLI + App
- **Ist-Zustand:** `ProjectArchive.prepareArchive` (:378) verlangt eine github.com-Adresse; `localSafetyProblem` (:793); Texte sagen „Backlog bleibt im Pool“ (`CLIHelp`, `ContentView` um :448, `ArchivePlan`).
- **Soll:** Wartendes blockiert: „Am gemeinsamen Backlog von „<Name>“ warten noch <n> Änderungen auf die Übertragung – erst „Stand holen“, dann nochmal.“ (als weiterer Punkt in `problems`/`appProblems`). Texte je Projekt: „Backlog bleibt im Repo (nur noch lesbar)“ statt „bleibt im Pool“. Die Backlog-Kopie geht mit dem Projektordner in den Papierkorb (`archive`, `cleanUpLeftoverFolders` auf den anderen Rechnern). `ArchiveRecord` bekommt `backlog: BacklogSetting?` (tolerant gelesen; fehlt bei alten Einträgen und privaten Projekten) – nötig, weil `ProjectArchive` beim Archivieren `pool.removeProject` ruft (:508) und RF-16 dabei den Eintrag `organize.json › backlogs` entfernt: Ohne das Feld wüsste das Reaktivieren nicht mehr, dass das Backlog gemeinsam war. Archivieren schreibt die Einstellung in den Archiv-Eintrag, **bevor** `removeProject` läuft. Reaktivieren setzt sie zurück (`setBacklogSetting`) und verbindet neu (`connect`); scheitert das Verbinden (kein Netz), bleibt die Einstellung gesetzt und die Meldung `notConnected` gilt. `cleanUpLeftoverFolders` auf den anderen Rechnern liest `backlog` aus dem Archiv-Eintrag und legt auch deren Backlog-Kopie (samt `.herkunft`, `.lock`) in den Papierkorb – nur wenn dort nichts wartet, sonst bleibt sie liegen mit der Meldung „Am gemeinsamen Backlog von „<Name>“ warten auf diesem Rechner noch <n> Änderungen – die Kopie bleibt liegen.“ `openItemCount(project:)` zählt über die Weiche.
- **Dateien:** `ProjectArchive.swift`, `CLIHelp.swift`, `ArchiveCommands.swift`, `App/Mac/ContentView.swift`, `ArchiveView.swift`.
- **Tests:** `ProjectArchiveTests` mit `FakeGitHub` und gemeinsamem Projekt: Wartendes → abgelehnt; sauber → archiviert, Kopie im Papierkorb, `archive/<Name>.json` enthält `backlog`; Reaktivieren → Einstellung wieder „gemeinsam“, Kopie wieder da; Archiv-Eintrag ohne `backlog` (alt) → Reaktivieren wie heute, privat; zweiter Rechner (zweiter Zustandsordner): `cleanUpLeftoverFolders` räumt dessen Kopie weg, mit Wartendem bleibt sie.
- **Abhängigkeiten:** RF-22.

### RF-28 · Anhänge im gemeinsamen Backlog begrenzen
- **Priorität:** P3 · **Bereich:** Kern + App
- **Soll:** `SharedBacklog.maxAttachmentBytes = 2 * 1024 * 1024`; `saveAttachment` (:713) wirft in gemeinsamen Projekten darüber: „Der Anhang ist zu groß für das gemeinsame Backlog (<Größe>, höchstens 2 MB) – bitte verkleinern oder im Projekt ablegen.“ Gilt auch beim Umstellen (`adoptPlan` nennt zu große Anhänge; sie bleiben im Sicherungsordner, das Vorhaben bekommt eine Notiz).
- **Tests:** an der Grenze (genau 2 MB geht, 1 Byte mehr nicht); privates Projekt unbegrenzt.
- **Abhängigkeiten:** RF-17.

### RF-29 · „in Arbeit bei <Name>“
- **Priorität:** P3 · **Bereich:** Kern + CLI + App
- **Soll:** Reine Funktionen im Kern (`Models.swift`): `WorkItem.workingAuthor -> (name: String, since: Date)?` – jüngste `[entwickelt-mit:…]`-Notiz mit `author`, solange die Stufe „Bauen“ ist; `WorkItem.workingBadge(me: String) -> String?` – `nil`, wenn kein Autor oder der eigene Name, sonst das Abzeichen. Wortlaute:
  - **Abzeichen** (überall gleich): `bei Anna` – Namen länger als 14 Zeichen auf 13 + „…“ gekürzt.
  - **`rb ideen`** (hinter dem Titel, wie die Prüf-Abzeichen; Ausgabe in `WorkflowCommands.swift`): `V-12  Messwerte glätten  · bei Anna`.
  - **Cockpit** (`Sources/rb/TUI.swift`, dieselben Stellen wie `reviewBadge`, ~1113/1212/1431): Liste `bei Anna`; Detailansicht eine Zeile `In Arbeit bei Anna (buero-mac) seit 15.12.`.
  - **App-Karte** (`App/Mac/BoardView.swift`, neben `reviewBadgePill`): Plakette `bei Anna`, Hilfe (Tooltip) `In Arbeit bei Anna seit 15.12.`, VoiceOver-Name `in Arbeit bei Anna`; Inspektor (`ItemInspectorView.swift`): Zeile `In Arbeit bei Anna (buero-mac) seit 15.12.`.
  - **Rückfrage in `rb start`/`rb <KI>` und Cockpit (Enter)**, wenn jemand anderes zuletzt daran gebaut hat: `V-12 ist bei Anna in Arbeit (seit 15.12.). Trotzdem starten? [j/N]` (Dateiende = nein; Cockpit: dieselbe Frage in der Meldungszeile, `j` startet, jede andere Taste bricht ab).
  - **App** (Knopf, der die KI startet): Bestätigung „V-12 ist bei Anna in Arbeit“ · „Anna hat am 15.12. daran gebaut. Trotzdem starten?“ · Knöpfe „Trotzdem starten“ / „Abbrechen“.
- **Dateien:** `Models.swift`, `WorkflowCommands.swift`, `Sources/rb/TUI.swift`, `App/Mac/BoardView.swift`, `ItemInspectorView.swift`, `RelayboxStore.swift`.
- **Tests:** `workingAuthor` (kein Autor, eigener Name, fremder Name, Stufe Fertig); `workingBadge` (eigener Name → `nil`, langer Name gekürzt).
- **Abnahme:** Test-Pool mit gemeinsamem Projekt, ein Vorhaben mit Notiz `[entwickelt-mit:claude] Sitzung gestartet` von „Anna“: `rb ideen` zeigt „· bei Anna“; `rb start V-1 </dev/null` startet nicht (Exit 1, Attrappe nicht aufgerufen); Cockpit im Pseudo-Terminal zeigt Abzeichen und Frage; Fensterbild der App mit Plakette, `RELAYBOX_DEBUG_BEDIENHILFEN=1` nennt „in Arbeit bei Anna“ und kein „OHNE NAMEN“.
- **Abhängigkeiten:** RF-21.

### RF-30 · Doku: Im Team arbeiten
- **Priorität:** P2 · **Bereich:** Doku
- **Soll:** README-Abschnitt „Im Team arbeiten: gemeinsames Backlog“: Einrichten (ein Befehl je Person), was privat bleibt (Eingang, KI-Rollen), Arbeiten ohne VPN („wartet“), Sichtbarkeit (wer das Repo lesen darf, liest das Backlog – bei einem öffentlichen Repo jeder; an deinen Notizen stehen dein Name aus git und der Name deines Rechners), alle eigenen Rechner zuerst aktualisieren, Störungen (Tabelle oben in Kurzform). Checkliste für die Repo-Verwaltung: Rechte „Contribute“ und „Create branch“; keine Pull-Request-Pflicht auf `relaybox/*` (sonst TF402455 bzw. GitHub-Regelsatz); „Limited Refs“ auf älteren TFS-Servern (Zweig als Favorit markieren); klassische Pipelines mit Zweig-Filter `*`; Aufräum-Automatiken für alte Zweige ausnehmen. README „Wo liegt was?“ (Abschnitt „Auf jedem Rechner“): „`~/.local/state/relaybox/backlogs/<Projekt>/` – Kopie des gemeinsamen Backlogs (nur bei Projekten mit gemeinsamem Backlog; enthält die Anmelde-Einstellungen des Projekts für git, deshalb nur für dich lesbar).“ Befehlstabelle: `rb projekt backlog`. `AGENTS.md`: Leitsatz „Null Rechner-Kopplung“ ergänzen („… das Backlog über den eigenen Sync-Ordner oder – je Projekt einstellbar – über einen eigenen Zweig im Projekt-Repo“), Struktur `SharedBacklog`, Regeln „`TaskPool` ruft nie git auf; gemeinsame Backlogs nur über `SharedBacklog`“ und „In gemeinsamen Projekten Vorhaben nur als Überlagerung des rohen JSON schreiben (unbekannte Schlüssel bleiben)“; der Satz zum Archivieren („das Backlog bleibt im Pool“) wird um „bzw. im Projekt-Repo“ ergänzt.
- **Abhängigkeiten:** RF-23 – RF-27.

### RF-31 · Probelauf an einem echten TFS/Azure DevOps Server (gesperrt bis zur Freigabe)
- **Priorität:** P2 · **Bereich:** Abnahme (Eigentümer oder eine Person mit Zugang)
- **Warum:** Ob der Server eigene Refs `refs/relaybox/*` annimmt („Stand sichern“), ist weder als erlaubt noch als verboten dokumentiert.
- **Soll:** In einem Test-Repo auf dem Server: `git push origin HEAD:refs/relaybox/probe/x`, `git ls-remote origin 'refs/relaybox/*'`, löschen; dazu einmal der Ablauf aus RF-23 (Backlog anlegen, zweite Person verbindet sich, direkter Push auf `relaybox/backlog`). Ergebnis in den README-Abschnitt („belegt mit <Server-Fassung>“). **Nur wenn** eigene Refs abgelehnt werden, folgt eine neue Karte: `park` legt den Stand als Zweig `relaybox/park/<Rechner>/<Branch>` ab, merkt es in `relaybox.parkAsBranch`, `sync` holt `+refs/heads/relaybox/park/*:refs/relaybox/*`.
- **Abnahme:** Protokoll; bis dahin sagt die Doku: „„Stand sichern“ mit TFS/Azure DevOps Server ist nicht belegt.“
- **Abhängigkeiten:** RF-23.

### RF-69 · Stapel B veröffentlichen (mit Freigabe)
- **Priorität:** P2 · **Bereich:** Release
- **Soll:** Version in `Version.swift` und `App/project.yml`; Text für `gh release create --notes-file`: „Neu: gemeinsames Backlog je Projekt – die Vorhaben liegen auf einem eigenen Zweig im Projekt-Repo und reisen mit git, auch über einen Firmen-Server hinter VPN (`rb projekt backlog <Projekt> gemeinsam`)“, „Arbeiten ohne Netz: Änderungen warten und werden beim nächsten „Stand holen“ übertragen“, „Meldungen für Git-Server außerhalb von GitHub“, Hinweis „Bitte zuerst alle eigenen Rechner aktualisieren, dann umstellen“; steht RF-31 noch aus, der Satz „„Stand sichern“ mit TFS/Azure DevOps Server ist nicht belegt“. `docs/release.md` unverändert. Notiz für die Hauptsitzung (Webseite): Abschnitt „Im Team arbeiten“; der Satz „kein zentraler Server“ bleibt richtig (der Git-Server des Projekts ist ohnehin da).
- **Abnahme:** `swift test` grün; **Push, Tag und Release nur mit Freigabe.**
- **Abhängigkeiten:** RF-14 – RF-30 (RF-31, wenn freigegeben).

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
  4. Neues ausführbares Ziel `rbtestkind` (im Paket, nicht ausgeliefert, kein Produkt): `echo <Text>`, `schlaf <s>`, `laerm <Bytes stdout> <Bytes stderr>`, `enkel <s>` (startet sich selbst und wartet), `argumente` (jedes Argument in eigener Zeile), `umgebung <Name>`. `ShellTests` nutzen es statt `/bin/sh`. **So finden die Tests das Programm:** Das Testziel `RelayboxCoreTests` bekommt `rbtestkind` als Abhängigkeit (`dependencies: ["RelayboxCore", "rbtestkind"]`) – SwiftPM baut es dann vor den Tests. Hilfsfunktion `TestEnvironment.testChildPath`: unter macOS neben dem Test-Bundle (`Bundle(for: …).bundleURL.deletingLastPathComponent()/rbtestkind`), unter Linux und Windows neben `CommandLine.arguments[0]` (dem Test-Programm; unter Windows `rbtestkind.exe`); fehlt die Datei, bricht der Test mit einem klaren Satz ab statt übersprungen zu werden.
  5. `scripts/install-linux.sh` baut heute `swift build -c release --static-swift-stdlib` **ohne** `--product` und würde ab jetzt auch `rbtestkind` (später `rb-dienst`) bauen: ändern auf `--product rb` (RF-56 ergänzt `--dienst` → zusätzlich `--product rb-dienst`). Gleiches in `scripts/release-mac.sh` und der CI prüfen, wo ohne `--product` gebaut wird.
  6. Prüfen, dass das Xcode-Werkzeugziel `rb` (`App/project.yml`, Quellen `../Sources/rb`) neue Unterordner mitnimmt – XcodeGen nimmt Ordner rekursiv; die Probe ist RF-34 (`Sources/rb/Terminal/`): nach `xcodegen generate` muss der App-Build die neuen Dateien enthalten. `Sources/rbtestkind` darf im Xcode-Projekt **nicht** auftauchen.
- **Dateien:** `Shell.swift`, `Platform/ProcessControl.swift` (neu), `AIRunner.swift`, `GitSync.swift`, `GitHubUpdater.swift`, `GitHubCLI.swift`, `Package.swift`, `Sources/rbtestkind/main.swift` (neu), `Tests/RelayboxCoreTests/ShellTests.swift`, `TestEnvironment.swift`, `PoolAndSyncTests.swift` (:1194), `scripts/install-linux.sh`, `README.md`.
- **Tests:** Umgebung kommt beim Kind an (`rbtestkind umgebung GIT_TERMINAL_PROMPT`); `locate` mit eingespritzter Ordnerliste: `.exe` vor `.cmd` über Ordner hinweg, `kind` stimmt; bestehende Shell-Tests (große Ausgabe, Zeitgrenze, Abbruchgruppe) über `rbtestkind`.
- **Abnahme:** `grep -rn '/usr/bin/env' Sources` ohne Treffer; `swift test` macOS + Linux; `scripts/install-linux.sh` baut nur noch `rb` (Protokoll zeigt kein `rbtestkind`) und der App-Build liefert weiter nur `rb` aus; README „Aus dem Quellcode bauen“ nennt `swift build --product rb` und erwähnt `rbtestkind` als reines Test-Hilfsprogramm.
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
- **Abnahme:** `cd App && xcodegen generate && xcodebuild … build` grün (Beleg, dass das Xcode-Ziel `rb` den neuen Unterordner `Sources/rb/Terminal/` mitnimmt; sonst `App/project.yml` anpassen); Cockpit im Pseudo-Terminal auf macOS und im Linux-Container, Protokoll vorher/nachher byte-gleich für: Start, Navigation, Formular mit eingefügtem mehrzeiligem Text, Größe ändern, `q`.
- **Abhängigkeiten:** RF-33.

### RF-35 · Spike: Windows-Job, der baut und Fragen beantwortet
- **Priorität:** P1 · **Bereich:** CI (Wegwerf-Branch, wird nicht übernommen)
- **Soll:** Branch mit Job auf `windows-latest`: Toolchain über `compnerd/gha-setup-swift` (per Commit-SHA festgenagelt; **Swift 6.2 fest eingetragen** – dieselbe Fassung wie `swift:6.2-noble` in der Linux-Matrix, nicht „die neueste“, sonst wird die CI bei jeder neuen Toolchain rot; die genaue Schreibweise von Branch/Tag für die Aktion im Spike festhalten), `swift build --target RelayboxCore` → Fehlerliste sichern. Ein Probe-Programm beantwortet: (a) Form von `URL(fileURLWithPath: "C:\\Users\\a").path`; (b) gibt es `FileManager.trashItem`; (c) ersetzt atomares Schreiben eine vorhandene Datei, auch wenn ein anderer Prozess sie offen hat; (d) wie behandelt `Process` eine `.cmd` mit Argument `a&echo X` (Beleg für die Befehlseinschleusung); (e) baut `swift build -c release --static-swift-stdlib`, und welche DLLs braucht `rb.exe` (`dumpbin /dependents`); (f) gibt es `Get-Clipboard -Format Image` in `powershell.exe`; (g) `SHFileOperationW` mit `FOF_ALLOWUNDO` auf einem Temp-Ordner, auch auf einem Laufwerk ohne Papierkorb (`subst`-Laufwerk); (h) übersetzt `_write` im Textmodus `\n` → `\r\n`; (i) kann conhost 24-Bit-Farbe und markiertes Einfügen (`?2004`); (j) öffnet `CreateFileW(…, FILE_FLAG_OPEN_NO_RECALL)` eine Datei mit `FILE_ATTRIBUTE_RECALL_ON_DATA_ACCESS`, ohne das Laden auszulösen, und was liefert `ReadFile` darauf (Fehler oder leere Daten) – soweit ohne Sync-Dienst prüfbar an einer Datei mit von Hand gesetztem `FILE_ATTRIBUTE_OFFLINE`; der Rest in RF-47.
- **Abnahme:** Ergebnisse stehen als Tabelle am Ende dieses Plans („Ergebnisse des Windows-Spikes“) und ersetzen die Marken [unbelegt] in RF-36 – RF-44; weicht ein Ergebnis von einer Annahme ab, wird die betroffene Karte vor ihrer Umsetzung angepasst. Push des Spike-Branches nur mit Freigabe des Eigentümers.
- **Abhängigkeiten:** RF-32 – RF-34 (damit die Fehlerliste klein ist).

### RF-36a · Windows: Plattform-Schicht (`HostInfo`, `ProcessControl`)
- **Priorität:** P1 · **Bereich:** Kern
- **Soll:** `#if os(Windows) import WinSDK` nur in den Plattform-Dateien. `HostInfo`: Rechnername über `GetComputerNameExW(ComputerNameDnsHostname)` (danach `sanitizedMachineName`), eigener Programmpfad über `GetModuleFileNameW`. `ProcessControl` Windows: Kind nach dem Start einem Job-Objekt zuordnen (`CreateJobObjectW`, `AssignProcessToJobObject`), bei Zeitgrenze/Abbruch `TerminateJobObject` (Foundations `terminate()` ist `TerminateProcess` und trifft nur den einen Prozess [belegt]); Strg-C über `SetConsoleCtrlHandler(handler, TRUE)` mit Handler, der `TRUE` liefert – **nicht** `SetConsoleCtrlHandler(NULL, TRUE)` (das Ignorieren erbt das Kind). Im Manifest werden nur unter Nicht-Windows gebaute Ziele (später `rb-dienst`) ausgenommen. Der POSIX-Zweig bleibt unverändert.
- **Dateien:** `Platform/HostInfo.swift` (neu), `Platform/ProcessControl.swift`, `Models.swift` (Rechnername über `HostInfo`), `Package.swift`.
- **Tests:** auf allen Systemen: `HostInfo.machineName` ist nicht leer und besteht `sanitizedMachineName`; die Windows-Fälle (Zeitgrenze beendet Kind **und Enkel**, `rbtestkind enkel`) stehen hier schon im Code und laufen ab RF-36d in der CI.
- **Abnahme:** macOS/Linux unverändert grün; auf dem Spike-Branch (RF-35) baut `swift build --target RelayboxCore` für diese Dateien ohne Fehler.
- **Abhängigkeiten:** RF-35.

### RF-36b · Windows: Ordner, Konfiguration, Zeilenenden
- **Priorität:** P1 · **Bereich:** Kern
- **Soll:** `RelayboxPaths`: Home = `HOME` nur als absoluter Windows-Pfad, sonst `USERPROFILE`; `configDir` = `%LOCALAPPDATA%\Relaybox`; `stateDir` = `%LOCALAPPDATA%\Relaybox\state` (Auswahl als reine Funktion mit `style:` und eingespritzter Umgebung). Konfiguration `\r\n`-fest (`parseLine` entfernt `\r`, geschrieben wird immer `\n`); gleiches für `projects.conf` und `.git/info/exclude`. `PoolMigration.detectSyncFolders` ergänzt `iCloudDrive` und die Umgebungsvariablen `OneDrive`/`OneDriveCommercial`. `Trash` unter Windows vorerst `.leftForGood("Auf diesem Rechner kann Relaybox noch nichts in den Papierkorb legen – der Ordner bleibt liegen.")` (echter Papierkorb: RF-39).
- **Dateien:** `Paths.swift`, `Models.swift`, `TaskPool.swift`, `GitSync.swift` (`exclude`), `PoolMigration.swift`, `Trash.swift`.
- **Tests (alle Systeme):** Ordnerwahl im Windows-Stil (mit/ohne `HOME`, `HOME=/c/Users/a` wird verworfen, `LOCALAPPDATA` fehlt → `USERPROFILE\AppData\Local`); Konfigurationsdatei, `projects.conf` und `exclude` mit `\r\n` lesen und mit `\n` schreiben; `detectSyncFolders` mit eingespritzter Umgebung.
- **Abnahme:** `swift test` macOS + Linux.
- **Abhängigkeiten:** RF-36a.

### RF-36c · Atomares Schreiben an einer Stelle (`PoolFile.writeAtomically`) – alle Systeme
- **Priorität:** P1 · **Bereich:** Kern
- **Soll:** Gemeinsame Schreibfunktion `PoolFile.writeAtomically(_:to:)` für alle atomaren Schreibstellen (`TaskPool.swift` ~239, 352, 583, 707; `PoolMigration.swift:84`; `Models.swift` ~642; `Trash.swift` ~141) mit bis zu drei Wiederholungen (50/150/400 ms) bei „Datei wird verwendet“ (Windows: `ERROR_SHARING_VIOLATION`/`ERROR_ACCESS_DENIED` durch Sync-Programm oder Virenscanner; POSIX: keine Wiederholung nötig, gleicher Weg). Schlägt auch der dritte Versuch fehl: `PoolError` mit „„<Datei>“ ließ sich nicht speichern – ein anderes Programm hält sie gerade offen (Sync-Programm oder Virenscanner?). Bitte gleich nochmal.“; die alte Datei bleibt unverändert. Verhalten und Dateiinhalt unter macOS/Linux byte-gleich zu heute.
- **Dateien:** `PoolFile.swift`, `TaskPool.swift`, `PoolMigration.swift`, `Models.swift`, `Trash.swift`.
- **Tests:** `writeAtomically` mit eingespritztem Fehler → drei Versuche, dann der Satz, Zieldatei unverändert; Erfolg beim zweiten Versuch; bestehende Tests unverändert grün.
- **Abnahme:** `grep -n 'options: .atomic\|atomically: true' Sources/RelayboxCore` zeigt nur noch `PoolFile.swift`; `swift test` macOS + Linux.
- **Abhängigkeiten:** RF-2 (Datei `PoolFile.swift`); vor RF-36d.

### RF-36d · Tests laufen unter Windows; CI-Job `test-windows`
- **Priorität:** P1 · **Bereich:** Tests + CI
- **Soll:** Tests: POSIX-only-Fälle mit `#if !os(Windows)` und Windows-Gegenstück (`_putenv_s` in `TestEnvironment`, `file:///`-Adressen für `insteadOf`, Symlink- und Rechte-Tests ausgenommen; `testChildPath` mit `.exe`). CI: Job `test-windows` in `.github/workflows/ci.yml` (`windows-latest`, Aktion per SHA, **Swift 6.2 fest**, `timeout-minutes: 45`, `swift build`, `swift test`), zunächst `continue-on-error: true`.
- **Dateien:** `Tests/RelayboxCoreTests/*`, `.github/workflows/ci.yml`.
- **Tests:** unter Windows: Zeitgrenze beendet Kind **und Enkel** (`rbtestkind enkel`); `writeAtomically` gegen eine von einem zweiten Prozess offen gehaltene Datei (`rbtestkind` bekommt dafür `halte <Datei> <s>`).
- **Abnahme:** Windows-Job grün (mit Freigabe gepusht); macOS/Linux unverändert grün; die Liste der unter Windows übersprungenen Tests steht mit Begründung im Commit-Text.
- **Abhängigkeiten:** RF-36a – RF-36c.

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
  3. **Prüferwahl:** Eine Prüf-KI, die auf diesem Rechner nur als Skript-Verknüpfung (`.cmd`/`.bat`) vorliegt, kann keinen Auftrag annehmen – die Prüferwahl (heute in `Workflow.reviewAndMerge`, ab RF-49 `ReviewRun.chooseReviewer`) muss sie deshalb als **nicht einsetzbar** behandeln, statt sie zu wählen und dann am Start zu scheitern. Neue reine Funktion `AIRunner.canTakePrompt(_ tool: FoundTool, style:) -> Bool` (`.executable` → ja; `.script` im Windows-Stil → nein); die Liste „installiert“, aus der der Prüfer gewählt wird, enthält nur KIs mit `canTakePrompt`. Bleibt dadurch kein Prüfer: „Keine Prüf-KI eines anderen Herstellers kann hier einen Auftrag annehmen (<name> ist nur als Skript-Verknüpfung installiert).“ + die Installationszeile aus Punkt 1 (Exit 1; bei mehreren: Namen mit Komma). Gleiches gilt für die Wahl der Bau-/Plan-KI bei Befehlen mit Auftragstext: erst eine KI mit `.exe` nehmen, wenn die eingestellte nur als Skript da ist, **nicht** still ausweichen, sondern die Ablehnung aus Punkt 1 zeigen (die eingestellte Rolle gilt).
  4. Feste Suchordner unter Windows (nach `PATH`): `%USERPROFILE%\.local\bin`, `%LOCALAPPDATA%\agy\bin`, `%APPDATA%\npm`, `%LOCALAPPDATA%\Microsoft\WinGet\Links`, `%ProgramFiles%\Git\cmd`, `%ProgramFiles%\GitHub CLI`.
- **Dateien:** `AIRunner.swift`, `Platform/ProcessControl.swift`, `Sources/rb/WorkflowCommands.swift`.
- **Tests:** `launchDecision` auf allen Systemen (Skript + Text → Ablehnung mit dem Satz; Skript ohne Text → `cmd.exe /d /c`; Länge); Prüferwahl im Windows-Stil: gebaut mit claude, `codex` nur als `.cmd`, `agy` als `.exe` → gewählt wird agy; `codex` nur als `.cmd`, sonst keiner → der Satz „… kann hier einen Auftrag annehmen (codex ist nur als Skript-Verknüpfung installiert).“ Unter Windows-CI: Attrappe `claude.exe` (= `rbtestkind argumente`, kopiert) bekommt einen Auftrag mit `"`, `&`, `%PATH%`, `^`, Zeilenumbruch und Umlauten **unverändert als ein Argument**; Attrappe `codex.cmd` + Auftrag → Ablehnung, kein Start; `codex.cmd` ohne Auftrag → Start.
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
- **Soll:** `PoolFile.presence` Windows-Zweig: `GetFileAttributesW` (öffnet die Datei nicht); `FILE_ATTRIBUTE_RECALL_ON_DATA_ACCESS` (0x00400000), `FILE_ATTRIBUTE_RECALL_ON_OPEN` (0x00040000) oder `FILE_ATTRIBUTE_OFFLINE` (0x1000) → `.onlineOnly(.windowsCloud)`. Attribut-Abfrage einspritzbar. **`PoolFile.read` bekommt einen Windows-Zweig** (der POSIX-Zweig nutzt `O_NONBLOCK`/`O_CLOEXEC`, die es unter Windows nicht gibt): nach der Attribut-Prüfung öffnen mit `CreateFileW(Pfad, GENERIC_READ, FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE, nil, OPEN_EXISTING, FILE_FLAG_OPEN_NO_RECALL | FILE_FLAG_SEQUENTIAL_SCAN, nil)` – `FILE_FLAG_OPEN_NO_RECALL` verhindert, dass das Öffnen das Laden auslöst [aus der Microsoft-Doku, unbelegt → RF-35 (j)]; danach **am Handle noch einmal prüfen** (`GetFileInformationByHandle`, dieselben drei Attribute) wie die Deskriptor-Prüfung aus RF-2 – nicht lokal → `notLocal`, nie parsen; dann `ReadFile`-Schleife. `PoolFile.list` prüft den Ordner ebenso über `GetFileAttributesW`. Der Windows-Zweig von `rb pool laden` (RF-7, `cmd.exe /d /c type`) wird hier scharf geschaltet. Texte aus RF-4 (`windowsCloud`), „diesem Mac“ wird im Kern zu „diesem Rechner“, wo der Satz auch unter Windows erscheint.
- **Tests:** eingespritzte Attribute → `presence`; `PoolPresenceNotice` für `windowsCloud`; unter Windows-CI: Datei mit `FILE_ATTRIBUTE_OFFLINE` (per `SetFileAttributesW` gesetzt) → `read` meldet `notLocal`, ohne zu öffnen; gewöhnliche Datei wird byte-gleich gelesen, auch während ein zweiter Prozess sie zum Schreiben offen hält.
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
- **Soll:** Der Windows-Job baut `swift build -c release --product rb`, sammelt `rb.exe` und die Laufzeit-DLLs (Liste per `dumpbin /dependents`, rekursiv; aus dem Runtime-Ordner der Toolchain) in `Relaybox\`, legt `LICENSE` und `HINWEISE-Swift-Laufzeit.txt` (Apache 2.0 mit Runtime-Ausnahme) dazu, packt `rb-windows-x64.zip` und lädt es als Artefakt hoch. Rauchtest: in leeren Ordner entpacken, `PATH` auf `C:\Windows\System32` kürzen, `rb.exe --version` muss laufen. `scripts/install-windows.ps1`: lädt die ZIP der neuesten Fassung (oder `-Quelle <Pfad zur ZIP>`), entpackt nach `%LOCALAPPDATA%\Programs\Relaybox`, ruft `rb install`; mit `-AusQuelle` baut es lokal. Meldungen des Skripts auf Deutsch: „Relaybox <Fassung> ist installiert. Bitte ein neues Terminal öffnen und `rb pool` starten.“ `docs/release.md`: Windows-Schritt (ZIP aus dem CI-Lauf des Tags an das GitHub-Release hängen). `GitHubUpdater` unverändert.
- **Dateien:** `.github/workflows/ci.yml`, `scripts/install-windows.ps1` (neu), `docs/release.md`.
- **Abnahme:** Rauchtest grün; das Skript läuft in der CI gegen das Artefakt (`-Quelle`), danach `rb --version` in einer neuen Shell.
- **Abhängigkeiten:** RF-37 – RF-40.

### RF-45 · Doku und Regeln für Windows
- **Priorität:** P2 · **Bereich:** Doku
- **Soll:** README: Kopfzeile „macOS, Linux & Windows“; neuer Abschnitt „Windows (Terminal-Cockpit `rb`)“: „Voraussetzung: Windows 11 oder Windows 10 (22H2), `git` (Git for Windows) und mindestens eine KI-CLI. Optional: `gh` (GitHub CLI) für `rb archivieren`/`rb archiv`. Empfohlen: Windows Terminal. Installieren (PowerShell): `irm https://raw.githubusercontent.com/<Repo>/main/scripts/install-windows.ps1 | iex` – danach ein neues Terminal öffnen und `rb pool` starten. Wichtig: Den Pool-Ordner im Explorer auf „Immer auf diesem Gerät behalten“ stellen. Eine Windows-App gibt es nicht.“ Dazu: Git Bash zeigt kein Cockpit; `git config --global core.longpaths true`; KI-CLIs als `.exe` installieren (nicht per npm), sonst kann `rb` ihnen keinen Auftrag übergeben; wer WSL nutzt, nimmt das Linux-Programm; `rb.exe` ist nicht signiert (das Installationsskript umgeht die Browser-Warnung); Tabelle zu `rb install`; „Wo liegt was?“ um die Windows-Orte ergänzt (Konfiguration `%LOCALAPPDATA%\Relaybox\config`, Zustand und Backlog-Kopien `%LOCALAPPDATA%\Relaybox\state`, Projekte `%USERPROFILE%\Developer`); „Aus dem Quellcode bauen“ um Windows (`swift build -c release --product rb`, Swift 6.2). `AGENTS.md`: „macOS, Linux & Windows“, Abschnitt „Windows im Blick“ (Regeln aus den Festlegungen oben; lokal prüfbar nur über die reinen Funktionen, sonst CI oder Windows-VM), Struktur (`Platform/`, `PathStyle`, `WindowsConsoleInput`, `Terminal/`, `rbtestkind`).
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

### RF-70 · Stapel C veröffentlichen (mit Freigabe; erst nach RF-47)
- **Priorität:** P2 · **Bereich:** Release
- **Soll:** Version in `Version.swift` und `App/project.yml`; Text für `gh release create --notes-file`: „Neu: `rb` und das Cockpit laufen nativ unter Windows 10 (22H2) und 11 – Installation per PowerShell-Skript; eine Windows-App gibt es nicht“, „Projektpfade von Rechnern mit anderem Betriebssystem werden erkannt statt falsch geklont“, „Bekannt: `rb.exe` ist nicht signiert; KI-CLIs als `.exe` installieren, nicht per npm“; **Asset** `rb-windows-x64.zip` aus dem CI-Lauf des Tags an das Release hängen (Schritt in `docs/release.md`, RF-44) und nach dem Hochladen einmal mit `scripts/install-windows.ps1` gegen das veröffentlichte Release prüfen. RF-32 – RF-34 dürfen vorher in einer eigenen Fassung erscheinen (dann nur der Punkt zu den Projektpfaden). Notiz für die Hauptsitzung (Webseite): Plattformen „macOS, Linux & Windows“, Installationszeile für Windows, Hinweis „keine Windows-App“.
- **Abnahme:** `swift test` grün auf allen drei Systemen; Asset am Release-Entwurf; **Push, Tag und Release nur mit Freigabe – und nicht vor dem Protokoll aus RF-47.**
- **Abhängigkeiten:** RF-32 – RF-47.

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
LAEUFE_PRO_TAG="10"              # Obergrenze für begonnene Läufe je Kalendertag (0 = keine Grenze)
KOSTEN_MAX_USD=""                # optional, nur claude: Obergrenze je Lauf (--max-budget-usd)
GIT_NAME="Relaybox-Dienst bauserver"                      # Pflicht: Name an den Commits des Dienstes
GIT_EMAIL="bauserver@users.noreply.example"               # Pflicht: noreply-Adresse empfohlen, nie eine private
UNBELEGTE_KI="nein"
PROJEKT.wetterstation.AUSLIEFERN="./deploy.sh staging"     # Befehl nur hier, nie im Pool
```

Geheim und nie im Pool, Repo oder Protokoll: der **Zugangscode** der Web-Seite (Datei `zugangscode`, 0600, neben `dienst.conf`; wird erzeugt, nicht gewählt: 20 Zeichen aus `SystemRandomNumberGenerator`, mindestens 100 Bit), die **Anmeldungen der KI-CLIs und von `gh`** (gehören den CLIs selbst; `rb-dienst` liest, kopiert und speichert sie nie), **API-Schlüssel** (Umgebungsdatei des Dienstes). Der gestartete KI-Prozess bekommt eine bereinigte Umgebung (keine `RELAYBOX_DIENST_*`).

**Was das nicht leistet (steht so auch in `docs/dienst.md`):** Der KI-Prozess läuft als derselbe Benutzer wie der Dienst. Er kann `zugangscode`, `dienst.conf`, die Anmeldungen der KI-CLIs und das `gh`-Token **lesen**; „pushe nicht“ ist nur ein Satz im Auftrag, und das Token kann auch auf den Standardzweig hochladen. Eine bereinigte Umgebung hilft nicht gegen Dateizugriff. Deshalb gehören zur Einrichtung: eigener Container ohne weitere Geheimnisse; Token nur für die erlaubten Repos und nur mit den nötigen Rechten; **Standardzweig auf dem Server schützen** (kein direktes Hochladen, Übernehmen nur über einen Vorschlag); `dienst.conf` und `zugangscode` 0600, ihr Ordner 0700 (`rb-dienst pruefen` meldet Abweichungen); Zugangscode nach einem Verdacht neu erzeugen (macht alle Sitzungen ungültig).

Daten beim Projekt (klein; liegen unter `TaskPool.projectRoot` – also im Pool oder, bei gemeinsamem Backlog, auf dem Backlog-Zweig) und im Pool:

```
<Projektwurzel>/dienst.json                              Erlaubnis + Einstellungen – schreiben rb, App, Web-Seite
<Projektwurzel>/dienst-laeufe/<VorhabenID>.<Dienst>.json Belegung/Lauf – schreibt nur dieser Dienst
<Pool>/dienst/<Dienst>/status.json                       Lebenszeichen – schreibt nur dieser Dienst
```

`dienst.json`: `{ "version": 1, "dienste": { "bauserver": { "erlaubt": true, "von": "<Rechner>", "am": "<ISO-Zeit>", "ausliefern": false } }, "bauen": "claude", "pruefen": "codex", "ziel": "vorschlag" }` – `bauen`/`pruefen` leer → `organize.json › cli`; `ziel`: `vorschlag` (Zweig + Vorschlag zum Übernehmen) oder `zweig`; `ausliefern` ist nur der Schalter. Tolerant lesen, unbekannte Schlüssel beim Schreiben behalten.
Lauf-Datei: `{ "lauf": "20261216-201502-V-12", "phase": "bauen", "seit": "…", "lebenszeichen": "…", "zweig": "relaybox/dienst/V-12", "bauKI": "claude", "pruefKI": "codex", "runde": 0, "versuch": 1 }`; Phasen `wartet`, `vorbereiten`, `bauen`, `pruefen`, `hochladen`, `ausliefern`; nach dem Ende gelöscht. Liegt die Projektwurzel auf dem Backlog-Zweig (gemeinsames Backlog), wird die Lauf-Datei **nur bei einem Phasenwechsel** geschrieben und `lebenszeichen` bleibt auf dem Stand des Wechsels – sonst bekäme der Zweig alle paar Minuten einen Commit (RF-66).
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
| `[dienst:pause:<Dienst>] Heute sind schon <n> Läufe gelaufen – weiter geht es morgen.` | Dienst | „<Dienst>: Heute sind schon <n> Läufe gelaufen – weiter geht es morgen.“ (Zustand bleibt „freigegeben“) |
| `[dienst:abgebrochen:<Dienst>] Bauen abgebrochen. Der Zwischenstand ist gesichert.` | Dienst | „Bauen abgebrochen“ |

Die Stufe bleibt dreistufig: Freigabe ändert sie nicht; beim Start setzt der Dienst „Bauen“. Nach bestandener Prüfung bleibt das Vorhaben in „Bauen“ mit „geprüft ✓“ – „Fertig“ setzt ein Mensch.

Bau-Aufrufe der KI-CLIs ohne Rückfragen (aus `--help` und Hersteller-Doku; **keiner im echten Lauf belegt** → RF-67):

| KI | Aufruf | Grenzen |
|---|---|---|
| `claude` | `claude -p <Auftrag> --setting-sources user --strict-mcp-config --permission-mode acceptEdits --allowedTools Bash,Read,Edit,Write --permission-prompts none --output-format json` (+ `--max-budget-usd <n>`, wenn `KOSTEN_MAX_USD` gesetzt ist) | Auftrag vor `--allowedTools` (wie heute). `--setting-sources user` lädt keine Projekt- und lokalen Einstellungen (dort stehen Hooks), `--strict-mcp-config` ohne `--mcp-config` keine MCP-Server aus dem Repo – beide Schalter und `--max-budget-usd` (nur im Druckmodus) stehen in `claude --help` 2.1.349; ob damit wirklich kein Hook aus dem Repo läuft, klärt RF-67. `--bare` (überspringt Hooks ganz) wird nicht fest eingebaut: Es kann eine Anmeldung per API-Schlüssel verlangen – ebenfalls RF-67. Fehlende Anmeldung kann als Ergebnis auf stdout stehen. Die genaue Schalterliste beim Umsetzen gegen `claude --help` der installierten Fassung prüfen. |
| `codex` | `codex exec -s workspace-write -C <Ordner> -o <Datei> <Auftrag>` | Standard ist nur lesen; `--full-auto` gibt es nicht mehr; braucht ein Git-Repo. Ob die Sandbox im unprivilegierten Container startet: unbelegt. |
| `agy` | `agy --mode accept-edits --print-timeout <Dauer> --output-format json -p <Auftrag>` | Nicht erlaubte Aktionen werden still abgelehnt, Exit 0. In einem Ordner, den `agy` nicht kennt, arbeitet es woanders (RB-116) → fester Arbeitsordner je Projekt, `ORDNER:`-Abgleich. Ob die Anmeldung ohne Schlüsselbund im Container hält: unbelegt. |
| `copilot` | – | gesperrt: „GitHub Copilot kann der Dienst nicht einsetzen – der Hersteller des Modells ist nicht erkennbar.“ |

Anmelden im Container (`rb-dienst anmelden`): `claude auth login` (oder `claude setup-token` → `CLAUDE_CODE_OAUTH_TOKEN`, oder `ANTHROPIC_API_KEY`), `codex login --device-auth` (oder API-Schlüssel), `agy login --no-browser` (oder `GEMINI_API_KEY` mit `"modelProvider": "gemini"`), `gh auth login` (oder `GH_TOKEN`, feingranular nur für die erlaubten Repos). Status ohne Auftrag: `claude auth status`, `codex login status`, `agy login --status`, `gh auth status`.

### RF-48 · Grundsatz und Doku-Gerüst: Dienst als getrenntes, freiwilliges Programm
- **Priorität:** P1 · **Bereich:** Doku
- **Ist-Zustand:** `AGENTS.md:7-8` und README (Leitsätze, Zeile 10: „Kein autonomes Hintergrund-Bauen: Du steuerst deine KI-Sitzungen selbst …“; Zeile 202 unter der Tastentabelle: „KI-Sitzungen starten nur auf Tastendruck – Relaybox baut nie von selbst.“) verbieten Hintergrund-Bauen und zentrale Server ohne Ausnahme.
- **Soll:** Neuer Wortlaut: „**Kein Hintergrund-Bauen in `rb` und der App:** Beide starten KI-Sitzungen nur auf deine Auslösung und im Vordergrund. Selbstständiges Bauen gibt es nur mit dem getrennten, freiwilligen Programm `rb-dienst` auf einem Server deiner Wahl – und nur für Projekte, die es ausdrücklich erlauben. `rb` und die App zeigen dessen Zustand, mehr nicht.“ und „**Null Rechner-Kopplung:** … Auch der Relaybox-Dienst ist nur ein weiterer Rechner am Pool; die Rechner sprechen nicht miteinander.“ README Zeile 10 bekommt denselben Wortlaut in Du-Form; README Zeile 202 wird: „KI-Sitzungen starten in `rb` und der App nur auf Tastendruck – beide bauen nie von selbst. (Selbstständiges Bauen gibt es nur mit dem freiwilligen Relaybox-Dienst, siehe docs/dienst.md.)“ `AGENTS.md` bekommt zusätzlich die Pflichtregel „`rb` und die Mac-App importieren nie `RelayboxDienst` und starten nie einen Bau ohne Auslösung des Nutzers“ (die Struktur-Zeilen folgen in RF-65, wenn es die Ziele gibt). Neues `docs/dienst.md` als Gerüst (Was ist der Dienst · Sicherheit · Einrichten · Anmelden · Betrieb · Störungen), gefüllt in RF-65.
- **Abnahme:** beide Dateien nennen die Ausnahme; `grep -n 'nie von selbst\|Hintergrund-Bauen' README.md AGENTS.md` zeigt keine Stelle mehr ohne sie; `grep -En '[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+|\.local\b' docs/dienst.md` findet nur die dokumentierten Beispielbereiche.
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
- **Soll:** `NoteKind`-Fälle für die Marker der Tabelle oben mit `displayText`; `DienstMarker.release(dienst:)`, `.withdraw`, `.stop` … als Fabrikfunktionen. Reine Funktion `DienstState.of(_ item: WorkItem) -> .keine | .freigegeben(dienst) | .baut(dienst) | .fertig(dienst, adresse: String?) | .fehler(dienst, text) | .abgebrochen(dienst)` – der jüngste `dienst`-Marker entscheidet; `stopp` nach `start` bleibt `.baut` mit `stopRequested == true`; `pause` nach `freigabe` bleibt `.freigegeben` (mit `pausedNote`, für die Anzeige „wartet bis morgen“). Dienstnamen über `PoolPath.isSafeComponent` und `sanitizedMachineName`.
- **Tests:** Marker ↔ `NoteKind` ↔ `displayText`; `DienstState.of` für alle Reihenfolgen (auch `freigabe` → `pause` → weiter `.freigegeben`), mehrere Dienste; ein Vorhaben mit Markern durch den Decoder der 1.0.1 (Kopie der alten Struktur im Test) und zurück → Notizen erhalten.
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
- **Soll:** `enum AIMode { interactive, answer(allowCommands: Bool), build(folder: String, timeout: TimeInterval, resultFile: URL?) }`; `arguments(for:prompt:mode:)` liefert für `.build` die Aufrufe der Tabelle oben (für `claude` mit `--setting-sources user --strict-mcp-config`; `.build` bekommt dafür `maxBudgetUSD: Double?` → `--max-budget-usd`); die bisherige Signatur bleibt als Hülle. `AIRunner.unattendedBuildProblem(_ drive:) -> String?` (Copilot → der Satz oben). `AIRunner.isBuildVerified(_ drive:) -> Bool` – Tabelle im Code, anfangs überall `false` (RF-67 setzt sie). Für die Prüfung im Dienst bekommt `codex` zusätzlich `-s workspace-write`.
- **Tests:** Argumentlisten je KI (claude: enthält `--setting-sources`, `user`, `--strict-mcp-config`, kein `--mcp-config`; mit Budget `--max-budget-usd 5`); ein Auftrag, der mit `-` beginnt, wird nicht als Schalter gelesen; bestehende Aufrufe unverändert. Ein Test liest alle Quelltexte unter `Sources/rb` und `App/Mac` und stellt sicher, dass `.build(` dort nicht vorkommt.
- **Abhängigkeiten:** keine.

### RF-55 · `GitHubCLI.createPullRequest`
- **Priorität:** P2 · **Bereich:** Kern
- **Soll:** `GitHubCLI.createPullRequest(slug:head:base:title:body:) -> Result<String, GitHubProblem>` über `gh pr create --repo <slug> --head <Zweig> --base <Basis> --title … --body-file -` (Rumpf über stdin); liefert die Adresse; „gibt es schon“ → vorhandene Adresse über `gh pr view <Zweig> --json url`. `FakeGitHub` erweitern.
- **Tests:** Erfolg; schon vorhanden; nicht angemeldet → `appMessage` ohne `gh`-Wörter.
- **Abhängigkeiten:** RF-33.

### RF-56 · Paketziele, Konfiguration, `einrichten`/`anmelden`/`pruefen`/`status`
- **Priorität:** P1 · **Bereich:** Dienst
- **Soll:** Ziele wie oben (unter Windows per `#if !os(Windows)` im Manifest ausgenommen). `DienstConfig` (lesen/schreiben, Prüfungen). Befehle, alle Deutsch, `--help` je Befehl, Exit-Codes wie `rb`:
  - `rb-dienst einrichten` – fragt Name, Pool, Daten-Ordner, Projekte sowie **Name und E-Mail für die Commits des Dienstes** (`GIT_NAME`, `GIT_EMAIL`; Vorschlag „Relaybox-Dienst <Name>“, Hinweis: „Nimm die noreply-Adresse deines Kontos beim Git-Server, keine private Adresse.“); legt `dienst.conf` mit 0600 und den Ordner mit 0700 an; erzeugt den Zugangscode und zeigt ihn einmal: „Zugangscode für die Web-Seite (nur jetzt sichtbar): …“
  - `rb-dienst anmelden [claude|codex|agy|gh]` – startet die **eigene** Anmeldung der CLI im Terminal und zeigt danach den Stand.
  - `rb-dienst pruefen` – Selbsttest ohne KI-Auftrag: Pool lesbar/schreibbar, `git` da, je CLI installiert/angemeldet/Fassung, erlaubte Projekte (beide Seiten), Klon-Zugriff (`git ls-remote`, Zeitgrenze). Zeilen `✓`/`✗` mit einem Satz. Dazu die Sicherheits- und git-Zeilen: `✗ dienst.conf ist für andere lesbar (Rechte <xxx>, erwartet 600). Beheben: chmod 600 <Pfad>` · ebenso `zugangscode` (600) und der Ordner (700) · `✗ Für die Commits des Dienstes fehlt GIT_NAME oder GIT_EMAIL (rb-dienst einrichten).` · je Projekt **Hochlade-Probe** `git push --dry-run origin HEAD:refs/heads/relaybox/dienst/probe` im Arbeitsklon bzw. einem Wegwerf-Klon (Zeitgrenze; legt nichts an): `✓ wetterstation: Hochladen ist erlaubt` / `✗ wetterstation: Der Server nimmt Zweige des Dienstes nicht an (<Grund>).` · `! wetterstation: Ob der Standardzweig geschützt ist, kann der Dienst nicht sehen – bitte am Server prüfen.` · letzte abgelehnte Absender-Adresse der Web-Seite (RF-61): `! Zuletzt abgewiesen: 172.18.0.1 (nicht in ERLAUBTE_NETZE)`.
  - `rb-dienst zugangscode neu` – schreibt einen neuen Code und zeigt ihn einmal; **alle Sitzungen der Web-Seite werden ungültig**: Der laufende Dienst merkt sich die Kennung der Code-Datei (Änderungszeit + Länge + Prüfsumme) und verwirft bei jeder Anfrage alle Sitzungen, sobald sie sich geändert hat. Der Code und der Rumpf von `POST /anmelden` erscheinen nie in einem Protokoll.
  - `rb-dienst status` · `rb-dienst start` (Dauerlauf im Vordergrund; hier zunächst nur Lebenszeichen und Sperre) · `rb-dienst --version`.
  - Start ohne `NAME`: „Der Relaybox-Dienst braucht einen Namen. Einrichten: rb-dienst einrichten“. Läuft unter dem Namen schon eine andere Instanz (Lebenszeichen jünger als 15 Minuten mit anderer Kennung aus `DATEN/instanz`): „Unter dem Namen „bauserver“ läuft schon ein Relaybox-Dienst. Bitte einen anderen Namen wählen.“ Lokal `flock` auf `DATEN/dienst.lock`.
  - `scripts/install-linux.sh --dienst` baut zusätzlich `--product rb-dienst` (ohne den Schalter weiter nur `--product rb`, RF-33). CI (Linux-Job): `swift build -c release --static-swift-stdlib --product rb-dienst`, `rb-dienst --version`, dieselbe `ldd`-Prüfung wie für `rb`.
- **Dateien:** `Package.swift`, `Sources/RelayboxDienst/*` (neu), `Sources/rb-dienst/main.swift` (neu), `Tests/RelayboxDienstTests/*` (neu), `scripts/install-linux.sh`, `.github/workflows/ci.yml`.
- **Tests:** Konfiguration (Pflichtfelder, `RELAYBOX_DIENST_CONFIG` relativ → unbrauchbar); Zugangscode-Erzeugung (Länge, Zeichenvorrat, Datei 0600); `pruefen` meldet eine `dienst.conf` mit 0644 und fehlendes `GIT_NAME`; Hochlade-Probe gegen ein Bare-Repo mit ablehnendem `update`-Haken → `✗` mit Grund, gegen ein offenes → `✓`, danach kein neuer Zweig im Bare-Repo; Namens-Sperre mit einstellbarer Uhr; ein Test liest `Package.swift` und prüft, dass Ziel `rb` nur `RelayboxCore` als Abhängigkeit hat.
- **Abnahme:** `rb-dienst --version`; `rb-dienst pruefen` mit Attrappen auf Temp-Ordnern; `ldd` sauber; App-Build unverändert (kein `rb-dienst` im Paket der App).
- **Abhängigkeiten:** RF-51, RF-52.

### RF-57 · Belegung und Auftragsliste
- **Priorität:** P1 · **Bereich:** Dienst
- **Soll:** `DienstQueue.next(now:) -> Claim?`: alle Projekte aus `PROJEKTE`, die den Dienst in `dienst.json` erlauben; Vorhaben mit `DienstState == .freigegeben(<eigener Name>)`, älteste Freigabe zuerst; ein Lauf zur selben Zeit. **Tagesgrenze:** Sind heute (Ortszeit des Servers, Zähler im Lauf-Tagebuch unter `DATEN`) schon `LAEUFE_PRO_TAG` Läufe begonnen worden, belegt der Dienst nichts mehr und schreibt an das nächste wartende Vorhaben **einmal** `[dienst:pause:<Dienst>] Heute sind schon <n> Läufe gelaufen – weiter geht es morgen.` (eigener Marker statt `[dienst:fehler]`: Die Freigabe bleibt bestehen, `DienstState` bleibt `.freigegeben`, und am nächsten Tag wird ohne neue Freigabe gebaut; Nachbesser-Runden zählen nicht als eigener Lauf). Belegen: Lauf-Datei mit Phase `wartet` schreiben, `SETZZEIT_SEK` abwarten (Uhr einspritzbar), neu lesen: liegt die Belegung eines anderen Dienstes vor, ein jüngerer `[entwickelt-mit:…]`-Marker eines anderen Rechners oder `[dienst:zurueck]` → zurückziehen (Datei löschen, kein Marker). Sonst `[dienst:start]` + `[entwickelt-mit:<ki>]` in **einem** `TaskPool.update`. Bei gemeinsamem Backlog zusätzlich `SharedBacklog.sync` vor und nach dem Belegen; ein abgelehnter Push heißt „jemand war schneller“ → neu holen, neu entscheiden (die Setzzeit entfällt dort). Fehlt eine der beiden Erlaubnis-Seiten, rührt der Dienst das Projekt nicht an – auch nicht zum Klonen.
- **Tests (`RelayboxDienstTests`, Temp-Pool, einstellbare Uhr):** zwei Dienste, Freigabe für einen → nur der baut; Mensch startet in der Setzzeit → Rückzug; Freigabe zurückgenommen → Rückzug; Projekt nur einseitig erlaubt → nichts; Reihenfolge; `LAEUFE_PRO_TAG=2`: drei Freigaben → zwei Läufe, am dritten genau ein Marker (auch nach zehn Durchgängen), nach Tageswechsel der Uhr wird es gebaut; `0` → keine Grenze.
- **Abhängigkeiten:** RF-56; RF-19 für den Backlog-Zweig.

### RF-58a · Bau-Lauf (`DienstRun`): vorbereiten und bauen
- **Priorität:** P1 · **Bereich:** Dienst
- **Soll:** Zustandsautomat mit austauschbaren Runnern (git, KI, gh), Lauf-Tagebuch `DATEN/protokolle/<Projekt>/<Lauf>/lauf.json`; diese Karte baut die Phasen bis zum fertigen lokalen Commit und endet vorläufig mit einem lokalen Zweig (Prüfen und Hochladen folgen in RF-58b/c).
  1. **Vorbereiten:** Klon je Projekt unter `DATEN/arbeit/<Projekt>/` (ein fester Ordner je Projekt); im Klon lokal `user.name`/`user.email` aus `GIT_NAME`/`GIT_EMAIL` setzen (fehlen sie: kein Lauf, `[dienst:fehler] Auf „<Dienst>“ fehlen Name und E-Mail für Commits (rb-dienst einrichten).`); `git fetch`; Basis = Standardzweig von `origin`; neuer Zweig `relaybox/dienst/<V-Nr>` (bei Wiederholung `…-2`). Ist der Arbeitsordner nicht sauber → Stand retten, dann hart auf die Basis setzen: erst `GitSync.park` unter dem Dienstnamen (eigene Refs `refs/relaybox/<Dienst>/…`); **lehnt der Server das ab oder ist er nicht erreichbar** (eigene Refs sind auf TFS/Azure DevOps Server unbelegt, RF-31), bleibt die Rettung als **lokaler Zweig** `relaybox/dienst/rettung-<JJJJMMTT-HHMMSS>` im Arbeitsklon (ein Commit mit allem, auch Unversioniertem) und der Marker nennt ihn: `[dienst:fehler:<Dienst>] Im Arbeitsordner lag ein alter Zwischenstand; er liegt auf dem Server unter dem lokalen Zweig relaybox/dienst/rettung-… (nicht hochgeladen).` – der Lauf geht danach weiter. Erst wenn auch der lokale Commit scheitert, wird **nicht** zurückgesetzt und der Lauf endet mit einem Fehler-Marker. Lokale Rettungs-Zweige älter als 30 Tage räumt der Dienst weg. `syncBacklogFile` + Ausschluss wie gewohnt.
  2. **Bauen:** Bau-KI = `dienst.json › bauen`, sonst `organize.json › cli`; nicht installiert/angemeldet, gesperrt oder unbelegt (ohne `UNBELEGTE_KI="ja"`) → `[dienst:fehler] <KI-Label> ist auf „<Dienst>“ nicht einsatzbereit: <Grund>.` Auftrag `BuildPrompt.text(…, unattended: true)` über `Shell.runLogged` (`bauen.log`) mit `AIMode.build` (für `claude` ohne Einstellungen aus dem Repo, mit `KOSTEN_MAX_USD`). Danach selbst prüfen, nie nur den Exit-Code: `ORDNER` passt (`sameFolder`); es gibt Commits vor der Basis oder geänderte Dateien (diese als `<V-Nr>: <Titel>` über `stageAllExceptBacklog` committen). Nichts geändert → `[dienst:fehler] Die KI hat nichts geändert.` Falscher Ordner → `[dienst:fehler] Die KI hat in einem anderen Ordner gearbeitet (<Ordner>).` Kostengrenze erreicht (claude meldet es im JSON-Ergebnis) → `[dienst:fehler] Die Kostengrenze von <n> USD wurde erreicht. Der Zwischenstand ist gesichert.`
- **Dateien:** `Sources/RelayboxDienst/DienstRun.swift`, `DienstJournal.swift` (neu), `Tests/RelayboxDienstTests/DienstRunTests.swift` (neu).
- **Tests (Attrappen `claude`/`codex` als Skripte, echtes git gegen ein lokales Bare-Repo):** Lauf bis zum lokalen Commit; die Commits tragen `GIT_NAME`/`GIT_EMAIL` (auch bei leerer globaler git-Konfiguration: `GIT_CONFIG_GLOBAL` auf leere Datei); nichts geändert; falscher `ORDNER`; Exit 0 ohne Änderung (agy-Fall); unsauberer Arbeitsordner + Bare-Repo mit Haken, der `refs/relaybox/*` ablehnt → lokaler Rettungs-Zweig mit allen Dateien, Marker nennt ihn, Lauf geht weiter; unsauberer Ordner + offenes Bare-Repo → geparkter Ref.
- **Abhängigkeiten:** RF-50, RF-53 – RF-57.

### RF-58b · Bau-Lauf: prüfen und nachbessern
- **Priorität:** P1 · **Bereich:** Dienst
- **Soll:**
  3. **Prüfen:** `ReviewRun` (`pruefen.log`); Prüfer über `chooseReviewer` (nur einsatzbereite, angemeldete KIs eines anderen Herstellers). Kein zulässiger/einsatzbereiter Prüfer → der Lauf geht mit „ungeprüft“ weiter zum Hochladen: `[ungeprueft] …` + `[dienst:fehler] Keine Prüf-KI eines anderen Herstellers einsatzbereit.` – kein Vorschlag, kein Ausliefern.
  4. **Zurückgegeben:** bis `NACHBESSERN` Runden mit `reviewFeedback`, neuem `[entwickelt-mit]`-Marker, erneuter Prüfung; danach Ende mit `[pruefung:zurueck:…]`, der Zweig wird trotzdem hochgeladen.
- **Dateien:** `DienstRun.swift`, `DienstRunTests.swift`.
- **Tests:** bestanden → `reviewBadge == .passed`, Stufe „Bauen“; zurück + Nachbessern (zweite Runde besteht / besteht nicht); keine Prüf-KI; Prüf-KI stürzt ab (`notRun`) → „ungeprüft“, nicht „zurückgegeben“; Notizen in der erwarteten Reihenfolge.
- **Abhängigkeiten:** RF-49, RF-58a.

### RF-58c · Bau-Lauf: hochladen, Vorschlag zum Übernehmen, Protokolle schwärzen
- **Priorität:** P1 · **Bereich:** Dienst
- **Soll:**
  5. **Hochladen:** `git push origin <Zweig>` (nie `--force`, nie auf den Standardzweig – der Dienst prüft vor dem Push, dass das Ziel mit `relaybox/dienst/` beginnt). Vorschlag zum Übernehmen nur, wenn `ziel == vorschlag`, `GitHubSlug.parse` trifft, `gh` bereit ist und die Prüfung bestanden ist → `createPullRequest` (Titel `<V-Nr>: <Titel>`, Rumpf: Beschreibung, Kriterien, Prüf-Zusammenfassung). Sonst nur der Zweig (für TFS/Azure DevOps Server genügt das). Der Dienst übernimmt nie selbst.
  6. **Abschluss:** `[dienst:fertig:…]`, Lauf-Datei löschen, Status schreiben, Arbeitsordner auf die Basis. Kann ein Ergebnis nicht in den Pool geschrieben werden (nicht lesbar, umgezogen), bleibt es im Lauf-Tagebuch und wird beim nächsten Durchgang nachgetragen.
  - `LogRedaction.clean`: vor der Anzeige oder Ablage von Protokoll-Auszügen bekannte Schlüsselmuster schwärzen (`sk-…`, `sk-ant-…`, `ghp_…`, `github_pat_…`, `AIza…`, Werte der eigenen Umgebungsvariablen und der Umgebungsdatei, der Zugangscode), Steuerzeichen entfernen. Protokolle nie im Pool; Aufräumen: älter als 30 Tage oder mehr als 500 MB.
- **Dateien:** `DienstRun.swift`, `LogRedaction.swift` (neu), `DienstRunTests.swift`.
- **Tests:** vollständiger Lauf mit Attrappen (`claude`/`codex`/`gh`): Zweig im Bare-Repo, PR-Aufruf protokolliert, `[dienst:fertig]` mit Adresse; Push abgelehnt → Fehler-Marker mit Grund, Zweig bleibt lokal; ungeprüft/zurückgegeben → Zweig hochgeladen, kein PR-Aufruf; Pool mit `UMGEZOGEN.json` → Ergebnis im Tagebuch, beim nächsten Durchgang nachgetragen; Ziel außerhalb von `relaybox/dienst/` wird nie gepusht; `LogRedaction` (alle Muster, Zugangscode, Steuerzeichen).
- **Abhängigkeiten:** RF-55, RF-58b.

### RF-59 · Abbrechen, Zeitgrenzen, Neustart-Erholung
- **Priorität:** P1 · **Bereich:** Dienst
- **Soll:** Zeitgrenzen aus der Konfiguration; überschritten → `[dienst:fehler] Das Bauen hat länger als 60 Minuten gedauert und wurde beendet. Der Zwischenstand ist gesichert.` **Abbrechen:** Der Dienst liest das Vorhaben auch während eines Laufs alle 30 s; bei `[dienst:stopp:<Name>]` (oder Knopf der Web-Seite) `Shell.cancel(group:)`, Zwischenstand sichern (`GitSync.park` unter dem Dienstnamen, mit demselben Ausweich auf einen lokalen Zweig `relaybox/dienst/rettung-<Zeit>` wie in RF-58a – der Marker nennt, wo der Stand liegt), `[dienst:abgebrochen]`, Lauf-Datei weg. **`SIGTERM` an den Dienst:** laufende KI abbrechen, Zwischenstand parken, Lauf-Datei auf `wartet`, `versuch` + 1. **Start nach Absturz:** Lauf in `bauen`/`pruefen` wird nicht mittendrin fortgesetzt – Zwischenstand parken, einmal neu von vorn (`versuch` 2); scheitert auch der: `[dienst:fehler] Der Bau wurde zweimal unterbrochen. Der Zwischenstand ist gesichert.` und keine Wiederholung ohne neue Freigabe. Phase `hochladen` ist wiederholbar; `ausliefern` wird **nie** von selbst wiederholt (`[dienst:ausliefern-fehler] Das Ausliefern wurde unterbrochen und nicht wiederholt.`). **Abgelaufene Anmeldung:** vor jedem Lauf prüfen; fehlt sie → `[dienst:fehler] <KI-Label> ist auf „<Dienst>“ nicht mehr angemeldet.`, kein Lauf. **Pool nicht erreichbar:** kein neuer Lauf.
- **Tests:** je Phase ein Neustart mit vorbereitetem Lauf-Tagebuch; Stopp-Marker mitten im Bau (Attrappe, die schläft) → geparkter Ref im Bare-Repo, Marker; Zeitgrenze; `SIGTERM` an einen echten `rb-dienst start` mit Attrappen → geparkter Stand, Exit 0.
- **Abhängigkeiten:** RF-58.

### RF-60 · Ausliefern (lokaler Befehl, Schalter im Projekt)
- **Priorität:** P2 · **Bereich:** Dienst
- **Soll:** Nur wenn (a) `dienst.json` für diesen Dienst `ausliefern: true` hat, (b) lokal `PROJEKT.<Name>.AUSLIEFERN` steht und (c) die Prüfung bestanden ist: Befehl über `/bin/sh -c` im Arbeitsordner (auf dem geprüften Zweig), über `Shell.runLogged` mit **festgelegter Umgebung** (`replaceEnvironment: true`): die Umgebung des Dienstes samt seiner Umgebungsdatei (dort stehen die Zugänge fürs Ausliefern), **ohne** alle `RELAYBOX_DIENST_*`-Variablen, plus `RELAYBOX_PROJEKT`, `RELAYBOX_VORHABEN`, `RELAYBOX_ZWEIG`, `RELAYBOX_COMMIT`; der Befehl sieht damit auch die API-Schlüssel der KI-CLIs, wenn sie in derselben Umgebungsdatei stehen – `docs/dienst.md` sagt das und empfiehlt, im Befehl nur das Nötige weiterzugeben; Lauf (`ausliefern.log`) mit Zeitgrenze. Ergebnis: `[dienst:ausgeliefert:<Dienst>] Ausgeliefert vom Zweig <Name> (noch nicht übernommen).` bzw. `[dienst:ausliefern-fehler:<Dienst>] Der Befehl endete mit Code <n>.` Ein Fehlschlag macht den Bau nicht ungeschehen. Schalter an, aber kein lokaler Befehl: `[dienst:fehler] Ausliefern ist für <Projekt> eingeschaltet, aber auf „<Dienst>“ ist kein Befehl hinterlegt.`
- **Tests:** ein Befehl in einer präparierten `dienst.json` wird nie ausgeführt (Markerdatei entsteht nicht); kein Ausliefern ohne bestandene Prüfung; keine Wiederholung nach Neustart; die vier `RELAYBOX_*`-Werte kommen an, `RELAYBOX_DIENST_CONFIG` kommt **nicht** an, eine Variable aus der Umgebungsdatei kommt an.
- **Abhängigkeiten:** RF-59.

### RF-61 · HTTP-Server und Schutz (Zugangscode, Sitzung, CSRF, Netz-Liste)
- **Priorität:** P1 · **Bereich:** Dienst
- **Soll:** Eigener HTTP/1.1-Server (POSIX-Sockets, ein Thread je Verbindung, höchstens 16 gleichzeitig): Kopf höchstens 16 KB, Rumpf höchstens 256 KB, 10 s Lese-Zeitgrenze, immer `Connection: close`, nur `GET`/`POST` (sonst 405); weil ein Proxy davor sitzen kann (`tailscale serve`): `Transfer-Encoding` in der Anfrage → 400, mehrfaches oder widersprüchliches `Content-Length` → 400, `POST` ohne `Content-Length` → 411 (kein Schmuggeln von Anfragen); `SIGPIPE` ignorieren, unter Glibc `Int32(SOCK_STREAM.rawValue)`, keine C-Globalen. Parser rein: `HTTPRequest.parse(Data) -> Result<HTTPRequest, HTTPParseError>`; Routen rein: `DienstWeb.handle(_ request:from peer: String, now:) -> HTTPResponse`. Schutz in dieser Reihenfolge:
  1. Lauscht nur auf `127.0.0.1`, außer `LAUSCHT_UEBERALL="ja"`.
  2. Absender-Adresse muss in `ERLAUBTE_NETZE` liegen (CIDR, IPv4 und IPv6), sonst 403; `X-Forwarded-For` wird nicht ausgewertet. **Grenzen dieser Prüfung** (in `docs/dienst.md` beschrieben): Hinter Docker mit Benutzer-Proxy, rootless Docker oder Docker Desktop ist der Absender die Adresse der Brücke (172.x) – mit der Vorgabe bekäme dann **jeder** 403; dafür trägt man das Brücken-Netz ein (z. B. `172.16.0.0/12`) und veröffentlicht den Port nur auf der VPN-Adresse. Hinter `tailscale serve` ist jeder Absender 127.0.0.1 – die Liste prüft dort nichts, der Schutz sind Tailscale und der Zugangscode. Jede abgewiesene Adresse wird **einmal je Adresse** protokolliert („Abgewiesen: 172.18.0.1 ist nicht in ERLAUBTE_NETZE“) und die letzte in `rb-dienst pruefen` und auf der Seite `/dienst` gezeigt – sonst sucht man den Fehler blind.
  3. `Host` muss zu `ADRESSE`, `localhost` oder der Lausch-Adresse passen, sonst 421.
  4. Zugangscode → Sitzung: 32 zufällige Byte als Cookie `rbd=…; HttpOnly; SameSite=Strict; Path=/` (+ `Secure` bei `https://`); Sitzungen nur im Speicher, 12 Stunden; Vergleich in konstanter Zeit; nach 5 falschen Versuchen 30 s Pause, verdoppelnd bis 15 Minuten (insgesamt, nicht je Adresse). Ändert sich die Datei `zugangscode` (`rb-dienst zugangscode neu`), sind **alle Sitzungen sofort ungültig**. Der Zugangscode und der Rumpf von `POST /anmelden` werden nie protokolliert – das Zugriffsprotokoll enthält nur Zeit, Methode, Pfad ohne Abfrage-Teil, Status und Absender.
  5. CSRF: verstecktes Feld `csrf` je Sitzung in jedem Formular **und** `Origin`/`Referer` passt zu `ADRESSE`; Zustandsänderungen nur per `POST`.
  6. Kopfzeilen: `Content-Security-Policy: default-src 'none'; style-src 'unsafe-inline'; form-action 'self'; frame-ancestors 'none'`, `X-Content-Type-Options: nosniff`, `Referrer-Policy: no-referrer`, `Cache-Control: no-store`.
  7. Kein JavaScript, keine fremden Dateien; jeder Text aus Pool oder Repo wird HTML-maskiert (`HTML.escape`).
- **Tests:** Parser (zu großer Kopf, kaputte Zeile, fehlende Länge → 411, `Transfer-Encoding: chunked` → 400, zwei `Content-Length` → 400, Rumpf zu groß); nach Austausch der Code-Datei ist eine vorher gültige Sitzung ungültig (Weiterleitung nach `/anmelden`); nach einer Anmeldung mit richtigem und einer mit falschem Code enthält das gesamte Protokoll (Zugriff, stderr) weder Code noch Rumpf; abgewiesene Adresse erscheint genau einmal im Protokoll und in `pruefen`; Routen ohne Socket: ohne Sitzung → Weiterleitung nach `/anmelden`, falscher `Host` → 421, fremdes Netz → 403, fehlendes/falsches `csrf` → 403, fremder `Origin` → 403, Sperre nach Fehlversuchen (einstellbare Uhr), CIDR-Prüfung; ein Test mit echtem Socket auf `127.0.0.1:0`.
- **Abnahme:** Dienst mit Attrappen auf Temp-Ordnern: `curl -i http://127.0.0.1:<Port>/` → 303 nach `/anmelden`; mit `ERLAUBTE_NETZE="10.0.0.0/8"` → 403 und `rb-dienst pruefen` zeigt „Zuletzt abgewiesen: 127.0.0.1“; `curl -H 'Transfer-Encoding: chunked' -d x …` → 400.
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
  | `GET /dienst` | „Anmeldungen“: je KI „angemeldet“, „Anmeldung läuft am <Datum> ab“ oder „nicht angemeldet – bitte auf dem Server anmelden“; „Pool-Ordner: erreichbar“ / „Der Pool-Ordner ist gerade nicht erreichbar.“; Fassung; „Hier darf gebaut werden: …“; „Läufe heute: <n> von <LAEUFE_PRO_TAG>“; „Zuletzt abgewiesene Adresse: …“ (wenn es eine gibt); ohne erlaubtes Projekt: „Noch kein Projekt erlaubt das Bauen auf „<Dienst>“. Das stellst du in Relaybox am Rechner ein.“ |
  | `POST /abmelden` | zurück zu `/anmelden` |

  Übernehmen gibt es auf der Seite nicht. Neue Vorhaben über `TaskPool.createItem` (Weiche), Freigabe/Rücknahme/Abbruch über die Marker; bei gemeinsamem Backlog danach `SharedBacklog.sync`. Projekt- und Vorhaben-Angaben aus der Adresse werden gegen `PoolPath.isSafeComponent` und die Liste der erlaubten Projekte geprüft (sonst 404).
- **Tests:** je Seite ein Routen-Test (Texte vorhanden; `<script>` im Titel eines Vorhabens erscheint maskiert; fremdes Projekt → 404; `POST /neu` legt genau ein Vorhaben an); kein `<script` in irgendeiner Antwort.
- **Abnahme:** Dienst mit Attrappen; Seiten mit `curl` und einmal im Browserfenster bei 390 px Breite, hell und dunkel (Bildschirmfoto nur des Fensters).
- **Abhängigkeiten:** RF-58, RF-61.

### RF-63 · `rb`: `rb dienst`, `rb freigeben`, Abzeichen in Listen und Cockpit
- **Priorität:** P1 · **Bereich:** CLI
- **Soll:** `rb` schreibt nur Erlaubnis und Marker und zeigt den Zustand – **startet nie einen Bau**.
  - `rb dienst` – Liste aus `status.json`: „bauserver · baut V-12 (wetterstation) seit 12 Minuten“ · „bauserver · bereit“ · „bauserver · meldet sich nicht mehr (zuletzt 20:15)“ · „Kein Relaybox-Dienst im Pool gefunden.“
  - `rb dienst ki <bauen|pruefen> <KI|standard> [-p Projekt]` → schreibt `dienst.json › bauen/pruefen` („✓ <Projekt>: Der Dienst baut mit <KI-Label>.“ / „… prüft mit <KI-Label>.“; `standard` leert das Feld → „… nimmt die KI aus rb antriebe.“; Copilot und Claude Design als Bau-KI → der jeweilige Sperrsatz; Prüf-KI vom selben Hersteller wie die Bau-KI → „✗ Prüfen muss eine KI eines anderen Herstellers als <Bau-KI-Label>.“) · `rb dienst ziel <vorschlag|zweig> [-p Projekt]` → „✓ <Projekt>: Der Dienst legt einen Vorschlag zum Übernehmen an.“ / „… lädt nur einen Zweig hoch.“ · `rb dienst zeigen [-p Projekt]` → erlaubte Dienste, Ausliefern an/aus, Bau-/Prüf-KI, Ziel.
  - `rb dienst erlauben <Dienst> [-p Projekt]` → „✓ <Projekt>: „<Dienst>“ darf hier bauen. Auf dem Server muss das Projekt ebenfalls eingetragen sein (PROJEKTE in dienst.conf).“ · `rb dienst sperren <Dienst> [-p Projekt]` · `rb dienst ausliefern <an|aus> <Dienst> [-p Projekt]`.
  - `rb freigeben <V-Nr> [--dienst <Name>]` → „✓ V-12 ist zum Bauen freigegeben für „bauserver“.“ · `rb freigeben <V-Nr> --zurueck` · `rb dienst abbrechen <V-Nr>` → „Abbruch von V-12 ist angefordert – „bauserver“ sichert den Zwischenstand.“ Fehler: „Für <Projekt> ist kein Relaybox-Dienst erlaubt. Erlauben: rb dienst erlauben <Name>“ · mehrere erlaubt und kein `--dienst`: „Für <Projekt> sind mehrere Dienste erlaubt (<Liste>). Bitte einen nennen: rb freigeben V-12 --dienst <Name>“.
  - `rb ideen`, `rb show`, `rb status`, Cockpit (Stellen mit `reviewBadge`, `TUI.swift` ~1113/1212/1431): Abzeichen „freigegeben“, „Dienst baut“, „Dienst: Fehler“; Cockpit-Taste **`b`** (in der README-Tastentabelle frei; beim Umsetzen in `TUI.swift` gegenprüfen) schaltet am gewählten Vorhaben zwischen Freigeben und Zurücknehmen – nur wirksam, wenn das Projekt einen Dienst erlaubt, sonst die Meldungszeile „Für <Projekt> ist kein Relaybox-Dienst erlaubt.“; bei mehreren erlaubten Diensten fragt das Cockpit „Für welchen Dienst? [1] bauserver [2] …“. `?`-Hilfe und README-Tastentabelle: `b              Zum Bauen freigeben / Freigabe zurücknehmen (Relaybox-Dienst)`.
  - `rb start`/`rb <KI>` bei `DienstState == .baut`: „V-12 wird gerade von „bauserver“ gebaut. Trotzdem hier starten? [j/N]“ (Dateiende = nein).
  - `CLIHelp`: Abschnitt „RELAYBOX-DIENST (optional)“.
- **Dateien:** `CLIArguments.swift`, `CLIHelp.swift`, `StatusRow.swift`, `Sources/rb/RBMain.swift`, `WorkflowCommands.swift`, `TUI.swift`, `README.md` (Tastentabelle, Befehlstabelle).
- **Tests:** Argumente (auch `dienst ki`, `dienst ziel`, `dienst zeigen`), Hilfe, `StatusRow`; Abzeichen-Text als reine Funktion `DienstState.badge`; `DienstPermission` lehnt Prüf-KI vom Hersteller der Bau-KI ab.
- **Abnahme:** Test-Pool mit erfundenem `status.json`: alle Befehle (`rb dienst ki bauen codex` schreibt `"bauen": "codex"` und lässt unbekannte Schlüssel stehen); Cockpit im Pseudo-Terminal zeigt die Abzeichen, `b` gibt frei und nimmt zurück; `rb freigeben` ändert die Stufe nicht.
- **Abhängigkeiten:** RF-51, RF-52.

### RF-64 · Mac-App: Abzeichen, Knöpfe, Schalter je Projekt
- **Priorität:** P2 · **Bereich:** App
- **Ist-Zustand:** `BoardView.swift` (`reviewBadgePill`), `ItemInspectorView.swift` (~245), `SettingsView.swift`, Kontextmenü des Projekts in `ContentView.swift`.
- **Soll:** Karte: Abzeichen „Zum Bauen freigegeben“, „Wird von „<Dienst>“ gebaut“, „Fehler beim Bauen“ (mit VoiceOver-Namen). Inspektor: Knöpfe „Zum Bauen freigeben“ / „Freigabe zurücknehmen“ / „Bauen abbrechen“ (mit Rückfrage) – nur sichtbar, wenn das Projekt einen Dienst erlaubt. Rückfrage zu „Bauen abbrechen“: Titel „Bauen von V-12 abbrechen?“ · Text „„bauserver“ beendet die laufende KI-Sitzung und sichert den Zwischenstand. Das Vorhaben bleibt in „Bauen“; du kannst es danach neu freigeben.“ · Knöpfe „Bauen abbrechen“ (als zerstörend markiert) / „Weiterbauen lassen“. Kontextmenü des Projekts: Untermenü „Relaybox-Dienst“ – je im Pool gefundenem Dienst ein Abschnitt mit: Schalter „Bauen auf „<Dienst>“ erlauben“ (Bestätigungsblatt mit Erklärzeile: „Der Relaybox-Dienst baut freigegebene Vorhaben selbstständig auf seinem Server und legt das Ergebnis als Vorschlag zum Übernehmen ab. Auf dem Server muss das Projekt ebenfalls eingetragen sein.“) und Schalter „Nach bestandener Prüfung ausliefern“ (nur wählbar, wenn das Bauen erlaubt ist; Hilfe: „Führt den Befehl aus, der auf dem Server für dieses Projekt hinterlegt ist – vom noch nicht übernommenen Stand.“; Bestätigung beim Einschalten: „Ausliefern auf „<Dienst>“ einschalten?“ · „Nach jeder bestandenen Prüfung führt „<Dienst>“ seinen hinterlegten Befehl aus – ohne weitere Rückfrage.“ · „Einschalten“ / „Abbrechen“). Darunter, für das Projekt: Auswahl „Bauen mit“ (Standard aus den KI-Rollen · Claude Code · ChatGPT (Codex) · Antigravity (Gemini); Copilot und Claude Design fehlen), Auswahl „Prüfen mit“ (Standard · nur KIs eines anderen Herstellers als die Bau-KI), Auswahl „Ergebnis“ („Vorschlag zum Übernehmen“ / „Nur hochladen“). Alle Werte über `DienstPermission` (dieselbe Logik wie `rb dienst ki`/`ziel`/`ausliefern`). Meldet sich ein Dienst nicht mehr: Hinweis am Projekt „„<Dienst>“ meldet sich nicht mehr (zuletzt <Zeit>).“ **Ohne Dienst im Pool erscheint nichts davon.** Startwert `RELAYBOX_DEBUG_DIENST=bereit|baut|fehler|still`.
- **Abnahme:** App-Build; Fensterbilder mit und ohne Dienst im Test-Pool (ohne: pixelgleich zu vorher bis auf nichts Neues), dazu das geöffnete Untermenü mit beiden Schaltern und den drei Auswahlen sowie die Rückfrage „Bauen abbrechen“ (über `RELAYBOX_DEBUG_TASTEN`); `RELAYBOX_DEBUG_BEDIENHILFEN=1` ohne „OHNE NAMEN“.
- **Abhängigkeiten:** RF-63.

### RF-65 · Bereitstellung: Dockerfile, compose, systemd-Einheit, Anleitung
- **Priorität:** P2 · **Bereich:** Doku + Paketierung
- **Soll:** `packaging/dienst/Dockerfile`: Stufe 1 `swift:6.0-jammy` baut `rb-dienst` und `rb` statisch (`--product` je Programm); Stufe 2 `ubuntu:22.04` mit `git`, `ca-certificates`, `curl`, `gh`; KI-CLIs über Build-Argumente `MIT_CLAUDE`/`MIT_CODEX`/`MIT_AGY=1` nach den Installationswegen der Hersteller (Befehle beim Umsetzen aus deren Doku nehmen); Nutzer `relaybox` (nicht root). `compose.yml`: Datenbereiche `/pool`, `/daten`, `/home/relaybox`; Port nur als `<VPN-Adresse>:8787:8787`; kein Docker-Socket. `packaging/dienst/rb-dienst.service` (`User=relaybox`, `Restart=on-failure`, `KillMode=control-group`, `TimeoutStopSec=30`, `EnvironmentFile=`). `docs/dienst.md` gefüllt: erste Schritte (`… rb-dienst einrichten` → `anmelden` → `pruefen` → starten); LXC (unprivilegiert, `scripts/install-linux.sh --dienst`); Zugang nur per VPN (`tailscale serve` vor dem lokalen Port – **nicht** Funnel); wie der Pool auf den Server kommt (Syncthing/Nextcloud ohne Bildschirm; kDrive nicht belegt; ohne Pool mit gemeinsamem Backlog); **Sicherheit** in klaren Sätzen (wer Vorhaben schreiben darf, lässt Code auf dem Server laufen; **die KI läuft als Benutzer des Dienstes und kann dessen Zugangscode, Konfiguration, KI-Anmeldungen und das `gh`-Token lesen – „pushe nicht“ ist nur eine Bitte**; eigener Container ohne weitere Geheimnisse; Token nur für die erlaubten Repos; **Standardzweig auf dem Server schützen**; Rechte 0600/0700; Auslieferungs-Befehl nur lokal und welche Umgebung er bekommt; `LAEUFE_PRO_TAG` und `KOSTEN_MAX_USD`); **Netz**: die zwei Fälle der Absender-Prüfung (Docker-Brücke → Netz eintragen; `tailscale serve` → alle Absender 127.0.0.1) und wo man die abgewiesene Adresse findet; **Bekannte Grenzen**: Der Pool-Abgleich kann länger brauchen als die Setzzeit – dann bauen Mensch und Dienst im seltenen Fall doppelt (kostet Geld, zerstört nichts); **git-Identität** des Dienstes (`GIT_NAME`/`GIT_EMAIL`, noreply); **Anmeldung**: „Für einen Server empfehlen die Hersteller API-Schlüssel. Eine Abo-Anmeldung ist für die eigene, einzelne Nutzung gedacht. Bauen mehrere Personen über denselben Dienst, nimm API-Schlüssel.“ mit Links (Quellen unten); Hinweis, dass eine claude.ai-Anmeldung abläuft; Tabelle „belegt mit Fassung …“ (leer bis RF-67). README: kurzer Abschnitt „Relaybox-Dienst (optional)“ mit Verweis; „Wo liegt was?“ um einen Block „Auf dem Server des Relaybox-Dienstes“ (`~/.config/relaybox/dienst.conf` – Einstellungen des Dienstes, nie im Pool; `~/.config/relaybox/zugangscode` – Zugangscode der Web-Seite; `DATEN/` – Arbeitskopien und Protokolle) und um die Pool-Zeilen `projects/<Name>/dienst.json`, `dienst/<Dienst>/status.json`; „Aus dem Quellcode bauen“ um `swift build --product rb-dienst` (nur macOS/Linux). `AGENTS.md`: Struktur um `Sources/RelayboxDienst/` (alles Testbare des Dienstes), `Sources/rb-dienst/` (nur `main`), `Tests/RelayboxDienstTests/` und im Kern `ReviewRun`, `BuildPrompt`, `DienstState`/`DienstMarker`, `DienstPermission`, `DienstStatus`; Regeln „`rb` und App importieren nie `RelayboxDienst`“ (aus RF-48, jetzt mit dem Test aus RF-56 benannt) und „`AIMode.build` nur im Dienst“; `RELAYBOX_DIENST_CONFIG` bei „Nie die echte Konfiguration anfassen“; `RELAYBOX_DEBUG_DIENST` bei den Debug-Startwerten.
- **Abnahme:** das Bild baut in der CI ohne KI-CLIs; `rb-dienst pruefen` läuft im Container; `grep` findet in `packaging/` und `docs/dienst.md` keine Hostnamen, Tailnet-Namen oder IPs außer den Beispielen.
- **Abhängigkeiten:** RF-56 – RF-62.

### RF-66 · Dienst ohne Pool: nur am gemeinsamen Backlog im Repo
- **Priorität:** P2 · **Bereich:** Dienst
- **Warum:** Team-Fall und Sync-Dienste ohne Linux-Client.
- **Soll:** Ist `POOL` leer, kennt der Dienst seine Projekte aus `PROJEKT.<Name>.REPO="<Adresse>"` (und optional `PROJEKT.<Name>.ZWEIG`), verbindet je Projekt die Backlog-Kopie (`SharedBacklog.connect`) und liest/schreibt Vorhaben, `dienst.json` und Lauf-Dateien dort (über einen `TaskPool` auf einem lokalen, leeren Pool-Ordner unter `DATEN/pool`, in dem er die Einstellung „gemeinsam“ selbst setzt). Abgleich alle 60 s (`SharedBacklog.sync`). Belegung = Commit auf dem Backlog-Zweig; ein abgelehnter Push heißt „jemand war schneller“. Lebenszeichen werden **nicht** auf den Zweig geschrieben (der Verlauf wüchse): Das gilt auch für das Feld `lebenszeichen` der **Lauf-Datei** – bei gemeinsamem Backlog (mit oder ohne Pool) schreibt der Dienst die Lauf-Datei **nur bei einem Phasenwechsel** (höchstens rund sechs Commits je Lauf), nie im Minutentakt; ob ein Lauf noch lebt, beurteilen andere dort an `seit` der Phase und den Zeitgrenzen (`ZEIT_BAUEN_MIN` + Reserve). Im Pool-Betrieb bleibt das Lebenszeichen alle 5 Minuten. Zusammengeführt werden die Dateien nach den Regeln aus RF-19 (`dienst-laeufe/*` → Server gewinnt, `dienst.json` → je Dienst der neuere Eintrag); `rb`/App zeigen den Zustand dann nur aus den Markern, `rb dienst` sagt: „Dienste ohne Pool erscheinen hier nicht – ihren Zustand zeigt das Vorhaben.“ KI-Rollen kommen dann nur aus `dienst.json`.
- **Tests:** zwei Dienste gegen dasselbe Bare-Repo, eine Freigabe ohne Namenskonflikt → genau einer baut; ohne Netz → kein Lauf, kein Fehler-Marker; ein Lauf über alle Phasen mit einer Uhr, die 40 Minuten vorrückt → höchstens ein Commit je Phasenwechsel auf dem Backlog-Zweig.
- **Abhängigkeiten:** Stapel B, RF-57, RF-58.

### RF-67 · Probeläufe mit echten KI-CLIs im Container (gesperrt bis zur Freigabe)
- **Priorität:** P1 · **Bereich:** Abnahme (Hauptsitzung mit dem Eigentümer)
- **Warum:** Alle Bau-Aufrufe sind nur aus `--help` und Doku belegt; genau hier lag bisher jede Annahme über diese CLIs daneben (RB-116, RB-118).
- **Soll:** Im Container, je KI ein Bau und eine Prüfung in einem Wegwerf-Repo (ein Vorhaben „Füge eine Datei HALLO.txt hinzu“): Läuft der Aufruf ohne Rückfrage? Stimmt `ORDNER`? `agy`: fester Ordner freigegeben, Anmeldung überlebt einen Neustart des Containers ja/nein, Verhalten bei abgelehnter Aktion; `codex`: Sandbox im unprivilegierten Container ja/nein, Tests mit Schreibzugriff; `claude`: Verhalten bei abgelaufener Anmeldung; **läuft ein Hook aus dem Repo noch?** (Wegwerf-Repo mit `.claude/settings.json`, dessen `PreToolUse`-Hook eine Markerdatei anlegt, und einer `.mcp.json` – mit `--setting-sources user --strict-mcp-config` darf die Markerdatei nicht entstehen und kein MCP-Server starten; entsteht sie doch, bleibt `claude` als Bau-KI gesperrt, bis eine Abhilfe belegt ist); geht `--bare` mit einer claude.ai-Anmeldung oder nur mit API-Schlüssel, und lohnt es sich dann als Vorgabe; wie meldet `--max-budget-usd` das Erreichen der Grenze (Text/JSON, Exit-Code) – danach den Marker-Text aus RF-58a anpassen. Web-Seite einmal hinter Docker (Brücken-Adresse) und einmal hinter `tailscale serve` aufrufen und die gesehene Absender-Adresse notieren. Ergebnisse in `docs/dienst.md` (Tabelle „belegt mit Fassung …“); je belegter KI `AIRunner.isBuildVerified` auf `true` (mit Fassung im Kommentar) und Aufruf-Tabelle/Tests angepasst, wo die Wirklichkeit abweicht. Unbelegte bleiben gesperrt.
- **Abnahme:** Tabelle gefüllt; kein Rest des Probelaufs im Container. **Ohne diese Karte wird der Dienst nicht veröffentlicht.**
- **Abhängigkeiten:** RF-58, RF-65.

### RF-71 · Stapel D veröffentlichen (mit Freigabe; erst nach RF-67)
- **Priorität:** P2 · **Bereich:** Release
- **Soll:** Version in `Version.swift` und `App/project.yml`; Text für `gh release create --notes-file`: „Neu (freiwillig): Relaybox-Dienst `rb-dienst` – ein eigenes Programm für einen Server deiner Wahl, das freigegebene Vorhaben baut, von einer KI eines anderen Herstellers prüfen lässt und das Ergebnis als Vorschlag zum Übernehmen hochlädt; Aufträge auch vom Handy über eine kleine Web-Seite hinter VPN“, „`rb` und die App bauen weiterhin nie von selbst – sie geben frei und zeigen den Zustand“, „Belegt mit: <Tabelle aus RF-67>“, Sicherheits-Hinweis mit Verweis auf `docs/dienst.md`. **Docker-Abbild:** In dieser Fassung wird kein fertiges Abbild in eine Registry gestellt (es enthielte KI-CLIs fremder Hersteller und bräuchte ein Konto dort) – das Release nennt den Bauweg `docker build -f packaging/dienst/Dockerfile .`; `docs/release.md` bekommt den Schritt „Abbild aus dem Tag bauen und `rb-dienst pruefen` darin laufen lassen“ als Prüfung vor dem Veröffentlichen. Notiz für die Hauptsitzung (Webseite): Der Satz „baut nie von selbst“ bekommt die Ausnahme wie in README Zeile 202; neuer kurzer Abschnitt zum Dienst; „kein zentraler Server“ bleibt (der Dienst ist freiwillig und nur ein weiterer Rechner).
- **Abnahme:** `swift test` grün (macOS, Linux); Abbild baut aus dem Tag; **Push, Tag und Release nur mit Freigabe – und nicht vor dem Protokoll aus RF-67.**
- **Abhängigkeiten:** RF-48 – RF-67.

---

## Verworfen (aus der Gegenprüfung)

Die Gegenprüfung brachte 40 Punkte; alle sind in der Sache übernommen. Nicht übernommen wurden nur diese Teil-Vorschläge:

- **Karten neu durchnummerieren (zu Punkt 24, 39):** Die aufgeteilten Karten tragen Buchstaben (RF-4a/b …), die Veröffentlichungs-Karten die Nummern RF-68 – RF-71 am Ende ihres Stapels. Grund: Sehr viele Querverweise im Plan nennen die alten Nummern; ein Umnummerieren hätte sie alle verschoben und neue Fehler eingeladen.
- **Backlog-Ordner `<Projekt>-<Hash der Adresse>` (Alternative in Punkt 11):** Genommen wurde der Vergleich mit einer Herkunftsdatei. Grund: Ändert sich die Adresse eines Projekts (Repo zieht um, https statt ssh), hinge am Hash-Namen plötzlich ein neuer, leerer Ordner – und wartende Änderungen blieben unbemerkt im alten liegen. Der Vergleich meldet den Fall und bietet „Neu verbinden“ an.
- **Sicherungs-Ref `refs/backlog-wartend/L` (Alternative in Punkt 4):** Genommen wurde der zweite Vorschlag (Commit über eigenen Index bilden, Zweig erst am Ende umsetzen). Grund: kein zusätzlicher Zustand, der aufgeräumt und beim nächsten Lauf gedeutet werden muss.
- **`--bare` fest in den Bau-Aufruf von `claude` (aus Punkt 8):** nur als Frage in RF-67. Grund: Der Schalter kann eine Anmeldung per API-Schlüssel verlangen; ungeprüft eingebaut, bräche er die Abo-Anmeldung im Container.
- **Anmeldeart unbekannt → ablehnen (strenge Lesart von Punkt 5):** Lässt sich `claude auth status --json` nicht auswerten, startet `rb design` mit einer Warnzeile statt abzulehnen. Grund: Die Felder sind nicht dokumentiert; eine Umbenennung durch den Hersteller würde Claude Design sonst für alle sperren. Eine erkannte Anmeldung ohne claude.ai-Konto wird abgelehnt.
- **Tagesgrenze als `[dienst:fehler]`-Marker (Wortlaut in Punkt 20):** Der Satz steht stattdessen an einem eigenen Marker `[dienst:pause:…]`. Grund: Nach einem Fehler-Marker gälte das Vorhaben als gescheitert und würde am nächsten Tag nicht von selbst gebaut.
- **Fertiges Docker-Abbild als Release-Anhang (aus Punkt 39):** Das Release nennt den Bauweg, stellt aber kein Abbild in eine Registry (Begründung in RF-71).
- **Eigene Zählung „Vorhaben-Dateien“ in der App (Alternative in Punkt 26):** Die App zählt wie `rb` „Dateien im Pool“. Grund: eine Zahl, ein Wortlaut, eine Funktion.

## Ergebnisse des Windows-Spikes

Wird von RF-35 gefüllt (Tabelle: Frage · Ergebnis · betroffene Karte).

## Quellen

Abgerufen am 16.12.2026. Wo eine Quelle nur als Suchtreffer oder aus dem Gedächtnis vorlag, ist das vermerkt – beim Umsetzen nachlesen.

**Sync-Platzhalter**
- kDrive-Client, Lite-Sync-Erweiterung (Dateien `extensions/MacOSX/kDriveLiteSync/Extension/fileAttributes.h`, `main.m`, `xpcService.m`): https://github.com/Infomaniak/desktop-kDrive
- Infomaniak, Lite Sync verwalten (macOS, deutsch): https://www.infomaniak.com/de/support/faq/2608/lite-sync-option-verwalten-kdrive-macos · Windows: https://www.infomaniak.com/en/support/faq/2562/manage-the-lite-sync-option-kdrive-v3x-windows
- Datenlose Dateien: https://eclecticlight.co/2023/10/29/last-week-on-my-mac-dataless-files-arrive/ · https://developer.apple.com/documentation/technotes/tn3150-getting-ready-for-data-less-files (Inhalt war beim Abruf nicht lesbar) · https://developer.apple.com/forums/thread/808635 · lokal: macOS-SDK `sys/stat.h` (`SF_DATALESS`)
- Nextcloud, virtuelle Dateien unter Linux: https://help.nextcloud.com/t/linux-desktop-client-doesnt-support-virtual-files/244807
- Windows-Dateiattribute (aus dem Gedächtnis zitiert): https://learn.microsoft.com/en-us/windows/win32/fileio/file-attribute-constants · `CreateFileW` (`FILE_FLAG_OPEN_NO_RECALL`, von der Gegenprüfung genannt, nicht nachgelesen): https://learn.microsoft.com/en-us/windows/win32/api/fileapi/nf-fileapi-createfilew
- Gegenprüfung, im Quelltext des kDrive-Clients nachgelesen: `main.m` (`processAuthOpen` lässt `O_NONBLOCK` durch, das Öffnen wird trotzdem erlaubt), `xpcService.m` (`kill(pid, SIGSTOP)`/`SIGCONT`), `fileAttributes.h` (Status `O`/`F`/`H`, `…litesync.pinstate` mit `P`/`U`/`E`): https://github.com/Infomaniak/desktop-kDrive/tree/main/extensions/MacOSX/kDriveLiteSync/Extension
- Finder-Wortlaut, lokal gelesen (macOS 27.3): `/System/Library/CoreServices/Finder.app/Contents/Resources/de.lproj/LocalizableMerged.strings` – „Laden und behalten“, „Geladenes entfernen“

**Claude Design**
- https://code.claude.com/docs/en/commands · https://code.claude.com/docs/en/artifacts · https://code.claude.com/docs/en/cli-reference · https://code.claude.com/docs/en/headless · https://code.claude.com/docs/en/whats-new/2026-w34
- Bei der Einarbeitung der Gegenprüfung erneut gelesen (16.12.2026), https://code.claude.com/docs/en/artifacts: „Availability“ (Pro, Max, Ultra, Team, Enterprise; nur claude.ai-Anmeldung; nicht Bedrock/Vertex/Foundry; nicht mit CMEK, HIPAA, Zero Data Retention; „When one is not met, Claude writes a local HTML file or says it cannot publish instead“; aus mit `-p`), „Start an artifact from a template“ (Team/Enterprise: Vorlage muss von einem Owner eingeschaltet sein; `/design` ab 2.1.265)
- Lokal: `claude auth status --json` (2.1.349; nur die Feldnamen `loggedIn`, `authMethod`, `apiProvider` ausgewertet), `claude --help` (`--setting-sources`, `--strict-mcp-config`, `--max-budget-usd`, `--bare`)

**Team-Backlog / TFS, Azure DevOps**
- https://learn.microsoft.com/en-us/azure/devops/repos/git/branch-policies?view=azure-devops
- https://learn.microsoft.com/en-us/azure/devops/repos/git/repository-settings?view=azure-devops
- https://learn.microsoft.com/en-us/azure/devops/pipelines/repos/azure-repos-git?view=azure-devops
- https://learn.microsoft.com/en-us/previous-versions/azure/devops/all/git/limited-refs
- https://learn.microsoft.com/en-us/answers/questions/2262768/(ado)-(repo)-support-for-git-push-atomic
- https://learn.microsoft.com/en-us/rest/api/azure/devops/git/refs/update-refs
- https://docs.github.com/en/actions/how-tos/manage-workflow-runs/skip-workflow-runs
- git-Konfiguration (`http.emptyAuth`, `http.extraHeader`, `http.sslBackend`, `http.schannel*`; von der Gegenprüfung genannt): https://git-scm.com/docs/git-config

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
